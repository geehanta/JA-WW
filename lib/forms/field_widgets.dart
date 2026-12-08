// ---------------------------------------------------------------------------
// field_widgets.dart
//
// The input controls used inside the multi-step collection modal.
// Every control is "dumb": it receives the current value and reports changes
// through `onChanged`; the modal owns the data.
//
// Design rules (improving on the reference app):
//   • Choices are tappable chips / segmented bars on the same screen –
//     no separate page per question.
//   • Tap a selected single-choice again to clear it (nothing is forced).
//   • Auto-captured values (GPS, weather, times) can always be edited.
// ---------------------------------------------------------------------------
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../theme/app_theme.dart';
import '../widgets/common.dart';
import 'barcode_scanner_page.dart';
import 'templates.dart';

/// Label row shown above each field ("Water colour *").
class FieldLabel extends StatelessWidget {
  const FieldLabel(this.field, {super.key, this.extra});
  final FieldDef field;
  final String? extra;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 8),
      child: Text.rich(TextSpan(
        style: TextStyle(
            fontSize: 13.5, fontWeight: FontWeight.w600, color: c.text),
        children: [
          TextSpan(text: field.label),
          if (field.required)
            const TextSpan(
                text: ' *', style: TextStyle(color: AppColors.red)),
          if (extra != null)
            TextSpan(
                text: '  $extra',
                style: TextStyle(fontWeight: FontWeight.w400, color: c.muted)),
        ],
      )),
    );
  }
}

// ------------------------------------------------------------------ choices

/// Wrap of chips for single, multi and colour-swatch questions.
class ChoiceChipsField extends StatelessWidget {
  const ChoiceChipsField({
    super.key,
    required this.field,
    required this.value,
    required this.onChanged,
  });

  final FieldDef field;

  /// String for single/swatch, List<String> for multi.
  final Object? value;
  final ValueChanged<Object?> onChanged;

  bool get _multi => field.type == FieldType.multi;

  Set<String> get _selected => _multi
      ? {...((value as List?)?.cast<String>() ?? const <String>[])}
      : {if (value is String) value as String};

  void _tap(String v) {
    if (!_multi) {
      // Single choice: tap again to clear.
      onChanged(_selected.contains(v) ? null : v);
      return;
    }
    final next = {..._selected};
    if (next.contains(v)) {
      next.remove(v);
    } else if (v == field.exclusive) {
      next
        ..clear()
        ..add(v); // "None" clears everything else
    } else {
      next
        ..remove(field.exclusive)
        ..add(v);
    }
    onChanged(next.isEmpty ? null : next.toList());
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final sel = _selected;
    return Wrap(spacing: 8, runSpacing: 8, children: [
      for (final o in field.options)
        _Chip(
          label: o.text,
          selected: sel.contains(o.value),
          swatch: o.swatch,
          showCheck: _multi,
          colors: c,
          onTap: () => _tap(o.value),
        ),
    ]);
  }
}

class _Chip extends StatelessWidget {
  const _Chip({
    required this.label,
    required this.selected,
    required this.onTap,
    required this.colors,
    this.swatch,
    this.showCheck = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final AppColors colors;
  final Color? swatch;
  final bool showCheck;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return Material(
      color: selected ? c.accentSoft : c.surface,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
                color: selected ? c.accent : c.line, width: 1.5),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (swatch != null) ...[
              Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(
                  color: swatch,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.black12),
                ),
              ),
              const SizedBox(width: 7),
            ],
            if (showCheck && selected) ...[
              Icon(Icons.check_rounded, size: 16, color: c.accent),
              const SizedBox(width: 5),
            ],
            Text(label,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? c.accent : c.text,
                )),
          ]),
        ),
      ),
    );
  }
}

/// Segmented bar for 2–4 short single-choice options.
class SegmentedField extends StatelessWidget {
  const SegmentedField({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
  });

