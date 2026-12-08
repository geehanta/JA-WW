// ---------------------------------------------------------------------------
// settings_page.dart
//
// Server address (with a connection test), theme, auto-sync, account.
// ---------------------------------------------------------------------------
import 'package:material_ui/material_ui.dart';

import '../services/services.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/layout.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return ListenableBuilder(
      listenable: appSettings,
      builder: (context, _) => ListView(
        padding: pagePadding(context, bottom: 32),
        children: [
          const SectionLabel('Sync server'),
          SurfaceCard(
            onTap: () => showServerDialog(context),
            child: Row(children: [
              const IconBadge(Icons.dns_outlined),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Server address',
                          style: TextStyle(
                              fontWeight: FontWeight.w600, color: c.text)),
                      Text(
                          appSettings.serverUrl.isEmpty
                              ? 'Not set'
                              : appSettings.serverUrl,
                          style: TextStyle(fontSize: 12.5, color: c.muted)),
                    ]),
              ),
              Icon(Icons.chevron_right_rounded, color: c.muted),
            ]),
          ),
          const SizedBox(height: 10),
          SurfaceCard(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(children: [
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Auto-sync',
                          style: TextStyle(
                              fontWeight: FontWeight.w600, color: c.text)),
                      Text('Every 30 min and when the network returns',
                          style: TextStyle(fontSize: 12.5, color: c.muted)),
                    ]),
              ),
              Switch(
                value: appSettings.autoSync,
                onChanged: (v) => appSettings.update(autoSync: v),
              ),
            ]),
          ),
          const SectionLabel('Appearance'),
          _ThemePicker(
            value: appSettings.themeMode,
            onChanged: (m) => appSettings.update(themeMode: m),
          ),
          const SectionLabel('Account'),
          SurfaceCard(
            child: Row(children: [
              const IconBadge(Icons.person_outline_rounded, accent: false),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(auth.user?.fullName ?? '',
                          style: TextStyle(
                              fontWeight: FontWeight.w600, color: c.text)),
                      Text('${auth.user?.username} · ${auth.user?.role}',
                          style: TextStyle(fontSize: 12.5, color: c.muted)),
                    ]),
              ),
              TextButton(
                onPressed: () => confirmLogout(context),
                child: const Text('Sign out',
                    style: TextStyle(color: AppColors.red)),
              ),
            ]),
          ),
          const SizedBox(height: 24),
          Text('JA-WW Field Collect · v1.0.0',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: c.muted)),
        ],
      ),
    );
  }
}

/// System / Light / Dark segmented picker.
class _ThemePicker extends StatelessWidget {
  const _ThemePicker({required this.value, required this.onChanged});
  final ThemeMode value;
  final ValueChanged<ThemeMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    const items = [
      (ThemeMode.system, 'System', Icons.brightness_auto_outlined),
      (ThemeMode.light, 'Light', Icons.light_mode_outlined),
      (ThemeMode.dark, 'Dark', Icons.dark_mode_outlined),
    ];
    return Container(
      padding: const EdgeInsets.all(3),
      decoration:
          BoxDecoration(color: c.chip, borderRadius: BorderRadius.circular(14)),
      child: Row(children: [
        for (final (mode, label, icon) in items)
          Expanded(
            child: GestureDetector(
              onTap: () => onChanged(mode),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 11),
                decoration: BoxDecoration(
                  color: value == mode ? c.surface : Colors.transparent,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Icon(icon, size: 18, color: value == mode ? c.accent : c.muted),
                  const SizedBox(width: 6),
                  Text(label,
                      style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                          color: value == mode ? c.text : c.muted)),
                ]),
              ),
            ),
          ),
      ]),
    );
  }
}

/// Asks before signing out (unsynced records stay on the phone).
Future<void> confirmLogout(BuildContext context) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Sign out?'),
      content: const Text(
          'Records saved on this phone are kept and will sync after the next '
          'sign-in.'),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel')),
        FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Sign out')),
      ],
    ),
  );
  if (ok == true) await auth.logout();
}

/// Dialog to set and test the sync server address.
Future<void> showServerDialog(BuildContext context) =>
    showDialog<void>(context: context, builder: (_) => const _ServerDialog());

class _ServerDialog extends StatefulWidget {
  const _ServerDialog();

  @override
  State<_ServerDialog> createState() => _ServerDialogState();
}

class _ServerDialogState extends State<_ServerDialog> {
  late final _ctrl = TextEditingController(text: appSettings.serverUrl);
  bool _testing = false;
  String? _result;

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _result = null;
    });
    final ok = await syncService.testServer(_ctrl.text.trim());
    if (mounted) {
      setState(() {
        _testing = false;
        _result = ok ? '✓ Server reachable' : '✗ Could not reach /health';
      });
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return AlertDialog(
      title: const Text('Sync server'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(
          controller: _ctrl,
          keyboardType: TextInputType.url,
          autocorrect: false,
          decoration: appInputDecoration(context,
              label: 'Server address', hint: 'http://192.168.1.20:5000'),
        ),
        const SizedBox(height: 10),
        Row(children: [
          TextButton.icon(
            onPressed: _testing ? null : _test,
            icon: _testing
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.network_check_rounded, size: 18),
            label: const Text('Test connection'),
          ),
          const SizedBox(width: 6),
          if (_result != null)
            Expanded(
              child: Text(_result!,
                  style: TextStyle(
                      fontSize: 12.5,
                      color: _result!.startsWith('✓')
                          ? AppColors.green
                          : AppColors.red)),
            ),
        ]),
        Text('Ask IT for the address of the JA-WW sync API on the lab network.',
            style: TextStyle(fontSize: 12, color: c.muted)),
      ]),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
        FilledButton(
          onPressed: () async {
            await appSettings.update(serverUrl: _ctrl.text);
            if (context.mounted) Navigator.pop(context);
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}
