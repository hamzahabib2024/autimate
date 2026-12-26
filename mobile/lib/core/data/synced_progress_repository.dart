import 'dart:async';
import 'dart:math';

import '../../features/communication/domain/card_ranker.dart';
import '../../features/emotion_recognition/domain/emotion_activity_engine.dart';
import '../../features/progress/domain/progress_models.dart';
import 'firebase/firestore_paths.dart';
import 'firebase/progress_codec.dart';
import 'offline_sync_queue.dart';

/// Progress that is always saved on the device first, then copied to the
/// caregiver's account.
///
/// Writing straight to Firestore was not safe here: its writes only finish
/// when the server answers, so offline they hang, and signed out they were
/// dropped. Now the local write is the one that counts and the copy waits in
/// [OfflineSyncQueue] until it can be delivered.
class SyncedProgressRepository implements ProgressRepository {
  SyncedProgressRepository({
    required ProgressRepository local,
    required ProgressRepository remote,
    required OfflineSyncQueue queue,
    required String Function() currentUid,
    required String Function() currentChildId,
    this.remoteTimeout = const Duration(seconds: 4),
  }) : _local = local,
       _remote = remote,
       _queue = queue,
       _uid = currentUid,
       _childId = currentChildId;

  final ProgressRepository _local;
  final ProgressRepository _remote;
  final OfflineSyncQueue _queue;
  final String Function() _uid;
  final String Function() _childId;

  /// How long a dashboard waits for the cloud before showing local data.
  final Duration remoteTimeout;

  /// Called after something is queued, so it can be sent promptly.
  void Function()? onQueued;

  static final Random _random = Random.secure();

  String _cloudId(String childId) =>
      FirestorePaths.cloudChildId(childId, _uid());

  Future<void> _enqueue(
    PendingWriteKind kind,
    String childId,
    Map<String, dynamic> payload,
  ) async {
    if (childId.isEmpty) return;
    final now = DateTime.now();
    await _queue.enqueue(
      PendingWrite(
        id: '${now.microsecondsSinceEpoch}-${_random.nextInt(1 << 32)}',
        kind: kind,
        childId: _cloudId(childId),
        payload: payload,
        recordedAt: now,
      ),
    );
    onQueued?.call();
  }

  @override
  Future<void> recordSession(SessionResult result) async {
    await _local.recordSession(result);
    await _enqueue(
      PendingWriteKind.session,
      result.childId,
      ProgressCodec.sessionToMap(result),
    );
  }

  @override
  Future<void> recordCardUsage(CardUsageEvent event) async {
    await _local.recordCardUsage(event);
    await _enqueue(
      PendingWriteKind.cardUsage,
      _childId(),
      ProgressCodec.usageToMap(event),
    );
  }

  @override
  Future<void> recordObservation(ObservationNote note) async {
    await _local.recordObservation(note);
    await _enqueue(
      PendingWriteKind.observation,
      note.childId,
      ProgressCodec.observationToMap(note),
    );
  }

  Future<List<T>> _fetch<T>(Future<List<T>> Function() read) async {
    if (_uid().isEmpty) return const [];
    try {
      return await read().timeout(remoteTimeout);
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<List<ProgressRecord>> getSessions(String childId) async {
    final merged = <String, ProgressRecord>{};
    void add(ProgressRecord record) {
      final result = record.result;
      merged['${result.completedAt.toIso8601String()}|${result.activityType}'
              '|${result.score}|${result.total}'] =
          record;
    }

    for (final record in await _fetch(
      () => _remote.getSessions(_cloudId(childId)),
    )) {
      add(
        ProgressCodec.sessionFromMap({
          ...ProgressCodec.sessionToMap(
            record.result,
            recordedAt: record.recordedAt,
          ),
          'childId': childId,
        }),
      );
    }
    (await _local.getSessions(childId)).forEach(add);
    return List.unmodifiable(
      merged.values.toList()
        ..sort((a, b) => a.recordedAt.compareTo(b.recordedAt)),
    );
  }

  /// Local only: this ranks the cards on a child's talking board, which must
  /// never wait for a network.
  @override
  Future<List<CardUsageEvent>> getCardUsage(String childId) =>
      _local.getCardUsage(childId);

  @override
  Future<List<ObservationNote>> getObservations(String childId) async {
    final merged = <String, ObservationNote>{};
    void add(ObservationNote note) =>
        merged['${note.createdAt.toIso8601String()}|${note.note}'] = note;

    for (final note in await _fetch(
      () => _remote.getObservations(_cloudId(childId)),
    )) {
      add(
        ObservationNote(
          childId: childId,
          note: note.note,
          authorRole: note.authorRole,
          createdAt: note.createdAt,
          tag: note.tag,
        ),
      );
    }
    (await _local.getObservations(childId)).forEach(add);
    return List.unmodifiable(
      merged.values.toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt)),
    );
  }
}