  final List<FieldOption> options;
  final String? value;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
          color: c.chip, borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        for (final o in options)
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onChanged(value == o.value ? null : o.value),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(
                  color: value == o.value ? c.surface : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                  boxShadow: value == o.value
                      ? const [
                          BoxShadow(
                              color: Color(0x14000000),
                              blurRadius: 3,
                              offset: Offset(0, 1))
                        ]
                      : null,
                ),
                child: Text(
                  o.text,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight:
                        value == o.value ? FontWeight.w600 : FontWeight.w500,
                    color: value == o.value ? c.text : c.muted,
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

/// Horizontal tabs for the wastewater sampling locations.
class LocationTabs extends StatelessWidget {
  const LocationTabs({
    super.key,
    required this.locations,
    required this.value,
    required this.onChanged,
  });

  final List<String> locations;
  final String? value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: [
        for (final l in locations)
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Material(
              color: value == l ? c.inverse : c.chip,
              borderRadius: BorderRadius.circular(10),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => onChanged(l),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Text(l,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: value == l ? c.onInverse : c.muted,
                      )),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

// ------------------------------------------------------------------ numbers

/// − n + stepper for whole numbers (e.g. number of bags).
class CounterField extends StatelessWidget {
  const CounterField({super.key, required this.value, required this.onChanged});
  final int? value;
  final ValueChanged<int?> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final n = value ?? 0;
    Widget btn(IconData icon, VoidCallback? onTap) => Material(
          color: c.chip,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: SizedBox(
                width: 48, height: 48, child: Icon(icon, color: c.text)),
          ),
        );
    return Row(children: [
      btn(Icons.remove_rounded,
          n > 0 ? () => onChanged(n - 1 == 0 ? null : n - 1) : null),
      Expanded(
        child: Text(value == null ? '—' : '$n',
            textAlign: TextAlign.center,
            style: TextStyle(
                fontSize: 22, fontWeight: FontWeight.w700, color: c.text)),
      ),
      btn(Icons.add_rounded, () => onChanged(n + 1)),
    ]);
  }
}

/// Allows digits, one decimal point and a leading minus sign.
final decimalFormatter =
    FilteringTextInputFormatter.allow(RegExp(r'^-?\d*\.?\d*'));

// -------------------------------------------------------------------- time

/// Shows a HH:mm time with a "Now" button; tap to pick another time.
class TimeField extends StatelessWidget {
  const TimeField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.placeholder = 'Not set',
  });

  final String label;
  final String? value;
  final ValueChanged<String> onChanged;
  final String placeholder;

  Future<void> _pick(BuildContext context) async {
    final parts = (value ?? '').split(':');
    final initial = parts.length == 2
        ? TimeOfDay(
            hour: int.tryParse(parts[0]) ?? 0,
            minute: int.tryParse(parts[1]) ?? 0)
        : TimeOfDay.now();
    final t = await showTimePicker(
      context: context,
      initialTime: initial,
      // Force 24-hour format as the protocol requires.
      builder: (ctx, child) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (t != null) onChanged('${two(t.hour)}:${two(t.minute)}');
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return SurfaceCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      onTap: () => _pick(context),
      child: Row(children: [
        Icon(Icons.schedule_rounded, color: c.muted, size: 20),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: TextStyle(fontSize: 11.5, color: c.muted)),
            Text(value ?? placeholder,
                style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: value == null ? c.muted : c.text)),
          ]),
        ),
        TextButton(
          onPressed: () => onChanged(fmtTime(DateTime.now())),
          child: Text('Now', style: TextStyle(color: c.accent)),
        ),
      ]),
    );
  }
}

// ------------------------------------------------------------------- photos

/// Thumbnails + an "Add" tile. Photos are copied into the app's private
/// media folder so they survive gallery clean-ups until they are synced.
class PhotoField extends StatelessWidget {
  const PhotoField({
    super.key,
    required this.recordId,
    required this.fieldKey,
    required this.paths,
    required this.onChanged,
  });

  final String recordId;
  final String fieldKey;
  final List<String> paths;
  final ValueChanged<List<String>?> onChanged;

  Future<void> _add(BuildContext context) async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('Take a photo'),
            onTap: () => Navigator.pop(ctx, ImageSource.camera),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Choose from gallery'),
            onTap: () => Navigator.pop(ctx, ImageSource.gallery),
          ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (source == null) return;

    // imageQuality + maxWidth keep each photo around 200–400 KB.
    final picked = await ImagePicker()
        .pickImage(source: source, imageQuality: 70, maxWidth: 1600);
    if (picked == null) return;

