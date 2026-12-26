import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../features/progress/domain/progress_models.dart';
import '../services/app_services.dart';
import 'backend_contracts.dart';
import 'firebase/firestore_paths.dart';
import 'local_store.dart';

/// Keeps the children on this device in step with the caregiver's account.
///
/// Order matters: the security rules refuse progress for a child whose
/// document does not exist yet, so profiles always go up before [drain] is
/// allowed to replay queued progress.
///
/// Every failure is quiet and retried later. Nothing here may interrupt a
/// child using the app.
class AccountSync {
  AccountSync({
    required this.appState,
    required this.children,
    required this.localProgress,
    required this.store,
    required this.currentUid,
    required this.drain,
    this.timeout = const Duration(seconds: 10),
    this.retryAfter = const Duration(seconds: 30),
  });

  final AppState appState;
  final ChildRepository children;
  final ProgressRepository localProgress;
  final KeyValueStore store;
  final String Function() currentUid;
  final Future<void> Function() drain;
  final Duration timeout;
  final Duration retryAfter;

  static const String ownerKey = 'autimate.account.owner';
  static const String _syncedKey = 'autimate.account.syncedChildren.v1';

  /// What the account last agreed on, per local child id. A profile that
  /// differs from this was edited here and still has to be sent.
  Map<String, String> _synced = {};
  String _pulledFor = '';
  bool _running = false;
  bool _again = false;
  DateTime? _retryAt;

  void start() {
    appState.addListener(sync);
    unawaited(sync());
  }

  void dispose() => appState.removeListener(sync);

  String _fingerprint(ChildProfile child) =>
      jsonEncode([
        child.name,
        child.supportLevel,
        if (child.speechGender != null) child.speechGender!.name,
      ]);

  bool get _hasUnsent => appState.children.any(
    (child) => _synced[child.id] != _fingerprint(child),
  );

  /// Safe to call at any time and as often as wanted.
  Future<void> sync({bool force = false}) async {
    final uid = currentUid();
    if (uid.isEmpty || !appState.signedIn) {
      _pulledFor = '';
      _retryAt = null;
      return;
    }
    if (_running) {
      _again = true;
      return;
    }
    final settled = _pulledFor == uid && !_hasUnsent;
    if (settled && !force) return;
    final retryAt = _retryAt;
    if (retryAt != null && DateTime.now().isBefore(retryAt)) return;

    _running = true;
    try {
      if (_pulledFor != uid) await _pull(uid);
      if (currentUid() == uid && appState.onboarded) {
        await _push(uid);
        await drain();
      }
      _retryAt = null;
    } catch (error) {
      debugPrint('Account sync postponed: $error');
      _retryAt = DateTime.now().add(retryAfter);
    } finally {
      _running = false;
    }
    if (_again) {
      _again = false;
      unawaited(sync(force: true));
    }
  }

  Future<void> _pull(String uid) async {
    final owner = await store.read(ownerKey);
    if (owner != null && owner != uid) {
      // A different caregiver on the same device. The previous family's
      // children must be neither shown to them nor copied to their account.
      _synced = {};
      await store.remove(_syncedKey);
      await appState.resetForNewAccount();
    } else {
      _synced = _decode(await store.read(_syncedKey));
    }
    await store.write(ownerKey, uid);

    final remote = await children.getChildren().timeout(timeout);
    if (currentUid() != uid) return;

    final local = {
      if (appState.onboarded)
        for (final child in appState.children) child.id: child,
    };
    final merged = Map.of(local);
    for (final cloud in remote) {
      final localId = local.containsKey(FirestorePaths.legacyChildId) &&
              cloud.id ==
                  FirestorePaths.cloudChildId(FirestorePaths.legacyChildId, uid)
          ? FirestorePaths.legacyChildId
          : cloud.id;
      final incoming = ChildProfile(
        id: localId,
        name: cloud.name,
        supportLevel: cloud.supportLevel,
        speechGender: cloud.speechGender,
      );
      final existing = local[localId];
      final editedHere = existing != null &&
          _synced.containsKey(localId) &&
          _synced[localId] != _fingerprint(existing);
      if (!editedHere) {
        merged[localId] = incoming;
        _synced[localId] = _fingerprint(incoming);
      }
      if (owner == null) await _dropDuplicate(merged, local, incoming);
    }
    if (currentUid() != uid) return;
    if (remote.isNotEmpty) {
      await appState.applyAccountChildren(merged.values.toList());
    }
    await _save();
    _pulledFor = uid;
  }

  /// First-run setup asks for the child's name before the caregiver signs in,
  /// so a second device would otherwise add the same child again. Only a
  /// profile with the same name and no history of its own is folded away.
  Future<void> _dropDuplicate(
    Map<String, ChildProfile> merged,
    Map<String, ChildProfile> local,
    ChildProfile incoming,
  ) async {
    for (final child in local.values) {
      if (child.id == incoming.id ||
          child.name.trim().toLowerCase() !=
              incoming.name.trim().toLowerCase()) {
        continue;
      }
      final unused =
          (await localProgress.getSessions(child.id)).isEmpty &&
          (await localProgress.getObservations(child.id)).isEmpty;
      if (unused) merged.remove(child.id);
    }
  }

  Future<void> _push(String uid) async {
    Object? failure;
    for (final child in appState.children) {
      final print = _fingerprint(child);
      if (_synced[child.id] == print) continue;
      try {
        await children
            .saveChild(
              ChildProfile(
                id: FirestorePaths.cloudChildId(child.id, uid),
                name: child.name,
                supportLevel: child.supportLevel,
                speechGender: child.speechGender,
              ),
            )
            .timeout(timeout);
        if (currentUid() != uid) return;
        _synced[child.id] = print;
      } catch (error) {
        // One refused profile must not hold back the others.
        failure = error;
      }
    }
    await _save();
    if (failure != null) {
      await drain();
      throw failure;
    }
  }

  Future<void> _save() => store.write(_syncedKey, jsonEncode(_synced));

  static Map<String, String> _decode(String? raw) {
    try {
      return (jsonDecode(raw ?? '{}') as Map).cast<String, String>().map(
        MapEntry.new,
      );
    } catch (_) {
      return {};
    }
  }
}
