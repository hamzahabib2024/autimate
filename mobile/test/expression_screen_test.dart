import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:autimate/core/services/app_services.dart';
import 'package:autimate/features/ai/domain/ai_contracts.dart';
import 'package:autimate/features/ai/domain/expression_practice_engine.dart';
import 'package:autimate/features/emotion_recognition/presentation/expression_screen.dart';

import 'helpers/test_app.dart';

class FakeExpressionService implements ExpressionPracticeService {
  final StreamController<ExpressionReading> controller =
      StreamController<ExpressionReading>.broadcast();
  bool supported = true;

  @override
  Future<bool> isSupported() async => supported;

  @override
  Stream<ExpressionReading> start() => controller.stream;

  @override
  Future<void> stop() async {}
}

class PreviewExpressionService extends FakeExpressionService
    implements CameraPreviewSource {
  @override
  Widget? buildPreview({Widget? placeholder}) =>
      const SizedBox(key: ValueKey('fake-preview'));
}

class DeniedPermissions implements CameraPermissionService {
  @override
  Future<CameraPermissionStatus> status() async =>
      CameraPermissionStatus.permanentlyDenied;

  @override
  Future<CameraPermissionStatus> request() async =>
      CameraPermissionStatus.permanentlyDenied;

  @override
  Future<bool> openSettings() async => true;
}

void main() {
  AppState appState() => AppState(MockAuthRepository(), MockTtsService());

  testWidgets('unsupported devices see the unsupported state', (tester) async {
    final service = FakeExpressionService()..supported = false;
    await tester.pumpWidget(
      testApp(ExpressionPracticeScreen(appState: appState(), service: service)),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('Expression practice is not available on this device.'),
      findsOneWidget,
    );
  });

  testWidgets('loading state offers the start action', (tester) async {
    final service = FakeExpressionService();
    await tester.pumpWidget(
      testApp(
        ExpressionPracticeScreen(
          appState: appState(),
          service: service,
          permissions: const AutoGrantCameraPermissions(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Start practice'), findsOneWidget);
  });

  testWidgets('practicing shows progress and awards stars on completion', (
    tester,
  ) async {
    final service = FakeExpressionService();
    var ticks = 0;
    // Every engine.feed call advances 100 ms so holds complete in tests.
    final engine = ExpressionSessionEngine(
      config: const ExpressionPracticeConfig(repsTarget: 1),
      clock: () =>
          DateTime(2026, 8, 22, 10).add(Duration(milliseconds: 100 * ticks++)),
    );
    final state = appState();
    final starsBefore = state.stars;

    await tester.pumpWidget(
      testApp(
        ExpressionPracticeScreen(
          appState: state,
          service: service,
          engine: engine,
          permissions: const AutoGrantCameraPermissions(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Start practice'));
    await tester.pumpAndSettle();

    expect(find.text('Hold a big smile for one second'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    for (var i = 0; i < 12; i++) {
      service.controller.add(_reading(0.9));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();

    expect(find.text('Great smiling! 1 stars earned'), findsOneWidget);
    expect(state.stars, starsBefore + 1);
    final sessions = await state.progressRepository.getSessions(
      state.selectedChild.id,
    );
    expect(sessions.single.result.activityType, 'expression');
  });

  testWidgets('a preview-capable service replaces the icon placeholder', (
    tester,
  ) async {
    await tester.pumpWidget(
      testApp(
        ExpressionPracticeScreen(
          appState: appState(),
          service: PreviewExpressionService(),
          permissions: const AutoGrantCameraPermissions(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start practice'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('fake-preview')), findsOneWidget);
  });

  testWidgets('Urdu permanent-denial fallback renders right-to-left', (
    tester,
  ) async {
    await tester.pumpWidget(
      testApp(
        ExpressionPracticeScreen(
          appState: appState(),
          service: FakeExpressionService(),
          permissions: DeniedPermissions(),
        ),
        locale: const Locale('ur'),
      ),
    );
    await tester.pumpAndSettle();

    final settings = find.text('ترتیبات کھولیں');
    expect(settings, findsOneWidget);
    expect(Directionality.of(tester.element(settings)), TextDirection.rtl);
  });
}

ExpressionReading _reading(double smile) => ExpressionReading(
  faceDetected: true,
  smile: smile,
  leftEyeOpen: 0.9,
  rightEyeOpen: 0.9,
  headTiltDegrees: 0,
);
