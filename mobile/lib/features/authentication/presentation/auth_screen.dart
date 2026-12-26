import 'package:flutter/material.dart';

import '../../../core/services/app_services.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../domain/auth_outcome.dart';

class AuthScreen extends StatefulWidget {
  const AuthScreen({required this.appState, super.key});

  final AppState appState;

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final email = TextEditingController();
  final password = TextEditingController();

  bool loading = false;
  bool _registering = false;
  AuthOutcome? _error;
  bool _resetSent = false;

  @override
  void dispose() {
    email.dispose();
    password.dispose();
    super.dispose();
  }

  Future<AuthOutcome?> _run(Future<AuthOutcome> Function() action) async {
    setState(() {
      loading = true;
      _error = null;
      _resetSent = false;
    });
    final outcome = await action();
    if (!mounted) return null;
    setState(() {
      loading = false;
      _error = outcome.ok ? null : outcome;
    });
    return outcome;
  }

  Future<void> _submit() async {
    final auth = widget.appState.authRepository;
    final outcome = await _run(
      () => _registering
          ? auth.register(email.text, password.text)
          : auth.signIn(email.text, password.text),
    );
    // The shell watches AppState, not this screen, so a successful sign-in
    // has to be reported or the caregiver stays on the form.
    if (outcome?.ok ?? false) widget.appState.markSignedIn();
  }

  Future<void> _resetPassword() async {
    final outcome = await _run(
      () => widget.appState.authRepository.sendPasswordReset(email.text),
    );
    if (mounted && (outcome?.ok ?? false)) setState(() => _resetSent = true);
  }

  String _message(AppLocalizations l10n, AuthOutcome outcome) =>
      switch (outcome) {
        AuthOutcome.missingFields => l10n.authErrorRequired,
        AuthOutcome.invalidEmail => l10n.authErrorInvalidEmail,
        AuthOutcome.wrongCredentials => l10n.authErrorWrongCredentials,
        AuthOutcome.emailInUse => l10n.authErrorEmailInUse,
        AuthOutcome.weakPassword => l10n.authErrorWeakPassword,
        AuthOutcome.network => l10n.authErrorNetwork,
        AuthOutcome.tooManyAttempts => l10n.authErrorTooManyAttempts,
        AuthOutcome.success ||
        AuthOutcome.unavailable => l10n.authErrorUnavailable,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final error = _error;
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(Icons.connect_without_contact, size: 64),
                const SizedBox(height: 20),
                Text(
                  l10n.authWelcome,
                  style: Theme.of(context).textTheme.headlineMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(l10n.authTagline, textAlign: TextAlign.center),
                const SizedBox(height: 28),
                TextField(
                  controller: email,
                  keyboardType: TextInputType.emailAddress,
                  autocorrect: false,
                  autofillHints: const [AutofillHints.email],
                  decoration: InputDecoration(labelText: l10n.parentEmail),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: password,
                  obscureText: true,
                  autofillHints: [
                    _registering
                        ? AutofillHints.newPassword
                        : AutofillHints.password,
                  ],
                  decoration: InputDecoration(labelText: l10n.password),
                ),
                if (error != null || _resetSent)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        error != null
                            ? _message(l10n, error)
                            : l10n.authResetSent,
                        style: error == null
                            ? null
                            : TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                      ),
                    ),
                  ),
                const SizedBox(height: 20),
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 56),
                  child: FilledButton(
                    onPressed: loading ? null : _submit,
                    child: Text(
                      loading
                          ? l10n.signingIn
                          : _registering
                          ? l10n.createParentAccount
                          : l10n.signIn,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                if (!_registering)
                  TextButton(
                    onPressed: loading ? null : _resetPassword,
                    child: Text(l10n.authForgotPassword),
                  ),
                TextButton(
                  onPressed: loading
                      ? null
                      : () => setState(() {
                          _registering = !_registering;
                          _error = null;
                          _resetSent = false;
                        }),
                  child: Text(
                    _registering
                        ? l10n.authHaveAccount
                        : l10n.createParentAccount,
                  ),
                ),
                // A child must be able to use the app with no internet and
                // no account, so the backend never becomes a locked door.
                TextButton(
                  onPressed: loading
                      ? null
                      : widget.appState.continueWithoutAccount,
                  child: Text(l10n.authContinueWithout),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
