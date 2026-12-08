// ---------------------------------------------------------------------------
// records_page.dart
//
// A filtered list of saved records. Used for:
//   • Drafts             (status = draft)
//   • Synced archive     (status = synced)
//   • A single category  (all statuses for that category)
//
// Ownership rules (see AuthService.canModify):
//   • Lists show "Mine" by default; the toggle switches to "All on this
//     tablet" to see other collectors' records.
//   • Other collectors' records open VIEW-ONLY and cannot be deleted,
//     unless the signed-in user is an administrator.
// ---------------------------------------------------------------------------
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../forms/collection_sheet.dart';
import '../services/services.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/layout.dart';

class RecordsPage extends StatelessWidget {
  const RecordsPage({
    super.key,
    this.statuses,
    this.category,
    required this.emptyText,
  });

  final List<String>? statuses;
  final SamplingCategory? category;
  final String emptyText;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    // Rebuild when the Mine / All toggle changes.
    return ValueListenableBuilder<bool>(
      valueListenable: showAllRecords,
      builder: (context, showAll, _) => StreamBuilder<List<SampleRecord>>(
        stream: appDb.watchRecords(
          statuses: statuses,
          categoryId: category?.id,
          collectedBy: recordScopeUser,
        ),
        builder: (context, snap) {
          final list = snap.data ?? const <SampleRecord>[];
          final pad = pagePadding(context, top: 4);
          return ListView(
            padding: pad,
            children: [
              const ScopeToggle(),
              const SizedBox(height: 12),
              if (snap.connectionState == ConnectionState.waiting && !snap.hasData)
                const Padding(
                  padding: EdgeInsets.all(40),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (list.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 56),
                  child: Column(children: [
                    Icon(Icons.inbox_outlined, size: 48, color: c.muted),
                    const SizedBox(height: 12),
                    Text(
                      showAll ? emptyText : '$emptyText\n(Showing only your records.)',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: c.muted),
                    ),
                  ]),
                )
              else
                for (final r in list)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: RecordTile(record: r),
                  ),
            ],
          );
        },
      ),
    );
  }
}

/// "Mine | All on this tablet" switch shown above record lists.
class ScopeToggle extends StatelessWidget {
  const ScopeToggle({super.key});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return ValueListenableBuilder<bool>(
      valueListenable: showAllRecords,
      builder: (context, showAll, _) {
        Widget seg(String label, IconData icon, bool value) => Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => showAllRecords.value = value,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(
                    color: showAll == value ? c.surface : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                    boxShadow: showAll == value
                        ? const [
                            BoxShadow(
                                color: Color(0x14000000),
                                blurRadius: 3,
                                offset: Offset(0, 1))
                          ]
                        : null,
                  ),
                  child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(icon,
                            size: 17,
                            color: showAll == value ? c.accent : c.muted),
                        const SizedBox(width: 6),
                        Text(label,
                            style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: showAll == value
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                color: showAll == value ? c.text : c.muted)),
                      ]),
                ),
              ),
            );
        return Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
              color: c.chip, borderRadius: BorderRadius.circular(12)),
          child: Row(children: [
            seg('My records', Icons.person_outline_rounded, false),
            seg('All on this tablet', Icons.groups_outlined, true),
          ]),
        );
      },
    );
  }
}

/// One record row: icon, title, time · completion (or owner), status pill,
/// and a menu whose actions depend on whether the user may change it.
class RecordTile extends StatelessWidget {
  const RecordTile({super.key, required this.record, this.trailing});
  final SampleRecord record;

  /// Optional widget replacing the status pill (e.g. a Retry button).
  final Widget? trailing;

  Future<void> _open(BuildContext context) async {
    final cat = await appDb.categoryById(record.categoryId);
    if (cat == null || !context.mounted) return;
    // openCollectionSheet decides edit vs view-only from the same rules.
    await openCollectionSheet(context, category: cat, existing: record);
  }

  Future<void> _delete(BuildContext context) async {
    if (!auth.canModify(record)) {
      toast(context, 'You can only delete records you collected.');
      return;
    }
    final synced = record.status == RecordStatus.synced;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete record?'),
        content: Text(synced
            ? 'This removes it from this tablet only. The server copy is kept.'
            : 'This record has NOT been synced. It will be lost permanently.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.red),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await deleteRecordChecked(record); // re-checks ownership
    } on PermissionDenied catch (e) {
      if (context.mounted) toast(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final mine = auth.owns(record);
    final canModify = auth.canModify(record);
    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
      onTap: () => _open(context),
      child: Row(children: [
        FutureBuilder<SamplingCategory?>(
          future: appDb.categoryById(record.categoryId),
          builder: (_, s) =>
              IconBadge(categoryIcon(s.data?.iconKey ?? 'science')),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(record.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontWeight: FontWeight.w600, fontSize: 14, color: c.text)),
            const SizedBox(height: 2),
            Text(
              record.syncError != null && record.status == RecordStatus.failed
                  ? record.syncError!
                  : [
                      fmtWhen(record.updatedAt),
                      if (!mine) 'by ${record.collectedBy}',
                      '${record.completion}%',
                    ].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: c.muted),
            ),
          ]),
        ),
        const SizedBox(width: 8),
        if (!canModify) ...[
          Tooltip(
            message: 'View only',
            child: Icon(Icons.lock_outline_rounded, size: 16, color: c.muted),
          ),
          const SizedBox(width: 6),
        ],
        trailing ?? StatusPill(record.status),
        PopupMenuButton<String>(
          icon: Icon(Icons.more_vert_rounded, color: c.muted, size: 20),
          onSelected: (v) {
            if (v == 'open') _open(context);
            if (v == 'delete') _delete(context);
          },
          itemBuilder: (_) => [
            PopupMenuItem(
                value: 'open', child: Text(canModify ? 'Open' : 'View')),
            // Delete is only offered when allowed (and re-checked on tap).
            if (canModify)
              const PopupMenuItem(value: 'delete', child: Text('Delete')),
          ],
        ),
      ]),
    );
  }
}
