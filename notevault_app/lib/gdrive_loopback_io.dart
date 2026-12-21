import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

String _b64url(List<int> b) => base64Url.encode(b).replaceAll('=', '');

/// Google's OAuth flow for installed desktop apps: opens the browser, catches
/// the redirect on a one-shot server at 127.0.0.1 and swaps the code (with a
/// PKCE verifier) for tokens. Returns Google's token response.
Future<Map<String, dynamic>> loopbackSignIn({required String clientId, required String clientSecret, required String scope}) async {
  final rnd = Random.secure();
  final verifier = _b64url(List.generate(48, (_) => rnd.nextInt(256)));
  final state = _b64url(List.generate(16, (_) => rnd.nextInt(256)));
  final challenge = _b64url((await Sha256().hash(utf8.encode(verifier))).bytes);
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final redirect = 'http://127.0.0.1:${server.port}';
  try {
    final url = Uri.https('accounts.google.com', '/o/oauth2/v2/auth', {
      'client_id': clientId,
      'redirect_uri': redirect,
      'response_type': 'code',
      'scope': scope,
      'code_challenge': challenge,
      'code_challenge_method': 'S256',
      'state': state,
      'access_type': 'offline',
      'prompt': 'consent',
    });
    if (!await launchUrl(url, mode: LaunchMode.externalApplication)) throw Exception('Could not open the browser');
    String? code;
    await for (final req in server.timeout(const Duration(minutes: 5))) {
      final q = req.uri.queryParameters;
      if (!q.containsKey('code') && !q.containsKey('error')) {
        req.response.statusCode = 404;
        await req.response.close();
        continue;
      }
      final ok = q['state'] == state && q['code'] != null;
      req.response.headers.contentType = ContentType.html;
      req.response.write('<!doctype html><meta charset="utf-8"><title>NoteVault</title>'
          '<body style="font:18px system-ui;text-align:center;padding-top:20vh">'
          '${ok ? 'NoteVault is connected to Google Drive. You can close this tab.' : 'Google sign-in was cancelled. You can close this tab.'}</body>');
      await req.response.close();
      if (!ok) throw Exception(q['error'] == 'access_denied' ? 'Google sign-in was cancelled' : 'Google sign-in failed (${q['error'] ?? 'bad state'})');
      code = q['code'];
      break;
    }
    if (code == null) throw Exception('Google sign-in timed out');
    final r = await http.post(Uri.parse('https://oauth2.googleapis.com/token'), body: {
      'code': code,
      'client_id': clientId,
      'client_secret': clientSecret,
      'redirect_uri': redirect,
      'grant_type': 'authorization_code',
      'code_verifier': verifier,
    });
    final j = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode >= 300) throw Exception('Google: ${j['error_description'] ?? j['error'] ?? r.statusCode}');
    return j;
  } on TimeoutException {
    throw Exception('Google sign-in timed out');
  } finally {
    await server.close(force: true);
  }
}
