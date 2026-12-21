import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;

import 'gdrive_loopback_stub.dart' if (dart.library.io) 'gdrive_loopback_io.dart';
import 'google_config.dart';
import 'models.dart';

/// Only the app's own hidden folder in the user's Drive: NoteVault cannot
/// see or touch any other file.
const driveScope = 'https://www.googleapis.com/auth/drive.appdata';

class DriveFile {
  final String id, md5;
  DriveFile(this.id, this.md5);
}

class NeedsSignIn implements Exception {
  @override
  String toString() => 'Google Drive needs you to sign in again';
}

/// Signs in to Google and talks to the Drive appDataFolder.
///
/// Android, iOS and web use the system Google sign-in (google_sign_in);
/// Windows, macOS and Linux use the browser with a loopback redirect and keep
/// a refresh token in the sync settings.
class GDrive {
  final SyncSettings Function() _settings;
  final Future<void> Function() save;
  GDrive(this._settings, this.save);
  SyncSettings get sc => _settings();

  static bool get _native => kIsWeb || defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;

  /// Whether this build has the client IDs it needs on this platform.
  static bool get configured => _native ? googleWebClientId.isNotEmpty : googleDesktopClientId.isNotEmpty && googleDesktopClientSecret.isNotEmpty;

  static Future<void>? _init;
  static Future<void> _ensureInit() => _init ??= GoogleSignIn.instance.initialize(
        clientId: kIsWeb ? googleWebClientId : null,
        serverClientId: !kIsWeb && defaultTargetPlatform == TargetPlatform.android ? googleWebClientId : null,
      );

  String? _token;
  int _tokenExp = 0;
  GoogleSignInAccount? _account;

  /// The authorization client for the chosen Google account, so renewing the
  /// token silently works even with several accounts on the phone.
  Future<GoogleSignInAuthorizationClient> _client({bool interactive = false}) async {
    await _ensureInit();
    final g = GoogleSignIn.instance;
    if (_account == null && g.supportsAuthenticate()) {
      try {
        _account = interactive ? await g.authenticate(scopeHint: [driveScope]) : await g.attemptLightweightAuthentication();
      } catch (_) {
        if (interactive) rethrow;
      }
    }
    return _account?.authorizationClient ?? g.authorizationClient;
  }

  /// Interactive: shows Google's account and consent screens.
  Future<void> connect() async {
    if (!configured) throw Exception('Google Drive is not set up in this build yet');
    if (_native) {
      final a = await (await _client(interactive: true)).authorizeScopes([driveScope]);
      _token = a.accessToken;
      _tokenExp = DateTime.now().millisecondsSinceEpoch + 50 * 60000;
    } else {
      final j = await loopbackSignIn(clientId: googleDesktopClientId, clientSecret: googleDesktopClientSecret, scope: driveScope);
      final rt = j['refresh_token'] as String?;
      if (rt == null) throw Exception('Google did not return a refresh token');
      sc.gdriveRefresh = rt;
      _take(j);
    }
    sc.gdriveConnected = true;
    await save();
  }

  Future<void> disconnect() async {
    final t = _token;
    _token = null;
    try {
      if (_native) {
        await _ensureInit();
        if (t != null) await GoogleSignIn.instance.authorizationClient.clearAuthorizationToken(accessToken: t);
        await GoogleSignIn.instance.disconnect();
        _account = null;
      } else if (sc.gdriveRefresh.isNotEmpty) {
        await http.post(Uri.parse('https://oauth2.googleapis.com/revoke'), body: {'token': sc.gdriveRefresh});
      }
    } catch (_) {}
    sc.gdriveRefresh = '';
    sc.gdriveConnected = false;
    await save();
  }

  void _take(Map<String, dynamic> j) {
    _token = j['access_token'] as String?;
    _tokenExp = DateTime.now().millisecondsSinceEpoch + ((j['expires_in'] as num?)?.toInt() ?? 3600) * 1000 - 120000;
  }

