// ---------------------------------------------------------------------------
// home_page.dart
//
// Dashboard: greeting, counts (drafts / to sync / synced), a sync banner,
// sampling categories (+ add) and the most recent records.
// ---------------------------------------------------------------------------
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../services/services.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/layout.dart';
import 'records_page.dart';

class HomePage extends StatelessWidget {
  const HomePage({
    super.key,
    required this.onOpenCategory,
    required this.onAddCategory,
    required this.onOpenSyncQueue,
  });

  final ValueChanged<SamplingCategory> onOpenCategory;
  final VoidCallback onAddCategory;
  final VoidCallback onOpenSyncQueue;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    // Rebuild when the "My records / All on this tablet" switch changes.
    return ValueListenableBuilder<bool>(
      valueListenable: showAllRecords,
      builder: (context, showAll, _) => StreamBuilder<List<SampleRecord>>(
      stream: appDb.watchRecords(),
      builder: (context, recSnap) {
        final all = recSnap.data ?? const <SampleRecord>[];
        // Counts and lists follow the switch ("My records" by default)…
        final me = auth.user?.username;
        final records =
            showAll ? all : all.where((r) => r.collectedBy == me).toList();
        int count(bool Function(SampleRecord) test) => records.where(test).length;
        final drafts = count((r) => r.status == RecordStatus.draft);
        final toSync = count((r) => RecordStatus.toSync.contains(r.status));
        final synced = count((r) => r.status == RecordStatus.synced);
        // …but syncing sends every waiting record on the tablet, so the
        // sync banner always counts all of them.
        final tabletWaiting =
            all.where((r) => RecordStatus.toSync.contains(r.status)).length;

        return ListView(
          padding: pagePadding(context),
          children: [
            Text(fmtDay(DateTime.now()),
                style: TextStyle(fontSize: 13, color: c.muted)),
            const SizedBox(height: 2),
            Text('Hi ${auth.user?.firstName ?? ''} 👋',
                style: TextStyle(
                    fontSize: 23,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -.4,
                    color: c.text)),
            const SizedBox(height: 14),
            const ScopeToggle(),
            const SizedBox(height: 10),
            Row(children: [
              KpiTile(value: '$drafts', label: 'Drafts'),
              const SizedBox(width: 8),
              KpiTile(
                  value: '$toSync',
                  label: 'To sync',
                  color: toSync > 0 ? AppColors.amber : null),
              const SizedBox(width: 8),
              KpiTile(value: '$synced', label: 'Synced'),
            ]),
            const SizedBox(height: 10),
            _SyncBanner(waiting: tabletWaiting, onOpenQueue: onOpenSyncQueue),

            // ---- Categories
            const SectionLabel('Sampling categories'),
            StreamBuilder<List<SamplingCategory>>(
              stream: appDb.watchCategories(),
              builder: (context, catSnap) {
                final cats = catSnap.data ?? const <SamplingCategory>[];
                return Column(children: [
                  for (final cat in cats)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: SurfaceCard(
                        padding: const EdgeInsets.all(14),
                        onTap: () => onOpenCategory(cat),
                        child: Row(children: [
                          IconBadge(categoryIcon(cat.iconKey)),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(cat.name,
                                      style: TextStyle(
                                          fontWeight: FontWeight.w600,
                                          fontSize: 14.5,
                                          color: c.text)),
                                  const SizedBox(height: 2),
                                  Text(
                                      '${records.where((r) => r.categoryId == cat.id).length} records',
                                      style: TextStyle(
                                          fontSize: 12, color: c.muted)),
                                ]),
                          ),
                          Icon(Icons.chevron_right_rounded, color: c.muted),
                        ]),
                      ),
                    ),
                  SurfaceCard(
                    dashed: true,
                    padding: const EdgeInsets.all(14),
                    onTap: onAddCategory,
                    child: Row(children: [
                      const IconBadge(Icons.add_rounded, accent: false),
                      const SizedBox(width: 12),
                      Text('Add a category',
                          style: TextStyle(
                              fontWeight: FontWeight.w600, color: c.muted)),
                    ]),
                  ),
                ]);
              },
            ),

            // ---- Recent
            if (records.isNotEmpty) ...[
              const SectionLabel('Recent'),
              for (final r in records.take(5))
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: RecordTile(record: r),
                ),
            ],
          ],
        );
      },
      ),
    );
  }
}

/// Accent banner: "5 records waiting · Last synced 2 h ago   [Sync now]".
class _SyncBanner extends StatelessWidget {
  const _SyncBanner({required this.waiting, required this.onOpenQueue});
  final int waiting;
  final VoidCallback onOpenQueue;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return ListenableBuilder(
      listenable: syncService,
      builder: (context, _) {
        final s = syncService;
        final subtitle = s.syncing
            ? 'Syncing…'
            : '${s.online ? 'Online' : 'Offline'} · last sync ${fmtAgo(s.lastSyncAt)}';
        return SurfaceCard(
          color: c.accentSoft,
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
          onTap: onOpenQueue,
          child: Row(children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                  color: c.surface, borderRadius: BorderRadius.circular(12)),
              child: Icon(
                  s.online ? Icons.cloud_upload_outlined : Icons.cloud_off_outlined,
                  color: c.accent,
                  size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(
                    waiting == 0
                        ? 'All records backed up'
                        : '$waiting record${waiting == 1 ? '' : 's'} waiting',
                    style: TextStyle(
                        fontWeight: FontWeight.w600, fontSize: 14, color: c.text)),
                Text(subtitle, style: TextStyle(fontSize: 12, color: c.muted)),
              ]),
            ),
            if (waiting > 0)
              FilledButton(
                onPressed: s.syncing
                    ? null
                    : () async {
                        final msg = await syncService.syncNow();
                        if (context.mounted) toast(context, msg);
                      },
                style: FilledButton.styleFrom(
                  backgroundColor: c.accent,
                  foregroundColor: c.onAccent,
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  minimumSize: const Size(0, 36),
                ),
                child: Text(s.syncing ? 'Syncing' : 'Sync now'),
              ),
          ]),
        );
      },
    );
  }
}
