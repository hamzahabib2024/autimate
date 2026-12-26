import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:autimate/core/data/local_store.dart';
import 'package:autimate/core/services/app_services.dart';
import 'package:autimate/features/authentication/data/firebase_auth_repository.dart';
import 'package:autimate/features/authentication/domain/auth_outcome.dart';
import 'package:autimate/features/authentication/presentation/auth_screen.dart';
import 'package:autimate/l10n/generated/app_localizations.dart';

/// Stands in for the Firebase SDK, failing with whichever code is set.
class _FakeFirebaseAuth implements FirebaseAuth {
  String? failWith;
  final List<String> calls = [];

  Future<UserCredential> _answer(String call) async {
    calls.add(call);
    if (failWith != null) throw FirebaseAuthException(code: failWith!);
    return _FakeCredential();
  }

  @override
  Future<UserCredential> signInWithEmailAndPassword({
    required String email,
    required String password,
  }) => _answer('signIn $email');

  @override
  Future<UserCredential> createUserWithEmailAndPassword({
    required String email,
    required String password,
  }) => _answer('register $email');

  @override
  Future<void> sendPasswordResetEmail({
    required String email,
    ActionCodeSettings? actionCodeSettings,
  }) => _answer('reset $email');

  @override
  User? get currentUser => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeCredential implements UserCredential {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _FakeFirebaseAuth firebase;
  late FirebaseAuthRepository auth;

  setUp(() {
    firebase = _FakeFirebaseAuth();
    auth = FirebaseAuthRepository(auth: firebase);
  });

  group('FirebaseAuthRepository', () {
    test('signs in with a trimmed address', () async {
      expect(await auth.signIn(' a@b.c ', 'secret'), AuthOutcome.success);
      expect(firebase.calls, ['signIn a@b.c']);
    });

    test('a failed sign-in never creates an account', () async {
      for (final code in ['invalid-credential', 'user-not-found']) {
        firebase.failWith = code;
        expect(
          await auth.signIn('typo@b.c', 'secret'),
          AuthOutcome.wrongCredentials,
        );
      }
      expect(firebase.calls, everyElement(startsWith('signIn')));
    });

    test('each failure keeps its reason', () async {
      const expected = {
        'invalid-email': AuthOutcome.invalidEmail,
        'wrong-password': AuthOutcome.wrongCredentials,
        'email-already-in-use': AuthOutcome.emailInUse,
        'weak-password': AuthOutcome.weakPassword,
        'network-request-failed': AuthOutcome.network,
        'too-many-requests': AuthOutcome.tooManyAttempts,
        'operation-not-allowed': AuthOutcome.unavailable,
      };
      for (final MapEntry(key: code, value: outcome) in expected.entries) {
        firebase.failWith = code;
        expect(await auth.register('a@b.c', 'x'), outcome, reason: code);
      }
    });

    test('blank fields never reach the server', () async {
      expect(await auth.signIn(' ', 'x'), AuthOutcome.missingFields);
      expect(await auth.register('a@b.c', ''), AuthOutcome.missingFields);
      expect(await auth.sendPasswordReset(''), AuthOutcome.missingFields);
      expect(firebase.calls, isEmpty);
    });

    test('a reset does not reveal whether an address is registered', () async {
      firebase.failWith = 'user-not-found';
      expect(await auth.sendPasswordReset('a@b.c'), AuthOutcome.success);
    });
  });

  group('AuthScreen', () {
    late AppState state;

    Future<void> show(WidgetTester tester, {String locale = 'en'}) async {
      state = AppState(auth, MockTtsService());
      await tester.pumpWidget(
        MaterialApp(
          locale: Locale(locale),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AuthScreen(appState: state),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> fill(WidgetTester tester) async {
      await tester.enterText(find.byType(TextField).first, 'a@b.c');
      await tester.enterText(find.byType(TextField).last, 'secret');
    }

    Future<void> tap(WidgetTester tester, Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    testWidgets('creating an account registers and signs in', (tester) async {
      await show(tester);
      await tap(tester, find.text('Create a parent account'));
      await fill(tester);
      await tap(tester, find.byType(FilledButton));
      expect(firebase.calls, ['register a@b.c']);
      expect(state.signedIn, isTrue);
    });

    testWidgets('a wrong password says so and stays signed out', (
      tester,
    ) async {
      firebase.failWith = 'invalid-credential';
      await show(tester);
      await fill(tester);
      await tap(tester, find.byType(FilledButton));
      expect(find.textContaining('is not correct'), findsOneWidget);
      expect(state.signedIn, isFalse);
    });

    testWidgets('forgot password sends a reset', (tester) async {
      await show(tester);
      await fill(tester);
      await tap(tester, find.text('Forgot password?'));
      expect(firebase.calls, ['reset a@b.c']);
      expect(find.textContaining('reset link'), findsOneWidget);
      expect(state.signedIn, isFalse);
    });

    testWidgets('the form lays out in Urdu', (tester) async {
      firebase.failWith = 'network-request-failed';
      await show(tester, locale: 'ur');
      await fill(tester);
      await tap(tester, find.byType(FilledButton));
      expect(find.textContaining('انٹرنیٹ'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  test('using the app without an account survives a restart', () async {
    final store = InMemoryKeyValueStore();
    AppState launch() => AppState(auth, MockTtsService(), settingsStore: store);

    final first = launch();
    expect(first.signedIn, isFalse);
    first.continueWithoutAccount();
    await first.persistSettings();

    final second = launch();
    await second.loadPersistedSettings();
    expect(second.signedIn, isTrue);
    expect(second.localOnly, isTrue);

    await second.signOut();
    await second.persistSettings();
    final third = launch();
    await third.loadPersistedSettings();
    expect(third.signedIn, isFalse);
  });
}
