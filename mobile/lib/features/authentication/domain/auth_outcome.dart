/// What happened when a caregiver tried to authenticate.
///
/// The form needs the reason, not just a yes or no: "wrong password" and
/// "no internet" ask a parent to do completely different things.
enum AuthOutcome {
  success,
  missingFields,
  invalidEmail,

  /// Wrong password or no such account. Firebase deliberately does not say
  /// which, so that addresses cannot be probed; neither may the message.
  wrongCredentials,
  emailInUse,
  weakPassword,
  network,
  tooManyAttempts,
  unavailable;

  bool get ok => this == AuthOutcome.success;
}
