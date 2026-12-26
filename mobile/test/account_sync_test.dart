import 'dart:async';

import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:autimate/core/data/account_sync.dart';
import 'package:autimate/core/data/backend_contracts.dart';
import 'package:autimate/core/data/firebase/firestore_child_repository.dart';
import 'package:autimate/core/data/firebase/firestore_paths.dart';
import 'package:autimate/core/data/firebase/firestore_progress_repository.dart';
import 'package:autimate/core/data/firebase/firestore_sync_backend.dart';
import 'package:autimate/core/data/local_progress_repository.dart';
import 'package:autimate/core/data/local_store.dart';
import 'package:autimate/core/data/offline_sync_queue.dart';
import 'package:autimate/core/data/synced_progress_repository.dart';
import 'package:autimate/core/services/app_services.dart';
import 'package:autimate/features/communication/domain/sentence_realiser.dart';
import 'package:autimate/features/emotion_recognition/domain/emotion_activity_engine.dart';
import 'package:autimate/features/progress/domain/progress_models.dart';

/// Refuses while [down], as a phone with no signal would.
class _FlakyChildren implements ChildRepository {
  _FlakyChildren(this.inner);
  final ChildRepository inner;
  bool down = false;

  @override
  Future<List<ChildProfile>> getChildren() =>
      down ? Future.error('offline') : inner.getChildren();

  @override
  Future<ChildProfile> saveChild(ChildProfile child) =>
      down ? Future.error('offline') : inner.saveChild(child);
}

/// One phone, wired the way `main()` wires it.
class _Device {
  _Device(this.db, {KeyValueStore? store})
    : store = store ?? InMemoryKeyValueStore() {
    final local = LocalProgressRepository(store: this.store);
    final queue = OfflineSyncQueue(store: this.store);
    children = _FlakyChildren(
      FirestoreChildRepository(firestore: db, currentUid: () => uid),
    );
    progress = SyncedProgressRepository(
      local: local,
      remote: FirestoreProgressRepository(
        firestore: db,
        currentUid: () => uid,
        currentChildId: () => state.selectedChild.id,
      ),
      queue: queue,
      currentUid: () => uid,
      currentChildId: () => state.selectedChild.id,
    );
    state = AppState(
      MockAuthRepository(),
      MockTtsService(),
      settingsStore: this.store,
      progressRepository: progress,
    );
    final backend = FirestoreSyncBackend(
      firestore: db,
      currentUid: () => uid,
      cloudChildId: FirestorePaths.cloudChildId,
    );
    sync = AccountSync(
      appState: state,
      children: children,
      localProgress: local,
      store: this.store,
      currentUid: () => uid,
      drain: () => backend.drain(queue),
      retryAfter: Duration.zero,
    );
    progress.onQueued = () => unawaited(sync.sync(force: true));
  }

  final FakeFirebaseFirestore db;
  final KeyValueStore store;
  String uid = '';
  late final AppState state;
  late final _FlakyChildren children;
  late final SyncedProgressRepository progress;
  late final AccountSync sync;

  Future<void> setUpChild(String name) => state.completeOnboarding(
    childName: name,
    supportLevel: 'Beginner',
    locale: const Locale('en'),
    parentPin: '1234',
  );

  Future<void> signIn(String as) async {
    uid = as;
    await settle();
  }

  Future<void> settle() async {
    await sync.sync(force: true);
    await pumpEventQueue(times: 200);
  }

  Future<void> play(DateTime at, {int score = 4}) async {
    await progress.recordSession(
      SessionResult(
        childId: state.selectedChild.id,
        activityType: 'emotion',
        score: score,
        total: 5,
        levelPlayed: SupportLevel.beginner,
        levelAfter: SupportLevel.beginner,
        duration: const Duration(seconds: 30),
        completedAt: at,
        starsAwarded: 1,
      ),
    );
    await pumpEventQueue(times: 200);
  }

  List<String> get names => [for (final c in state.children) c.name];
}

