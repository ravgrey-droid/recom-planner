import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'config.dart';
import 'db.dart';

/// Резервні копії бази в Google Диск.
/// Вхід — OAuth для «Desktop app» (браузер + локальний редирект на 127.0.0.1, PKCE).
/// Доступ — лише drive.file: програма бачить тільки теку й файли, які створила сама.
class GDrive {
  static const _scope = 'https://www.googleapis.com/auth/drive.file';
  static const _keep = 14;

  String? _accessToken;
  DateTime _accessExp = DateTime(2000);

  bool get configured => config.gClientId.isNotEmpty && config.gClientSecret.isNotEmpty;
  bool get connected => config.gRefreshToken.isNotEmpty;

  // ---------- вхід ----------

  Future<void> signIn() async {
    if (!configured) throw 'Спершу вкажіть Client ID і Client secret';
    final verifier = _randomString(64);
    final challenge = base64Url.encode(sha256.convert(ascii.encode(verifier)).bytes).replaceAll('=', '');
    final state = _randomString(16);

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final redirect = 'http://127.0.0.1:${server.port}';
    final url = Uri.https('accounts.google.com', '/o/oauth2/v2/auth', {
      'client_id': config.gClientId,
      'redirect_uri': redirect,
      'response_type': 'code',
      'scope': _scope,
      'code_challenge': challenge,
      'code_challenge_method': 'S256',
      'access_type': 'offline',
      'prompt': 'consent',
      'state': state,
    });
    await Process.start('rundll32', ['url.dll,FileProtocolHandler', url.toString()]);

    String? code;
    String? error;
    try {
      await for (final req in server.timeout(const Duration(minutes: 5))) {
        final q = req.uri.queryParameters;
        if (!q.containsKey('code') && !q.containsKey('error')) {
          req.response.statusCode = 404;
          await req.response.close();
          continue;
        }
        if (q['state'] != state) {
          error = 'Невірний state';
        } else {
          code = q['code'];
          error = q['error'];
        }
        req.response.headers.contentType = ContentType.html;
        req.response.write('<html><meta charset="utf-8"><body style="font-family:sans-serif;padding:40px">'
            '<h2>${code != null ? 'Готово ✔ Можна закрити цю вкладку і повернутися до програми.' : 'Помилка входу: ${error ?? ''}'}</h2>'
            '</body></html>');
        await req.response.close();
        break;
      }
    } on TimeoutException {
      error = 'Час очікування входу вичерпано';
    } finally {
      await server.close(force: true);
    }
    if (code == null) throw 'Вхід не виконано: ${error ?? 'невідома помилка'}';

    final tok = await _postForm('https://oauth2.googleapis.com/token', {
      'code': code,
      'client_id': config.gClientId,
      'client_secret': config.gClientSecret,
      'redirect_uri': redirect,
      'grant_type': 'authorization_code',
      'code_verifier': verifier,
    });
    final refresh = tok['refresh_token'] as String?;
    if (refresh == null) throw 'Google не повернув refresh_token';
    config.gRefreshToken = refresh;
    _setAccess(tok);
    try {
      final about = await _getJson('https://www.googleapis.com/drive/v3/about?fields=user(emailAddress)');
      config.gEmail = (about['user']?['emailAddress'] as String?) ?? '';
    } catch (_) {
      config.gEmail = '';
    }
    config.gFolderId = '';
    await config.save();
  }

  Future<void> signOut() async {
    final t = config.gRefreshToken;
    config.gRefreshToken = '';
    config.gEmail = '';
    config.gFolderId = '';
    _accessToken = null;
    await config.save();
    if (t.isNotEmpty) {
      try {
        await _postForm('https://oauth2.googleapis.com/revoke', {'token': t});
      } catch (_) {}
    }
  }

  // ---------- копії ----------

  /// Зробити копію бази і вивантажити в теку на Диску. Повертає ім'я файлу.
  Future<String> backup(Store store) async {
    final folder = await _ensureFolder();
    final tmp = await Directory.systemTemp.createTemp('recom-gd-');
    try {
      final local = await store.backupTo(tmp.path);
      final name = p.basename(local);
      await _upload(File(local), name, folder);
      await _prune(folder);
      config.gLastBackup = DateTime.now().millisecondsSinceEpoch;
      await config.save();
      return name;
    } finally {
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    }
  }

  /// Раз на добу, якщо підключено.
  Future<void> autoBackup(Store store) async {
    if (!configured || !connected) return;
    final since = DateTime.now().millisecondsSinceEpoch - config.gLastBackup;
    if (since < const Duration(hours: 24).inMilliseconds) return;
    await backup(store);
  }

  String get folderUrl =>
      config.gFolderId.isEmpty ? '' : 'https://drive.google.com/drive/folders/${config.gFolderId}';

