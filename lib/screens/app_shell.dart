// ---------------------------------------------------------------------------
// app_shell.dart
//
// The signed-in frame: top bar + slide-out sidebar (like the inspiration
// design) + the selected page + "New collection" button.
//
// Sidebar:
//   MAIN        Home · Drafts (n) · Sync queue (n) · Synced archive
//   CATEGORIES  Wastewater (n) · Feces field (n) · + Add category
//   PROFILE     Settings · Sign out
// ---------------------------------------------------------------------------
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';
import 'package:drift/drift.dart' show Value;

import '../data/database.dart';
import '../forms/collection_sheet.dart';
import '../forms/templates.dart';
import '../services/services.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/layout.dart';
import 'home_page.dart';
import 'records_page.dart';
import 'settings_page.dart';
import 'sync_page.dart';

/// First letter of a name for the avatar ("?" if unknown).
String _initial(String? name) =>
    (name == null || name.trim().isEmpty) ? '?' : name.trim()[0].toUpperCase();

/// Which page the shell is showing.
enum _Page { home, drafts, queue, archive, category, settings }

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  _Page _page = _Page.home;
  SamplingCategory? _category; // set when _page == category

  void _go(_Page page, [SamplingCategory? cat]) {
    setState(() {
      _page = page;
      _category = cat;
    });
    if (_scaffoldKey.currentState?.isDrawerOpen ?? false) {
      Navigator.pop(context); // close the drawer
    }
  }

  String get _title => switch (_page) {
        _Page.home => 'Home',
        _Page.drafts => 'Drafts',
        _Page.queue => 'Sync queue',
        _Page.archive => 'Synced archive',
        _Page.category => _category?.name ?? '',
        _Page.settings => 'Settings',
      };

  /// "New collection": straight into the form when a category page is open,
  /// otherwise ask which category first.
  Future<void> _newCollection() async {
    var cat = _page == _Page.category ? _category : null;
    cat ??= await _pickCategory();
    if (cat != null && mounted) {
      await openCollectionSheet(context, category: cat);
    }
  }

  Future<SamplingCategory?> _pickCategory() async {
    final cats = await appDb.watchCategories().first;
    if (!mounted) return null;
    return showModalBottomSheet<SamplingCategory>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final c = AppColors.of(ctx);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('What are you sampling?',
                      style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: c.text)),
                  const SizedBox(height: 14),
                  for (final cat in cats)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: SurfaceCard(
                        padding: const EdgeInsets.all(14),
                        onTap: () => Navigator.pop(ctx, cat),
                        child: Row(children: [
                          IconBadge(categoryIcon(cat.iconKey)),
                          const SizedBox(width: 12),
                          Expanded(
                              child: Text(cat.name,
                                  style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                      color: c.text))),
                          Icon(Icons.chevron_right_rounded, color: c.muted),
                        ]),
                      ),
                    ),
                ]),
          ),
        );
      },
    );
  }

  /// Dialog: name, icon and base template for a new category.
  Future<void> _addCategory() async {
    if (_scaffoldKey.currentState?.isDrawerOpen ?? false) {
      Navigator.pop(context);
    }
    final added = await showDialog<CategoriesCompanion>(
      context: context,
      builder: (_) => const _AddCategoryDialog(),
    );
    if (added != null) {
      await appDb.addCategory(added);
      if (mounted) toast(context, 'Category added');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final showFab = _page == _Page.home ||
        _page == _Page.category ||
        _page == _Page.drafts;

    return Scaffold(
      key: _scaffoldKey,
      drawer: _Sidebar(
        page: _page,
        category: _category,
        onSelect: _go,
        onAddCategory: _addCategory,
      ),
      appBar: AppBar(
        backgroundColor: c.background,
        surfaceTintColor: Colors.transparent,
        titleSpacing: 0,
        leadingWidth: 64,
        leading: Padding(
          padding: const EdgeInsets.only(left: 12),
          child: IconButton.outlined(
            onPressed: () => _scaffoldKey.currentState?.openDrawer(),
            icon: const Icon(Icons.menu_rounded),
            style: IconButton.styleFrom(
              backgroundColor: c.surface,
              side: BorderSide(color: c.line),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
            ),
          ),
        ),
        title: Padding(
          padding: const EdgeInsets.only(left: 12),
          child: Text(_title,
              style: TextStyle(
                  fontSize: 19, fontWeight: FontWeight.w600, color: c.text)),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 14),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => _go(_Page.settings),
              child: CircleAvatar(
                radius: 19,
                backgroundColor: c.surface,
                child: Text(
                  _initial(auth.user?.fullName),
                  style:
                      TextStyle(fontWeight: FontWeight.w700, color: c.text),
                ),
              ),
            ),
          ),
        ],
      ),
      // Topographic pattern behind every page of the shell.
      body: TopoBackground(child: switch (_page) {
        _Page.home => HomePage(
            onOpenCategory: (cat) => _go(_Page.category, cat),
            onAddCategory: _addCategory,
            onOpenSyncQueue: () => _go(_Page.queue),
          ),
        _Page.drafts => const RecordsPage(
            statuses: [RecordStatus.draft],
            emptyText: 'No drafts. Forms you leave part-way appear here.'),
        _Page.queue => const SyncPage(),
        _Page.archive => const RecordsPage(
            statuses: [RecordStatus.synced],
            emptyText: 'Nothing synced yet.'),
        _Page.category => RecordsPage(
            key: ValueKey(_category?.id),
            category: _category,
            emptyText: 'No records yet.\nTap "New collection" to start.'),
        _Page.settings => const SettingsPage(),
      }),
      floatingActionButton: showFab
          ? FloatingActionButton.extended(
              onPressed: _newCollection,
              backgroundColor: c.inverse,
              foregroundColor: c.onInverse,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18)),
              icon: const Icon(Icons.add_rounded),
              label: const Text('New collection',
                  style: TextStyle(fontWeight: FontWeight.w600)),
            )
          : null,
    );
  }
}