void main() {
  late FakeFirebaseFirestore db;
  setUp(() => db = FakeFirebaseFirestore());

  Future<List<String>> cloudChildren() async => [
    for (final doc
        in (await db.collection(FirestorePaths.children).get()).docs)
      doc.id,
  ];

  test('signing in saves the child and progress made beforehand', () async {
    final phone = _Device(db);
    await phone.setUpChild('Sample');
    await phone.play(DateTime(2026, 3, 1));
    expect(await cloudChildren(), isEmpty);

    await phone.signIn('parent');
    final id = phone.state.selectedChild.id;
    expect(await cloudChildren(), [id]);
    final sessions = await db.collection(FirestorePaths.sessions(id)).get();
    expect(sessions.docs, hasLength(1));
  });

  test('two families never share a child id', () async {
    final a = _Device(db);
    final b = _Device(db);
    await a.setUpChild('One');
    await b.setUpChild('Two');
    await a.signIn('a');
    await b.signIn('b');
    expect((await cloudChildren()).toSet(), hasLength(2));
    expect(a.names, ['One']);
    expect(b.names, ['Two']);
  });

  test('older installs keep their local id but sync under their own',
      () async {
    for (final uid in ['a', 'b']) {
      final phone = _Device(db);
      await phone.state.applyAccountChildren(phone.state.children);
      expect(phone.state.selectedChild.id, FirestorePaths.legacyChildId);
      await phone.play(DateTime(2026, 3, 1));
      await phone.signIn(uid);
      expect(phone.state.children, hasLength(1));
      expect(phone.state.selectedChild.id, FirestorePaths.legacyChildId);
      expect(
        await phone.progress.getSessions(FirestorePaths.legacyChildId),
        hasLength(1),
      );
    }
    expect(await cloudChildren(), ['demo-child-a', 'demo-child-b']);
  });

  test('a second phone gets the same child and history', () async {
    final first = _Device(db);
    await first.setUpChild('Sample');
    await first.signIn('parent');
    await first.play(DateTime(2026, 3, 1));

    final second = _Device(db);
    await second.setUpChild('sample');
    await second.signIn('parent');
    expect(second.names, ['Sample'], reason: 'not a duplicate');
    expect(second.state.selectedChild.id, first.state.selectedChild.id);
    expect(
      await second.progress.getSessions(second.state.selectedChild.id),
      hasLength(1),
    );
  });

  test('a same-named child with history is kept', () async {
    final first = _Device(db);
    await first.setUpChild('Sample');
    await first.signIn('parent');

    final second = _Device(db);
    await second.setUpChild('Sample');
    await second.play(DateTime(2026, 3, 1));
    await second.signIn('parent');
    expect(second.state.children, hasLength(2));
  });

  test('another caregiver on the same phone sees none of the first family',
      () async {
    final phone = _Device(db);
    await phone.setUpChild('First');
    await phone.signIn('a');
    final firstId = phone.state.selectedChild.id;

    await phone.signIn('b');
    expect(phone.state.onboarded, isFalse, reason: 'setup runs for them');
    expect(phone.names, isNot(contains('First')));
    await phone.setUpChild('Second');
    await phone.settle();
    final mine = await db
        .collection(FirestorePaths.children)
        .where(FirestorePaths.caregiverIdsField, arrayContains: 'b')
        .get();
    expect(mine.docs.map((d) => d.data()['name']), ['Second']);

    await phone.signIn('a');
    expect(phone.names, ['First']);
    expect(phone.state.selectedChild.id, firstId);
  });

  test('changes made offline are kept and sent later', () async {
    final store = InMemoryKeyValueStore();
    final phone = _Device(db, store: store);
    await phone.setUpChild('Before');
    await phone.signIn('parent');
    final id = phone.state.selectedChild.id;

    phone.children.down = true;
    phone.state.updateChild(id: id, name: 'After', supportLevel: 'Advanced');
    await phone.settle();
    await phone.state.persistSettings();

    // Restarted with signal: the cloud's older name must not win.
    final restarted = _Device(db, store: store);
    await restarted.state.loadPersistedSettings();
    await restarted.signIn('parent');
    expect(restarted.names, ['After']);
    final doc = await db.doc(FirestorePaths.child(id)).get();
    expect(doc.data()!['name'], 'After');
  });

  test('how a child speaks Urdu follows them to a second phone', () async {
    final first = _Device(db);
    await first.setUpChild('Sample');
    first.state.updateChild(
      id: first.state.selectedChild.id,
      name: 'Sample',
      supportLevel: 'Beginner',
      speechGender: UrduGender.feminine,
    );
    await first.signIn('parent');

    final second = _Device(db);
    await second.setUpChild('Sample');
    await second.signIn('parent');
    expect(second.state.selectedChild.speechGender, UrduGender.feminine);
  });

  test('progress is saved locally at once and shown once', () async {
    final phone = _Device(db);
    await phone.setUpChild('Sample');
    await phone.signIn('parent');
    await phone.play(DateTime(2026, 3, 1));
    await phone.play(DateTime(2026, 3, 2), score: 5);
    final id = phone.state.selectedChild.id;
    expect(await phone.progress.getSessions(id), hasLength(2));

    await phone.progress.recordObservation(
      ObservationNote(
        childId: id,
        note: 'calm',
        authorRole: 'parent',
        createdAt: DateTime(2026, 3, 2),
      ),
    );
    await pumpEventQueue(times: 200);
    expect(await phone.progress.getObservations(id), hasLength(1));
    expect(
      (await db.collection(FirestorePaths.observations(id)).get()).docs,
      hasLength(1),
    );
  });
}