  Future<String> _ensureFolder() async {
    if (config.gFolderId.isNotEmpty) {
      try {
        final f = await _getJson(
            'https://www.googleapis.com/drive/v3/files/${config.gFolderId}?fields=id,trashed,name');
        if (f['trashed'] != true && f['name'] == config.gFolderName) return config.gFolderId;
      } catch (_) {}
    }
    final name = config.gFolderName;
    final q = "name = '${name.replaceAll("'", "\\'")}' and mimeType = 'application/vnd.google-apps.folder' and trashed = false";
    final found = await _getJson(Uri.https('www.googleapis.com', '/drive/v3/files',
        {'q': q, 'fields': 'files(id)', 'spaces': 'drive'}).toString());
    final files = (found['files'] as List?) ?? [];
    String id;
    if (files.isNotEmpty) {
      id = files.first['id'] as String;
    } else {
      final created = await _sendJson('POST', 'https://www.googleapis.com/drive/v3/files?fields=id',
          {'name': name, 'mimeType': 'application/vnd.google-apps.folder'});
      id = created['id'] as String;
    }
    config.gFolderId = id;
    await config.save();
    return id;
  }

  Future<void> _upload(File f, String name, String folderId) async {
    final boundary = 'recom${_randomString(16)}';
    final meta = jsonEncode({'name': name, 'parents': [folderId]});
    final body = BytesBuilder()
      ..add(utf8.encode('--$boundary\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n$meta\r\n'
          '--$boundary\r\nContent-Type: application/octet-stream\r\n\r\n'))
      ..add(await f.readAsBytes())
      ..add(utf8.encode('\r\n--$boundary--\r\n'));
    await _request('POST', 'https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id',
        body.takeBytes(), 'multipart/related; boundary=$boundary');
  }

  Future<void> _prune(String folderId) async {
    final list = await _getJson(Uri.https('www.googleapis.com', '/drive/v3/files', {
      'q': "'$folderId' in parents and trashed = false and name contains 'recom-planner-'",
      'orderBy': 'createdTime desc',
      'fields': 'files(id,name)',
      'pageSize': '100',
    }).toString());
    final files = (list['files'] as List?) ?? [];
    for (final f in files.skip(_keep)) {
      try {
        await _request('DELETE', 'https://www.googleapis.com/drive/v3/files/${f['id']}', null, null);
      } catch (_) {}
    }
  }

  // ---------- HTTP ----------

  void _setAccess(Map<String, dynamic> tok) {
    _accessToken = tok['access_token'] as String?;
    final exp = (tok['expires_in'] as num?)?.toInt() ?? 3600;
    _accessExp = DateTime.now().add(Duration(seconds: exp - 60));
  }

  Future<String> _token() async {
    if (_accessToken != null && DateTime.now().isBefore(_accessExp)) return _accessToken!;
    if (!connected) throw 'Не виконано вхід у Google';
    final tok = await _postForm('https://oauth2.googleapis.com/token', {
      'client_id': config.gClientId,
      'client_secret': config.gClientSecret,
      'refresh_token': config.gRefreshToken,
      'grant_type': 'refresh_token',
    });
    _setAccess(tok);
    return _accessToken!;
  }

  Future<Map<String, dynamic>> _getJson(String url) async =>
      _decode(await _request('GET', url, null, null));

  Future<Map<String, dynamic>> _sendJson(String method, String url, Object body) async =>
      _decode(await _request(method, url, utf8.encode(jsonEncode(body)), 'application/json; charset=UTF-8'));

  Map<String, dynamic> _decode(String s) => s.isEmpty ? {} : jsonDecode(s) as Map<String, dynamic>;

  Future<String> _request(String method, String url, List<int>? body, String? contentType) async {
    final token = await _token();
    final client = HttpClient();
    try {
      final req = await client.openUrl(method, Uri.parse(url));
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      if (contentType != null) req.headers.set(HttpHeaders.contentTypeHeader, contentType);
      if (body != null) {
        req.contentLength = body.length;
        req.add(body);
      }
      final res = await req.close();
      final text = await res.transform(utf8.decoder).join();
      if (res.statusCode >= 400) throw 'Google Диск: HTTP ${res.statusCode} $text';
      return text;
    } finally {
      client.close();
    }
  }

  Future<Map<String, dynamic>> _postForm(String url, Map<String, String> form) async {
    final client = HttpClient();
    try {
      final req = await client.postUrl(Uri.parse(url));
      req.headers.contentType = ContentType('application', 'x-www-form-urlencoded', charset: 'utf-8');
      req.write(Uri(queryParameters: form).query);
      final res = await req.close();
      final text = await res.transform(utf8.decoder).join();
      if (res.statusCode >= 400) throw 'Google: HTTP ${res.statusCode} $text';
      return text.isEmpty ? {} : jsonDecode(text) as Map<String, dynamic>;
    } finally {
      client.close();
    }
  }

  static String _randomString(int n) {
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~';
    final r = Random.secure();
    return List.generate(n, (_) => chars[r.nextInt(chars.length)]).join();
  }
}

final gdrive = GDrive();
