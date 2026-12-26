import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:autimate/core/data/backup/backup_service.dart';
import 'package:autimate/core/data/backup/profile_backup.dart';
import 'package:autimate/core/data/local_progress_repository.dart';
import 'package:autimate/core/data/local_store.dart';
import 'package:autimate/core/data/offline_sync_queue.dart';
import 'package:autimate/core/providers/app_providers.dart';
import 'package:autimate/core/services/app_services.dart';
import 'package:autimate/features/communication/domain/aac_catalog.dart';
import 'package:autimate/features/communication/domain/sentence_realiser.dart';
import 'package:autimate/features/communication/presentation/aac_screen.dart';
import 'package:autimate/features/emotion_recognition/domain/emotion_activity_engine.dart';
import 'package:autimate/features/learning/presentation/learning_path_screen.dart';
import 'package:autimate/features/onboarding/presentation/onboarding_screen.dart';
import 'package:autimate/features/parent_dashboard/presentation/dashboard_screen.dart';
import 'package:autimate/features/social_communication/domain/social_content.dart';
import 'package:autimate/features/social_communication/presentation/social_stories_screen.dart';
import 'package:autimate/l10n/generated/app_localizations.dart';
import 'package:autimate/shared/widgets/app_widgets.dart';

Widget _app(Widget home, {String locale = 'en'}) => MaterialApp(
  locale: Locale(locale),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: home,
);

SessionResult _session(int minute) => SessionResult(
  childId: 'demo-child',
  activityType: 'emotion_identification',
  score: 4,
  total: 5,
  levelPlayed: SupportLevel.beginner,
  levelAfter: SupportLevel.beginner,
  duration: const Duration(seconds: 30),
  completedAt: DateTime.now().subtract(Duration(minutes: minute)),
  starsAwarded: 1,
);

AppState _state({KeyValueStore? store}) => AppState(
  MockAuthRepository(),
  MockTtsService(),
  settingsStore: store,
);

