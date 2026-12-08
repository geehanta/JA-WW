// ---------------------------------------------------------------------------
// sync_page.dart
//
// Sync queue: connection status, "Sync N records", auto-sync switch,
// then the Failed and Waiting lists. Failed rows have a Retry button.
// ---------------------------------------------------------------------------
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../services/services.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/layout.dart';
import 'records_page.dart';

class SyncPage extends StatelessWidget {
  const SyncPage({super.key});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return StreamBuilder<List<SampleRecord>>(
      stream: appDb.watchRecords(statuses: RecordStatus.toSync),
      builder: (context, snap) {
        final queue = snap.data ?? const <SampleRecord>[];
        final failed =
            queue.where((r) => r.status == RecordStatus.failed).toList();
        final waiting =
            queue.where((r) => r.status == RecordStatus.pending).toList();

        return ListenableBuilder(
          listenable: Listenable.merge([syncService, appSettings]),
          builder: (context, _) {
            final s = syncService;
            return ListView(
              padding: pagePadding(context, bottom: 40),
              children: [
                // ---- Status card (black block, like the inspiration)
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                      color: c.inverse,
                      borderRadius: BorderRadius.circular(18)),
                  child: Column(children: [
                    Row(children: [
                      Icon(s.online ? Icons.wifi_rounded : Icons.wifi_off_rounded,
                          color: s.online ? c.accent : AppColors.red),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(s.online ? 'Online' : 'Offline',
                                  style: TextStyle(
                                      color: c.onInverse,
                                      fontWeight: FontWeight.w600)),
                              Text(
                                  '${appSettings.serverUrl.isEmpty ? 'No server set' : appSettings.serverUrl} · last sync ${fmtAgo(s.lastSyncAt)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 12,
                                      color: c.onInverse.withValues(alpha: .6))),
                            ]),
                      ),
                    ]),
                    if (s.lastError != null) ...[
                      const SizedBox(height: 10),
                      Text(s.lastError!,
                          style: const TextStyle(
                              color: Color(0xFFFCA5A5), fontSize: 12.5)),
                    ],
                    const SizedBox(height: 14),
                    PrimaryButton(
                      label: queue.isEmpty
                          ? 'Everything is synced'
                          : 'Sync ${queue.length} record${queue.length == 1 ? '' : 's'}',
                      icon: Icons.sync_rounded,
                      busy: s.syncing,
                      onPressed: queue.isEmpty
                          ? null
                          : () async {
                              final msg = await syncService.syncNow();
                              if (context.mounted) toast(context, msg);
                            },
                    ),
                  ]),
                ),
                const SizedBox(height: 10),
                SurfaceCard(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Row(children: [
                    Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Auto-sync',
                                style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    color: c.text)),
                            Text('Every 30 min when online',
                                style:
                                    TextStyle(fontSize: 12, color: c.muted)),
                          ]),
                    ),
                    Switch(
                      value: appSettings.autoSync,
                      onChanged: (v) => appSettings.update(autoSync: v),
                    ),
                  ]),
                ),

                if (failed.isNotEmpty) ...[
                  SectionLabel('Failed · ${failed.length}'),
                  for (final r in failed)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: RecordTile(
                        record: r,
                        trailing: TextButton(
                          onPressed: s.syncing
                              ? null
                              : () async {
                                  final msg =
                                      await syncService.syncNow(onlyIds: [r.id]);
                                  if (context.mounted) toast(context, msg);
                                },
                          child: Text('Retry',
                              style: TextStyle(color: c.accent)),
                        ),
                      ),
                    ),
                ],

                SectionLabel('Waiting · ${waiting.length}'),
                if (waiting.isEmpty)
                  Text('Nothing waiting. New saves will appear here.',
                      style: TextStyle(color: c.muted, fontSize: 13))
                else
                  for (final r in waiting)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: RecordTile(record: r),
                    ),
              ],
            );
          },
        );
      },
    );
  }
}