    final docs = await getApplicationDocumentsDirectory();
    final media = Directory(p.join(docs.path, 'media'));
    await media.create(recursive: true);
    final dest = p.join(media.path,
        '${recordId}_${fieldKey}_${DateTime.now().millisecondsSinceEpoch}.jpg');
    await File(picked.path).copy(dest);
    onChanged([...paths, dest]);
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Wrap(spacing: 10, runSpacing: 10, children: [
      for (final path in paths)
        Stack(children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Image.file(File(path),
                width: 92,
                height: 92,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => Container(
                    width: 92,
                    height: 92,
                    color: c.chip,
                    child: Icon(Icons.broken_image_outlined, color: c.muted))),
          ),
          Positioned(
            top: 4,
            right: 4,
            child: GestureDetector(
              onTap: () {
                final next = [...paths]..remove(path);
                onChanged(next.isEmpty ? null : next);
              },
              child: Container(
                width: 24,
                height: 24,
                decoration: const BoxDecoration(
                    color: Colors.black54, shape: BoxShape.circle),
                child: const Icon(Icons.close_rounded,
                    size: 15, color: Colors.white),
              ),
            ),
          ),
        ]),
      // "Add photo" tile
      InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _add(context),
        child: Container(
          width: 92,
          height: 92,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: c.line, width: 1.5),
            color: c.surface,
          ),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(Icons.add_a_photo_outlined, color: c.muted),
            const SizedBox(height: 4),
            Text('Add', style: TextStyle(fontSize: 12, color: c.muted)),
          ]),
        ),
      ),
    ]);
  }
}

// ----------------------------------------------------------------- barcodes

/// Scan, type or auto-generate any number of bag codes. Never required.
class BarcodesField extends StatelessWidget {
  const BarcodesField({
    super.key,
    required this.codes,
    required this.onChanged,
    this.hint,
  });

  final List<String> codes;
  final ValueChanged<List<String>?> onChanged;
  final String? hint;

  void _addCode(BuildContext context, String code) {
    code = code.trim();
    if (code.isEmpty) return;
    if (codes.contains(code)) {
      toast(context, 'That barcode is already in the list');
      return;
    }
    onChanged([...codes, code]);
  }

  Future<void> _scan(BuildContext context) async {
    final code = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const BarcodeScannerPage()),
    );
    if (code != null && context.mounted) _addCode(context, code);
  }

  Future<void> _type(BuildContext context) async {
    final ctrl = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Enter barcode'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          textCapitalization: TextCapitalization.characters,
          decoration: appInputDecoration(ctx, label: 'Barcode'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text),
              child: const Text('Add')),
        ],
      ),
    );
    if (code != null && context.mounted) _addCode(context, code);
  }

  /// JAWW-YYMMDD-HHMMSS-n, unique per device and readable on a label.
  void _auto(BuildContext context) {
    final n = DateTime.now();
    final id = 'JAWW-${two(n.year % 100)}${two(n.month)}${two(n.day)}-'
        '${two(n.hour)}${two(n.minute)}${two(n.second)}-${codes.length + 1}';
    _addCode(context, id);
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // Big scan button – the main action.
      Material(
        color: c.inverse,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () => _scan(context),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 26),
            child: Column(children: [
              Icon(Icons.qr_code_scanner_rounded,
                  size: 40, color: c.onInverse),
              const SizedBox(height: 8),
              Text('Scan a bag barcode',
                  style: TextStyle(
                      color: c.onInverse,
                      fontWeight: FontWeight.w600,
                      fontSize: 15)),
            ]),
          ),
        ),
      ),
      const SizedBox(height: 10),
      Row(children: [
        Expanded(
            child: SecondaryButton(
                label: 'Type it',
                icon: Icons.keyboard_outlined,
                onPressed: () => _type(context))),
        const SizedBox(width: 10),
        Expanded(
            child: SecondaryButton(
                label: 'Auto-ID',
                icon: Icons.add_rounded,
                onPressed: () => _auto(context))),
      ]),
      SectionLabel(
          '${codes.length} bag${codes.length == 1 ? '' : 's'} added'),
      if (codes.isEmpty)
        Text(hint ?? 'Optional.',
            textAlign: TextAlign.center,
            style: TextStyle(color: c.muted, fontSize: 13))
      else
        SurfaceCard(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
          child: Column(children: [
            for (final code in codes)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const IconBadge(Icons.qr_code_2_rounded, size: 34),
                title: Text(code,
                    style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600)),
                trailing: IconButton(
                  icon: Icon(Icons.delete_outline_rounded, color: c.muted),
                  onPressed: () {
                    final next = [...codes]..remove(code);
                    onChanged(next.isEmpty ? null : next);
                  },
                ),
              ),
          ]),
        ),
    ]);
  }
}