// ======================================================================= sidebar

class _Sidebar extends StatelessWidget {
  const _Sidebar({
    required this.page,
    required this.category,
    required this.onSelect,
    required this.onAddCategory,
  });

  final _Page page;
  final SamplingCategory? category;
  final void Function(_Page, [SamplingCategory?]) onSelect;
  final VoidCallback onAddCategory;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Drawer(
      width: 290,
      backgroundColor: c.surface,
      shape: const RoundedRectangleBorder(),
      child: StreamBuilder<List<SampleRecord>>(
        stream: appDb.watchRecords(),
        builder: (context, recSnap) {
          final recs = recSnap.data ?? const <SampleRecord>[];
          // Badges count the signed-in user's own records, except the sync
          // queue, which syncs every waiting record on the tablet.
          final mine = recs.where((r) => r.collectedBy == auth.user?.username);
          final drafts =
              mine.where((r) => r.status == RecordStatus.draft).length;
          final queue =
              recs.where((r) => RecordStatus.toSync.contains(r.status)).length;

          return Column(children: [
            // Black brand header
            Container(
              width: double.infinity,
              color: c.inverse,
              padding: EdgeInsets.fromLTRB(
                  20, MediaQuery.of(context).padding.top + 20, 20, 18),
              child: Row(children: [
                const AppLogo(size: 44),
                const SizedBox(width: 12),
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('JA-WW',
                      style: TextStyle(
                          color: c.onInverse,
                          fontWeight: FontWeight.w700,
                          fontSize: 16)),
                  Text('Field Collect',
                      style: TextStyle(
                          color: c.onInverse.withValues(alpha: .6),
                          fontSize: 12)),
                ]),
              ]),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                children: [
                  const _NavLabel('Main'),
                  _NavItem(
                      icon: Icons.home_outlined,
                      label: 'Home',
                      selected: page == _Page.home,
                      onTap: () => onSelect(_Page.home)),
                  _NavItem(
                      icon: Icons.edit_note_rounded,
                      label: 'Drafts',
                      badge: drafts,
                      selected: page == _Page.drafts,
                      onTap: () => onSelect(_Page.drafts)),
                  _NavItem(
                      icon: Icons.cloud_upload_outlined,
                      label: 'Sync queue',
                      badge: queue,
                      badgeColor: AppColors.red,
                      selected: page == _Page.queue,
                      onTap: () => onSelect(_Page.queue)),
                  _NavItem(
                      icon: Icons.inventory_2_outlined,
                      label: 'Synced archive',
                      selected: page == _Page.archive,
                      onTap: () => onSelect(_Page.archive)),
                  const _NavLabel('Categories'),
                  // Indented group with a guide line, like the inspiration.
                  Container(
                    margin: const EdgeInsets.only(left: 21),
                    padding: const EdgeInsets.only(left: 8),
                    decoration: BoxDecoration(
                        border:
                            Border(left: BorderSide(color: c.line, width: 1.5))),
                    child: StreamBuilder<List<SamplingCategory>>(
                      stream: appDb.watchCategories(),
                      builder: (context, catSnap) => Column(children: [
                        for (final cat in catSnap.data ?? const <SamplingCategory>[])
                          _NavItem(
                            icon: categoryIcon(cat.iconKey),
                            label: cat.name,
                            badge: mine
                                .where((r) => r.categoryId == cat.id)
                                .length,
                            badgeColor: c.accent,
                            selected: page == _Page.category &&
                                category?.id == cat.id,
                            onTap: () => onSelect(_Page.category, cat),
                          ),
                        _NavItem(
                            icon: Icons.add_rounded,
                            label: 'Add category',
                            muted: true,
                            onTap: onAddCategory),
                      ]),
                    ),
                  ),
                  const _NavLabel('Profile'),
                  _NavItem(
                      icon: Icons.settings_outlined,
                      label: 'Settings',
                      selected: page == _Page.settings,
                      onTap: () => onSelect(_Page.settings)),
                ],
              ),
            ),
            // User footer with sign-out
            Container(
              padding: EdgeInsets.fromLTRB(
                  20, 12, 8, 12 + MediaQuery.of(context).padding.bottom),
              decoration:
                  BoxDecoration(border: Border(top: BorderSide(color: c.line))),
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
                        Text(auth.user?.role ?? '',
                            style: TextStyle(fontSize: 12, color: c.muted)),
                      ]),
                ),
                IconButton(
                  tooltip: 'Sign out',
                  icon: Icon(Icons.logout_rounded, color: c.muted),
                  onPressed: () => confirmLogout(context),
                ),
              ]),
            ),
          ]);
        },
      ),
    );
  }
}

