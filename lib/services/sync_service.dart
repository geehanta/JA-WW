// ---------------------------------------------------------------------------
// sync_service.dart
//
// Pushes saved records from the phone to the on-prem MySQL server through
// the Flask API. The phone keeps its copy; this is a backup/upload.
//
// When it runs
//   • "Save & sync now" on the review step (that one record)
//   • "Sync" buttons on Home and the Sync queue page (everything pending)
//   • Every 30 minutes while the app is open, if Auto-sync is on
//   • As soon as the phone comes back online, if Auto-sync is on
//
// Protocol (see the Flask API)
//   1. POST {server}/sync/push   { records:[...] }  -> { accepted:[ids] }
//      The server upserts by record id, so re-sending is always safe.
//   2. POST {server}/media/upload  (multipart) for each photo of an
//      accepted record.
//   3. Only when both succeed is the record marked "synced".
// ---------------------------------------------------------------------------
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../data/database.dart';
import '../forms/templates.dart';
import 'services.dart';

class _SyncError implements Exception {
  const _SyncError(this.message);
  final String message;
}

class SyncService extends ChangeNotifier {
  bool syncing = false;
  bool online = true;
  DateTime? lastSyncAt;
  String? lastError;

  Timer? _timer;
  StreamSubscription<List<ConnectivityResult>>? _connSub;

  /// Starts watching connectivity and the 30-minute auto-sync timer.
  void start() {
    Connectivity().checkConnectivity().then(_onConnectivity);
    _connSub = Connectivity().onConnectivityChanged.listen(_onConnectivity);
    _timer = Timer.periodic(const Duration(minutes: 30), (_) {
      if (appSettings.autoSync && online && auth.isSignedIn) syncNow();
    });
  }

  void _onConnectivity(List<ConnectivityResult> results) {
    final wasOnline = online;
    online = results.any((r) => r != ConnectivityResult.none);
    notifyListeners();
    // Network just came back: push anything waiting.
    if (!wasOnline && online && appSettings.autoSync && auth.isSignedIn) {
      syncNow();
    }
  }

  /// Sends pending/failed records. Pass [onlyIds] to sync specific records.
  /// Returns a short message suitable for a snackbar.
  Future<String> syncNow({List<String>? onlyIds}) async {
    if (syncing) return 'Sync already running';

    final base = appSettings.serverUrl;
    final token = auth.token;
    if (base.isEmpty) return _fail('Add the server address in Settings first');
    if (token == null) return _fail('Sign in while online to enable sync');

    syncing = true;
    lastError = null;
    notifyListeners();

    var sent = 0;
    var failed = 0;
    try {
      var queue = await appDb.recordsToSync();
      if (onlyIds != null) {
        queue = queue.where((r) => onlyIds.contains(r.id)).toList();
      }
      if (queue.isEmpty) return 'Nothing waiting to sync';

      // Work out which fields hold photos for each record's category.
      final photoKeys = <String, List<String>>{};
      for (final r in queue) {
        final cat = await appDb.categoryById(r.categoryId);
        photoKeys[r.id] = templateFor(cat?.template ?? 'basic').photoKeys;
      }

      // ---- 1. Push the data rows ------------------------------------------
      final res = await http
          .post(
            Uri.parse('$base/sync/push'),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'records': [for (final r in queue) _payload(r, photoKeys[r.id]!)],
            }),
          )
          .timeout(const Duration(seconds: 40));

      if (res.statusCode == 401) {
        throw const _SyncError('Session expired: sign out and sign in online');
      }
      if (res.statusCode != 200) {
        throw _SyncError('Server error (${res.statusCode})');
      }
      final accepted =
          ((jsonDecode(res.body) as Map<String, dynamic>)['accepted'] as List)
              .map((e) => e.toString())
              .toSet();

      // ---- 2. Upload photos, then mark synced --------------------------------
      for (final r in queue) {
        if (!accepted.contains(r.id)) {
          failed++;
          await appDb.markFailed(r.id, 'Rejected by server');
          continue;
        }
        try {
          await _uploadPhotos(base, token, r, photoKeys[r.id]!);
          await appDb.markSynced(r.id);
          sent++;
        } catch (_) {
          failed++;
          await appDb.markFailed(r.id, 'Photo upload failed');
        }
      }

      lastSyncAt = DateTime.now();
      return failed == 0
          ? 'Synced $sent record${sent == 1 ? '' : 's'}'
          : 'Synced $sent, $failed failed (will retry)';
    } on _SyncError catch (e) {
      lastError = e.message;
      return e.message;
    } catch (_) {
      lastError = 'Could not reach the server';
      return lastError!;
    } finally {
      syncing = false;
      notifyListeners();
    }
  }

  /// Quick reachability check used by the Settings page.
  Future<bool> testServer(String base) async {
    try {
      final res = await http
          .get(Uri.parse('${base.replaceAll(RegExp(r'/+$'), '')}/health'))
          .timeout(const Duration(seconds: 6));
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _connSub?.cancel();
    super.dispose();
  }

  // ------------------------------------------------------------------ private

  String _fail(String message) {
    lastError = message;
    notifyListeners();
    return message;
  }

  /// JSON sent for one record. Local photo paths are replaced with file
  /// names; the files themselves follow via /media/upload.
  Map<String, dynamic> _payload(SampleRecord r, List<String> photoKeys) {
    final data = jsonDecode(r.dataJson) as Map<String, dynamic>;
    for (final k in photoKeys) {
      final paths = (data[k] as List?)?.cast<String>() ?? const [];
      data[k] = paths.map((x) => p.basename(x)).toList();
    }
    return {
      'id': r.id,
      'category_id': r.categoryId,
      'title': r.title,
      'completion': r.completion,
      'latitude': r.latitude,
      'longitude': r.longitude,
      'collected_by': r.collectedBy,
      'created_at': r.createdAt.toUtc().toIso8601String(),
      'updated_at': r.updatedAt.toUtc().toIso8601String(),
      'data': data,
    };
  }

  Future<void> _uploadPhotos(
      String base, String token, SampleRecord r, List<String> photoKeys) async {
    final data = jsonDecode(r.dataJson) as Map<String, dynamic>;
    for (final key in photoKeys) {
      for (final path in (data[key] as List?)?.cast<String>() ?? const []) {
        if (!File(path).existsSync()) continue; // already cleaned up
        final req = http.MultipartRequest('POST', Uri.parse('$base/media/upload'))
          ..headers['Authorization'] = 'Bearer $token'
          ..fields['record_id'] = r.id
          ..fields['field_key'] = key
          ..files.add(await http.MultipartFile.fromPath('file', path));
        final res = await req.send().timeout(const Duration(seconds: 60));
        if (res.statusCode != 200) throw Exception('upload ${res.statusCode}');
      }
    }
  }
}
