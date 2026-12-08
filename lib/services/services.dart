// ---------------------------------------------------------------------------
// services.dart
//
// A tiny service locator: app-wide singletons created once at start-up in
// `initServices()` and then used directly from any widget, e.g.
//   appDb.watchRecords()   auth.user   syncService.syncNow()
//
// Widgets rebuild when a service changes by wrapping themselves in a
// `ListenableBuilder(listenable: auth, ...)` (services extend ChangeNotifier).
// ---------------------------------------------------------------------------
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import 'auth_service.dart';
import 'sync_service.dart';

/// Encrypted key-value store (Android Keystore backed). Used for settings,
/// the session token and the cached offline-login hash.
const secureStorage = FlutterSecureStorage();

late final AppDatabase appDb;
late final SettingsStore appSettings;
late final AuthService auth;
late final SyncService syncService;

/// Record list scope: false = "Mine" (default), true = "All on this tablet".
/// Reset to "Mine" at every sign-in / sign-out.
final showAllRecords = ValueNotifier<bool>(false);

/// Username to filter lists by, or null when showing everyone's records.
String? get recordScopeUser => showAllRecords.value ? null : auth.user?.username;

/// Thrown when someone tries to change a record they don't own.
class PermissionDenied implements Exception {
  const PermissionDenied(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The ONLY way the UI deletes a record: checks ownership first, so a
/// collector can never delete someone else's data, whatever screen they use.
Future<void> deleteRecordChecked(SampleRecord r) async {
  if (!auth.canModify(r)) {
    throw const PermissionDenied(
        'Only the collector who saved this record, or an administrator, '
        'can delete it.');
  }
  await appDb.deleteRecord(r.id);
}

/// Creates every service. Called once from main() before runApp().
Future<void> initServices() async {
  appDb = AppDatabase();
  appSettings = SettingsStore();
  await appSettings.load();
  auth = AuthService();
  await auth.restore();
  syncService = SyncService()..start();
}

/// User-adjustable settings, persisted in secure storage.
class SettingsStore extends ChangeNotifier {
  /// Base URL of the Flask sync API, e.g. http://10.0.0.5:5000
  String serverUrl = '';

  /// Light / dark / follow the phone.
  ThemeMode themeMode = ThemeMode.system;

  /// Push pending records every 30 min and whenever the network returns.
  bool autoSync = true;

  /// Remembered so the next form starts pre-filled.
  String lastProjectId = '';
  String lastProjectCode = '';

  Future<void> load() async {
    final all = await secureStorage.readAll();
    serverUrl = all['serverUrl'] ?? '';
    themeMode = ThemeMode.values.firstWhere(
      (m) => m.name == all['themeMode'],
      orElse: () => ThemeMode.system,
    );
    autoSync = (all['autoSync'] ?? 'true') == 'true';
    lastProjectId = all['lastProjectId'] ?? '';
    lastProjectCode = all['lastProjectCode'] ?? '';
  }

  /// Changes one or more settings, saves them and notifies listeners.
  Future<void> update({
    String? serverUrl,
    ThemeMode? themeMode,
    bool? autoSync,
    String? lastProjectId,
    String? lastProjectCode,
  }) async {
    if (serverUrl != null) {
      // Store without a trailing slash so we can append "/sync/push" etc.
      this.serverUrl = serverUrl.trim().replaceAll(RegExp(r'/+$'), '');
      await secureStorage.write(key: 'serverUrl', value: this.serverUrl);
    }
    if (themeMode != null) {
      this.themeMode = themeMode;
      await secureStorage.write(key: 'themeMode', value: themeMode.name);
    }
    if (autoSync != null) {
      this.autoSync = autoSync;
      await secureStorage.write(key: 'autoSync', value: '$autoSync');
    }
    if (lastProjectId != null) {
      this.lastProjectId = lastProjectId;
      await secureStorage.write(key: 'lastProjectId', value: lastProjectId);
    }
    if (lastProjectCode != null) {
      this.lastProjectCode = lastProjectCode;
      await secureStorage.write(key: 'lastProjectCode', value: lastProjectCode);
    }
    notifyListeners();
  }
}
