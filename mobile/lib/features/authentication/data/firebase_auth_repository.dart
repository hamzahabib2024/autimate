import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import '../../../core/services/app_services.dart';
import '../domain/auth_outcome.dart';

/// Firebase Authentication for **caregivers only**.
///
/// A scope rule this class exists to hold: the child never has an account.
/// Children are profiles owned by a caregiver, which is why there is no
/// child sign-in path here and why [uid] is the caregiver's — it is the
/// Firestore ownership key that `firestore.rules` checks against.
///
/// Every failure resolves to an [AuthOutcome] rather than an exception. The
/// caller is a sign-in form, and a thrown `FirebaseAuthException` there
/// would surface a raw error code to a parent.
class FirebaseAuthRepository implements AuthRepository {
  FirebaseAuthRepository({FirebaseAuth? auth})
    : _auth = auth ?? FirebaseAuth.instance;

  final FirebaseAuth _auth;

  /// The signed-in caregiver's id, or empty when signed out. Repositories
  /// read this on every call rather than caching it.
  String get uid => _auth.currentUser?.uid ?? '';

  bool get isSignedIn => _auth.currentUser != null;

  /// True until a caregiver has authenticated. Firebase persists sessions
  /// across launches, so a returning caregiver is not asked again.
  @override
  bool get requiresSignIn => !isSignedIn;

  /// Never registers on failure. It used to, which meant a mistyped email
  /// silently created a second, empty account.
  @override
  Future<AuthOutcome> signIn(String email, String password) {
    if (email.trim().isEmpty || password.isEmpty) {
      return Future.value(AuthOutcome.missingFields);
    }
    return _attempt(
      () => _auth.signInWithEmailAndPassword(
        email: email.trim(),
        password: password,
      ),
    );
  }

  /// Creates a caregiver account. Teacher accounts are created the same way
  /// and distinguished by the role written alongside their profile, not by
  /// a different credential type.
  @override
  Future<AuthOutcome> register(String email, String password) {
    if (email.trim().isEmpty || password.isEmpty) {
      return Future.value(AuthOutcome.missingFields);
    }
    return _attempt(
      () => _auth.createUserWithEmailAndPassword(
        email: email.trim(),
        password: password,
      ),
    );
  }

  @override
  Future<AuthOutcome> sendPasswordReset(String email) async {
    if (email.trim().isEmpty) return AuthOutcome.missingFields;
    final outcome = await _attempt(
      () => _auth.sendPasswordResetEmail(email: email.trim()),
    );
    // Older projects do report an unknown address. Passing that on would
    // tell a stranger who has an account.
    return outcome == AuthOutcome.wrongCredentials
        ? AuthOutcome.success
        : outcome;
  }

  @override
  Future<void> signOut() async {
    try {
      await _auth.signOut();
    } catch (error) {
      debugPrint('Sign-out failed: $error');
    }
  }

  Future<AuthOutcome> _attempt(Future<Object?> Function() action) async {
    try {
      await action();
      return AuthOutcome.success;
    } on FirebaseAuthException catch (error) {
      debugPrint('Caregiver authentication refused: ${error.code}');
      return switch (error.code) {
        'invalid-email' => AuthOutcome.invalidEmail,
        'user-not-found' ||
        'wrong-password' ||
        'invalid-credential' ||
        'INVALID_LOGIN_CREDENTIALS' => AuthOutcome.wrongCredentials,
        'email-already-in-use' => AuthOutcome.emailInUse,
        'weak-password' => AuthOutcome.weakPassword,
        'network-request-failed' => AuthOutcome.network,
        'too-many-requests' => AuthOutcome.tooManyAttempts,
        _ => AuthOutcome.unavailable,
      };
    } catch (error) {
      debugPrint('Caregiver authentication failed: $error');
      return AuthOutcome.unavailable;
    }
  }
}