class _NavLabel extends StatelessWidget {
  const _NavLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(10, 16, 10, 6),
        child: Text(text.toUpperCase(),
            style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                letterSpacing: .6,
                color: AppColors.of(context).muted)),
      );
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.icon,
    required this.label,
    required this.onTap,
    this.selected = false,
    this.badge = 0,
    this.badgeColor,
    this.muted = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool selected;
  final int badge;
  final Color? badgeColor;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final fg = selected ? c.onInverse : (muted ? c.muted : c.text);
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: selected ? c.inverse : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
            child: Row(children: [
              Icon(icon, size: 20, color: fg),
              const SizedBox(width: 12),
              Expanded(
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w500, color: fg)),
              ),
              if (badge > 0)
                Container(
                  constraints: const BoxConstraints(minWidth: 22),
                  height: 20,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: selected ? c.onInverse : (badgeColor ?? c.inverse),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text('$badge',
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: selected ? c.inverse : Colors.white)),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

// ============================================================ add category

class _AddCategoryDialog extends StatefulWidget {
  const _AddCategoryDialog();

  @override
  State<_AddCategoryDialog> createState() => _AddCategoryDialogState();
}

class _AddCategoryDialogState extends State<_AddCategoryDialog> {
  final _name = TextEditingController();
  String _icon = 'science';
  String _template = 'basic';

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return AlertDialog(
      title: const Text('New sampling category'),
      content: SingleChildScrollView(
        child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _name,
                autofocus: true,
                textCapitalization: TextCapitalization.words,
                decoration: appInputDecoration(context,
                    label: 'Name', hint: 'e.g. Soil Sampling'),
              ),
              const SizedBox(height: 14),
              Text('Icon', style: TextStyle(fontSize: 12.5, color: c.muted)),
              const SizedBox(height: 6),
              Wrap(spacing: 8, children: [
                for (final k in categoryIconChoices)
                  InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => setState(() => _icon = k),
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: _icon == k ? c.accentSoft : c.chip,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color: _icon == k ? c.accent : Colors.transparent,
                            width: 1.5),
                      ),
                      child: Icon(categoryIcon(k),
                          color: _icon == k ? c.accent : c.text),
                    ),
                  ),
              ]),
              const SizedBox(height: 14),
              Text('Form', style: TextStyle(fontSize: 12.5, color: c.muted)),
              for (final e in templateChoices.entries)
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => setState(() => _template = e.key),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(children: [
                      Icon(
                          _template == e.key
                              ? Icons.radio_button_checked_rounded
                              : Icons.radio_button_off_rounded,
                          size: 20,
                          color: _template == e.key ? c.accent : c.muted),
                      const SizedBox(width: 10),
                      Expanded(
                          child: Text(e.value,
                              style: TextStyle(fontSize: 13.5, color: c.text))),
                    ]),
                  ),
                ),
            ]),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            final name = _name.text.trim();
            if (name.isEmpty) return;
            Navigator.pop(
              context,
              CategoriesCompanion.insert(
                id: const Uuid().v4(),
                name: name,
                template: _template,
                iconKey: Value(_icon),
              ),
            );
          },
          child: const Text('Add'),
        ),
      ],
    );
  }
}
