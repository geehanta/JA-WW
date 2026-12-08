// ---------------------------------------------------------------------------
// auth_service.dart
//
// Sign-in against the users table on the on-prem server (through the Flask
// API), with an offline fallback:
//
//   1. Online  : POST {server}/auth/login  -> { token, user:{...} }
//                The server checks the bcrypt hash in MySQL.
//                On success we cache a salted SHA-256 of the password locally.
//   2. Offline : if the server can't be reached, the password is checked
//                against that cached hash, so collectors can work in the field.
//
// A user must therefore sign in online once per device.
// In debug builds only, "demo" / "demo" signs in without a server so the UI
// can be tried before the API exists.
// ---------------------------------------------------------------------------
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../data/database.dart';
import 'services.dart';

/// The signed-in collector.
class AppUser {
  const AppUser({
    required this.username,
    required this.fullName,
    required this.role,
  });

  final String username;
  final String fullName;
  final String role;

  /// First name, for the "Hi George" greeting.
  String get firstName => fullName.trim().split(' ').first;

  Map<String, dynamic> toJson() =>
      {'username': username, 'full_name': fullName, 'role': role};

  factory AppUser.fromJson(Map<String, dynamic> j) => AppUser(
        username: j['username'] as String,
        fullName: (j['full_name'] ?? j['username']) as String,
        role: (j['role'] ?? 'Field officer') as String,
      );
}

class AuthService extends ChangeNotifier {
  AppUser? user;

  /// JWT from the server. Null for offline-only or demo sessions.
  String? token;

  bool get isSignedIn => user != null;

  // ------------------------------------------------------------ permissions
  // ONE place for the record rules, used by every screen and action:
  //   • everyone sees their own records by default ("Mine")
  //   • anyone may VIEW other collectors' records on this tablet ("All")
  //   • only the collector who saved a record, or an administrator, may
  //     edit or delete it

  /// Administrators (role comes from the Hub: "Administrator").
  bool get isAdmin {
    final r = (user?.role ?? '').trim().toLowerCase();
    return r == 'admin' || r == 'administrator';
  }

  /// True if the signed-in user saved this record.
  bool owns(SampleRecord r) => user != null && r.collectedBy == user!.username;

  /// True if the signed-in user may edit or delete this record.
  bool canModify(SampleRecord r) => isAdmin || owns(r);

  /// Re-opens the previous session when the app starts.
  Future<void> restore() async {
    final raw = await secureStorage.read(key: 'session');
    if (raw == null) return;
    final m = jsonDecode(raw) as Map<String, dynamic>;
    user = AppUser.fromJson(m['user'] as Map<String, dynamic>);
    token = m['token'] as String?;
  }

  /// Signs in. Returns `null` on success, or an error message to show.
  Future<String?> login(String username, String password) async {
    username = username.trim().toLowerCase();
    if (username.isEmpty || password.isEmpty) {
      return 'Enter your username and password';
    }

    // Debug-only demo account (stripped from release behaviour).
    if (kDebugMode && username == 'demo' && password == 'demo') {
      await _startSession(
        const AppUser(
            username: 'demo', fullName: 'Demo User', role: 'Field officer'),
        null,
      );
      return null;
    }

    final base = appSettings.serverUrl;

    // ---- 1. Try the server ------------------------------------------------
    if (base.isNotEmpty) {
      try {
        final res = await http
            .post(
              Uri.parse('$base/auth/login'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({'username': username, 'password': password}),
            )
            .timeout(const Duration(seconds: 10));

        if (res.statusCode == 200) {
          final m = jsonDecode(res.body) as Map<String, dynamic>;
          final u = AppUser.fromJson(m['user'] as Map<String, dynamic>);
          final t = m['token'] as String?;
          await _cacheForOffline(username, password, u, t);
          await _startSession(u, t);
          return null;
        }
        if (res.statusCode == 401 || res.statusCode == 403) {
          return 'Wrong username or password';
        }
        // Any other status: fall through and try the offline cache.
      } catch (_) {
        // No network / server down: fall through to offline sign-in.
      }
    }

    // ---- 2. Offline fallback -----------------------------------------------
    final cached = await secureStorage.read(key: 'cred_$username');
    if (cached == null) {
      return base.isEmpty
          ? 'Add the server address (gear icon) and sign in online once.'
          : "Can't reach the server. Sign in online once on this phone "
              'before working offline.';
    }
    final m = jsonDecode(cached) as Map<String, dynamic>;
    if (_hash(username, password, m['salt'] as String) != m['hash']) {
      return 'Wrong username or password';
    }
    await _startSession(
      AppUser.fromJson(m['user'] as Map<String, dynamic>),
      m['token'] as String?,
    );
    return null;
  }

  /// Ends the session. The offline credential cache is kept so the same
  /// collector can still sign in later without network.
  Future<void> logout() async {
    showAllRecords.value = false; // next user starts on "Mine"
    user = null;
    token = null;
    await secureStorage.delete(key: 'session');
    notifyListeners();
  }

  // ------------------------------------------------------------------ private

  Future<void> _startSession(AppUser u, String? t) async {
    showAllRecords.value = false; // always start on "Mine"
    user = u;
    token = t;
    await secureStorage.write(
      key: 'session',
      value: jsonEncode({'user': u.toJson(), 'token': t}),
    );
    notifyListeners();
  }

  Future<void> _cacheForOffline(
      String username, String password, AppUser u, String? t) async {
    final salt = base64Encode(
        List<int>.generate(16, (_) => Random.secure().nextInt(256)));
    await secureStorage.write(
      key: 'cred_$username',
      value: jsonEncode({
        'salt': salt,
        'hash': _hash(username, password, salt),
        'user': u.toJson(),
        'token': t,
      }),
    );
  }

  /// Salted SHA-256 used only as an on-device offline gate. The real password
  /// check (bcrypt) always happens on the server.
  String _hash(String username, String password, String salt) =>
      sha256.convert(utf8.encode('$salt:$username:$password')).toString();
}