  /// A valid access token without showing any UI; throws [NeedsSignIn].
  Future<String> _accessToken() async {
    if (_token != null && DateTime.now().millisecondsSinceEpoch < _tokenExp) return _token!;
    if (_native) {
      final a = await (await _client()).authorizationForScopes([driveScope]);
      if (a == null) throw NeedsSignIn();
      _token = a.accessToken;
      _tokenExp = DateTime.now().millisecondsSinceEpoch + 50 * 60000;
      return _token!;
    }
    if (sc.gdriveRefresh.isEmpty) throw NeedsSignIn();
    final r = await http.post(Uri.parse('https://oauth2.googleapis.com/token'), body: {
      'client_id': googleDesktopClientId,
      'client_secret': googleDesktopClientSecret,
      'refresh_token': sc.gdriveRefresh,
      'grant_type': 'refresh_token',
    });
    final j = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode == 400 || r.statusCode == 401) throw NeedsSignIn();
    if (r.statusCode >= 300) throw Exception('Google: ${j['error_description'] ?? j['error'] ?? r.statusCode}');
    _take(j);
    return _token!;
  }

  /// Sends a request with the access token; refreshes it once on a 401.
  Future<http.Response> _send(String method, Uri url, {Map<String, String> headers = const {}, Object? body}) async {
    for (var attempt = 0;; attempt++) {
      final t = await _accessToken();
      final req = http.Request(method, url)..headers.addAll({...headers, 'Authorization': 'Bearer $t'});
      if (body is String) req.body = body;
      if (body is List<int>) req.bodyBytes = body;
      final r = await http.Response.fromStream(await req.send());
      if (r.statusCode == 401 && attempt == 0) {
        _token = null;
        if (_native) {
          try {
            await GoogleSignIn.instance.authorizationClient.clearAuthorizationToken(accessToken: t);
          } catch (_) {}
        }
        continue;
      }
      if (r.statusCode == 401) throw NeedsSignIn();
      if (r.statusCode >= 300) {
        String msg;
        try {
          msg = jsonDecode(r.body)['error']['message'];
        } catch (_) {
          msg = 'HTTP ${r.statusCode}';
        }
        throw Exception('Google Drive: $msg');
      }
      return r;
    }
  }

  static const _api = 'https://www.googleapis.com/drive/v3/files';
  static const _upload = 'https://www.googleapis.com/upload/drive/v3/files';

  Future<DriveFile?> find(String name) async {
    final r = await _send('GET', Uri.parse(_api).replace(queryParameters: {
      'spaces': 'appDataFolder',
      'q': "name = '$name' and trashed = false",
      'fields': 'files(id,md5Checksum,modifiedTime)',
      'orderBy': 'modifiedTime desc',
    }));
    final files = (jsonDecode(r.body)['files'] as List?) ?? [];
    if (files.isEmpty) return null;
    return DriveFile(files.first['id'], files.first['md5Checksum'] ?? '');
  }

  Future<String> download(String id) async {
    final r = await _send('GET', Uri.parse('$_api/$id').replace(queryParameters: {'alt': 'media'}));
    return utf8.decode(r.bodyBytes);
  }

  /// Creates or replaces the file; returns its new state.
  Future<DriveFile> upload(String name, String? id, String text) async {
    final http.Response r;
    if (id != null) {
      r = await _send('PATCH', Uri.parse('$_upload/$id?uploadType=media&fields=id,md5Checksum'), headers: {'Content-Type': 'application/json'}, body: utf8.encode(text));
    } else {
      const b = 'notevault-boundary-7d1f3a';
      final meta = jsonEncode({'name': name, 'parents': ['appDataFolder'], 'mimeType': 'application/json'});
      final body = '--$b\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n$meta\r\n--$b\r\nContent-Type: application/json\r\n\r\n$text\r\n--$b--';
      r = await _send('POST', Uri.parse('$_upload?uploadType=multipart&fields=id,md5Checksum'), headers: {'Content-Type': 'multipart/related; boundary=$b'}, body: utf8.encode(body));
    }
    final j = jsonDecode(r.body);
    return DriveFile(j['id'], j['md5Checksum'] ?? '');
  }
}
