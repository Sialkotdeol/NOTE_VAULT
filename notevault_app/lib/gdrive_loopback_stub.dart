/// Web build: there is no local HTTP server, so the desktop sign-in is unavailable.
Future<Map<String, dynamic>> loopbackSignIn({required String clientId, required String clientSecret, required String scope}) =>
    throw UnsupportedError('Google sign-in through the browser is only available on desktop');