void main() {
  group('emotion faces', () {
    /// Average height of the dark pixels in a slice of the right brow.
    /// Smaller is higher on the face.
    Future<({double inner, double outer})> rightBrow(EmotionLabel e) async {
      const size = 400.0;
      final recorder = ui.PictureRecorder();
      FacePainter(
        expression: emotionExpressions[e]!,
        skin: Colors.white,
        ink: Colors.black,
        blushColor: Colors.white,
      ).paint(Canvas(recorder), const Size(size, size));
      final image = await recorder.endRecording().toImage(400, 400);
      final data = (await image.toByteData())!;
      double at(int x) {
        // Only above the eyes, and inside the outline of the face.
        final ys = [
          for (var y = 45; y < 118; y++)
            if (data.getUint8((y * 400 + x) * 4 + 3) > 200 &&
                data.getUint8((y * 400 + x) * 4) < 90)
              y,
        ];
        expect(ys, isNotEmpty, reason: '$e has no brow at $x');
        return ys.reduce((a, b) => a + b) / ys.length;
      }

      return (inner: at(242), outer: at(300));
    }

    test('angry brows point down in the middle', () async {
      final brow = await rightBrow(EmotionLabel.angry);
      expect(brow.inner, greaterThan(brow.outer));
    });

    for (final emotion in [EmotionLabel.sad, EmotionLabel.scared]) {
      test('${emotion.name} brows lift in the middle', () async {
        final brow = await rightBrow(emotion);
        expect(brow.inner, lessThan(brow.outer));
      });
    }
  });

  test('a backup brings Urdu names back unchanged', () {
    final backup = ProfileBackup(
      version: ProfileBackup.currentVersion,
      exportedAt: DateTime(2026),
      children: const [
        ChildProfile(
          id: 'c',
          name: 'فاطمہ',
          supportLevel: 'Beginner',
          speechGender: UrduGender.feminine,
        ),
      ],
      selectedChildId: 'c',
      customCards: const [],
      routineSteps: const [],
      sessions: const [],
      cardUsage: const [],
      observations: const [],
      settings: const {},
    );
    final restored = ProfileBackup.decode(
      BackupService.decodeBytes(utf8.encode(backup.encode())),
    );
    expect(restored.children.single.name, 'فاطمہ');
    expect(restored.children.single.speechGender, UrduGender.feminine);
  });

  test('interests are saved by the app as it is really wired', () async {
    final store = InMemoryKeyValueStore();
    Future<Set<String>> launch(Set<String>? choose) async {
      final container = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          ttsServiceProvider.overrideWithValue(MockTtsService()),
        ],
      );
      final repo = container.read(interestRepositoryProvider);
      expect(container.read(appStateProvider).interestRepository, same(repo));
      if (choose != null) await repo.setInterests('c', choose);
      final saved = await repo.interestsFor('c');
      container.dispose();
      return saved;
    }

    TestWidgetsFlutterBinding.ensureInitialized();
    await launch({'trains'});
    expect(await launch(null), {'trains'});
  });

  testWidgets('the dashboard shows a new session without a restart', (
    tester,
  ) async {
    final state = _state();
    await tester.pumpWidget(_app(DashboardScreen(appState: state)));
    await tester.pumpAndSettle();
    String activities() => tester
        .widget<CaregiverStatTile>(find.byType(CaregiverStatTile).first)
        .value;
    expect(activities(), '0');
    await state.recordSession(_session(1));
    await tester.pumpAndSettle();
    expect(activities(), '1');
  });

  testWidgets('finishing a social story counts as an activity', (
    tester,
  ) async {
    final state = _state();
    await tester.pumpWidget(_app(SocialStoriesScreen(appState: state)));
    await tester.pumpAndSettle();
    final story = socialStories.first;
    await tester.ensureVisible(find.text(story.titleEn));
    await tester.tap(find.text(story.titleEn));
    await tester.pumpAndSettle();
    for (var i = 0; i < story.pages.length; i++) {
      final next = find.byType(FilledButton).last;
      await tester.ensureVisible(next);
      await tester.tap(next);
      await tester.pumpAndSettle();
    }
    for (final question in story.questions) {
      final answer = find.text(question.optionsEn[question.correctIndex]).last;
      await tester.ensureVisible(answer);
      await tester.tap(answer);
      await tester.pumpAndSettle();
    }
    final sessions = await state.progressRepository.getSessions('demo-child');
    expect(sessions.single.result.activityType, 'social_story');
    expect(sessions.single.result.score, story.questions.length);
  });

  group('stars', () {
    test('start at nothing and stay with each child', () async {
      final store = InMemoryKeyValueStore();
      final state = _state(store: store);
      expect(state.stars, 0);
      state.awardStars(3);
      final first = state.selectedChild.id;
      final second = state.addChild(name: 'Two', supportLevel: 'Beginner');
      expect(state.stars, 0);
      state.awardStars(1);
      await state.persistSettings();

      final restarted = _state(store: store);
      await restarted.loadPersistedSettings();
      restarted.selectChild(first);
      expect(restarted.stars, 3);
      restarted.selectChild(second.id);
      expect(restarted.stars, 1);
    });

    test('an older install keeps its count', () async {
      final store = InMemoryKeyValueStore();
      await store.write('autimate.settings.stars', '20');
      final state = _state(store: store);
      await state.loadPersistedSettings();
      expect(state.stars, 20);
      state.addChild(name: 'Two', supportLevel: 'Beginner');
      expect(state.stars, 0);
    });
  });

  group('Urdu speech', () {
    for (final (gender, want, feel) in [
      (UrduGender.feminine, 'چاہتی ہوں', 'محسوس کرتی ہوں'),
      (UrduGender.masculine, 'چاہتا ہوں', 'محسوس کرتا ہوں'),
    ]) {
      testWidgets('the board speaks as a ${gender.name} child', (tester) async {
        final state = _state()..setLocale(const Locale('ur'));
        state.updateChild(
          id: 'demo-child',
          name: 'X',
          supportLevel: 'Beginner',
          speechGender: gender,
        );
        await tester.pumpWidget(_app(AacScreen(appState: state), locale: 'ur'));
        await tester.pumpAndSettle();
        expect(find.text(want), findsOneWidget);
        expect(find.text(feel), findsOneWidget);

        for (final id in ['i_want', 'apple']) {
          final card = find.byKey(ValueKey('aac-card-$id'));
          await tester.ensureVisible(card);
          await tester.tap(card);
          await tester.pumpAndSettle();
        }
        final sentence = tester.widget<Text>(
          find.byKey(const ValueKey('aac-sentence')),
        );
        expect(sentence.data, 'میں ${cardById('apple')!.grammar.labelUr} $want.');
      });
    }

    testWidgets('setup asks, and remembers the answer', (tester) async {
      final store = InMemoryKeyValueStore();
      final state = _state(store: store);
      await tester.pumpWidget(_app(OnboardingScreen(appState: state)));
      await tester.enterText(
        find.byKey(const ValueKey('onboard-name')),
        'Sample',
      );
      Future<void> tap(String key) async {
        await tester.ensureVisible(find.byKey(ValueKey(key)));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey(key)));
        await tester.pumpAndSettle();
      }

      await tap('speech-gender-girl');
      await tester.enterText(find.byKey(const ValueKey('onboard-pin')), '1234');
      await tester.pump();
      await tap('onboard-start');

      final restarted = _state(store: store);
      await restarted.loadPersistedSettings();
      expect(restarted.selectedChild.speechGender, UrduGender.feminine);
    });
  });

  test('sessions saved at the same moment are all kept', () async {
    final store = InMemoryKeyValueStore();
    final repo = LocalProgressRepository(store: store);
    await Future.wait([for (var i = 0; i < 5; i++) repo.recordSession(_session(i))]);
    expect(await repo.getSessions('demo-child'), hasLength(5));

    final queue = OfflineSyncQueue(store: store);
    PendingWrite write(int i) => PendingWrite(
      id: 'w$i',
      kind: PendingWriteKind.session,
      childId: 'c',
      payload: const {},
      recordedAt: DateTime(2026),
    );
    await queue.enqueue(write(0));
    final reopened = OfflineSyncQueue(store: store);
    await Future.wait([for (var i = 1; i < 4; i++) reopened.enqueue(write(i))]);
    expect(await reopened.length, 4);
    expect(await OfflineSyncQueue(store: store).length, 4);
  });

  testWidgets('the learning path screen still opens', (tester) async {
    await tester.pumpWidget(_app(LearningPathScreen(appState: _state())));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
