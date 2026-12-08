// ---------------------------------------------------------------------------
// collection_sheet.dart
//
// The multi-step modal used to fill in a sample record.
//
//   ┌ header:  "Wastewater · Step 2 of 6"  +  close (X)
//   ├ progress bar (one segment per step)
//   ├ body:    the fields of the current step (from templates.dart)
//   └ footer:  Back / Next   …and on the final Review step:
//                [ Save & sync now ]        → saves, then pushes to server
//                [ Cancel ] [ Save on device ] → saves locally (pending)
//
// Closing with unsaved changes asks: Keep editing / Save draft / Discard.
//
// Open it with:  openCollectionSheet(context, category: cat, existing: rec)
// ---------------------------------------------------------------------------
import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../data/database.dart';
import '../services/location_weather.dart';
import '../services/services.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/layout.dart';
import 'field_widgets.dart';
import 'templates.dart';

/// Opens the modal. Pass [existing] to open a saved record.
/// Someone else's record opens VIEW-ONLY unless the user is an administrator
/// (rules in AuthService.canModify).
Future<void> openCollectionSheet(
  BuildContext context, {
  required SamplingCategory category,
  SampleRecord? existing,
}) {
  final readOnly = existing != null && !auth.canModify(existing);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true, // lets the sheet be almost full height
    useSafeArea: true,
    isDismissible: false, // closing goes through the "unsaved?" check
    enableDrag: false,
    backgroundColor: Colors.transparent,
    // Material's default caps sheets at 640 dp wide, which looked cramped on
    // tablets. Use the full width; the content inside is centred instead.
    constraints: const BoxConstraints(maxWidth: double.infinity),
    builder: (_) => CollectionSheet(
        category: category, existing: existing, readOnly: readOnly),
  );
}

/// Widest the form content gets on a tablet before it is centred.
const double _kFormMaxWidth = 820;

class CollectionSheet extends StatefulWidget {
  const CollectionSheet({
    super.key,
    required this.category,
    this.existing,
    this.readOnly = false,
  });
  final SamplingCategory category;
  final SampleRecord? existing;

  /// View-only: nothing can be changed or saved.
  final bool readOnly;

  @override
  State<CollectionSheet> createState() => _CollectionSheetState();
}

class _CollectionSheetState extends State<CollectionSheet> {
  late final FormTemplate template = templateFor(widget.category.template);

  /// Stable id: reused when editing so the server upsert updates the row.
  late final String recordId = widget.existing?.id ?? const Uuid().v4();

  /// All answers, keyed by FieldDef.key (plus the auto context keys).
  late final Map<String, dynamic> values;

  /// Text controllers for text/number fields, created lazily.
  final Map<String, TextEditingController> _controllers = {};

  int _step = 0;
  bool _dirty = false; // anything changed since opening?
  bool _busy = false; // saving in progress
  bool _capturing = false; // GPS / weather lookup running

  /// Form steps + 1 extra "Review" step at the end.
  int get _stepCount => template.steps.length + 1;
  bool get _onReview => _step == template.steps.length;

  @override
  void initState() {
    super.initState();
    if (widget.existing != null) {
      values = jsonDecode(widget.existing!.dataJson) as Map<String, dynamic>;
    } else {
      // New record: sensible defaults so the collector types as little as
      // possible.
      values = {
        'project_id': appSettings.lastProjectId.isEmpty
            ? null
            : appSettings.lastProjectId,
        'project_code': appSettings.lastProjectCode.isEmpty
            ? null
            : appSettings.lastProjectCode,
        'start_time': fmtTime(DateTime.now()),
        if (template.locations.isNotEmpty) 'location': template.locations.first,
      };
    }
    if (widget.readOnly) {
      _step = template.steps.length; // open on the summary
    } else if (values['latitude'] == null) {
      _captureContext();
    }
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  // ---------------------------------------------------------------- helpers

  void _set(String key, Object? value) => setState(() {
        if (value == null) {
          values.remove(key);
        } else {
          values[key] = value;
        }
        _dirty = true;
      });

  TextEditingController _controllerFor(FieldDef f) =>
      _controllers.putIfAbsent(f.key, () {
        final ctrl = TextEditingController(text: values[f.key]?.toString());
        ctrl.addListener(() {
          final t = ctrl.text.trim();
          final Object? v = t.isEmpty
              ? null
              : (f.type == FieldType.number ? (num.tryParse(t) ?? t) : t);
          if (values[f.key] != v) _set(f.key, v);
        });
        return ctrl;
      });

  /// Fills GPS + weather automatically (best effort, non-blocking).
  Future<void> _captureContext() async {
    setState(() => _capturing = true);
    final fix = await LocationService.current();
    if (fix != null && mounted) {
      setState(() {
        values['latitude'] = double.parse(fix.lat.toStringAsFixed(6));
        values['longitude'] = double.parse(fix.lon.toStringAsFixed(6));
        values['gps_accuracy_m'] = fix.accuracy.round();
        values['gps_time'] = fix.time.toUtc().toIso8601String();
      });
      final w = await WeatherService.fetch(fix.lat, fix.lon);
      if (w != null && mounted) {
        setState(() {
          values['air_temp'] = w.airTemp;
          values['humidity'] = w.humidity;
          values['wind_force_bft'] = w.windBeaufort;
          values['wind_direction'] = w.windDirection;
          values['weather'] = w.condition;
          values['rain_24h_mm'] = w.rain24h;
          values['weather_source'] = 'open-meteo';
        });
      }
    }
    if (mounted) setState(() => _capturing = false);
  }

  // ------------------------------------------------------------------ saving

  /// Saves the record with [status]. If [syncAfter], pushes it right away.
  Future<void> _save(String status, {bool syncAfter = false}) async {
    // Safety net: never save a record the user isn't allowed to change,
    // even if a button were somehow reachable.
    final existing = widget.existing;
    if (widget.readOnly || (existing != null && !auth.canModify(existing))) {
      toast(context, 'View only: this record belongs to ${existing?.collectedBy}.');
      return;
    }
    final projectId = (values['project_id'] as String?)?.trim() ?? '';
    if (status != RecordStatus.draft && projectId.isEmpty) {
      setState(() => _step = 0);
      toast(context, 'Project-ID is required');
      return;
    }

    setState(() => _busy = true);
    final now = DateTime.now();
    if (status != RecordStatus.draft) {
      values['end_time'] ??= fmtTime(now);
    }
    // The record keeps its original collector. When an administrator edits
    // someone else's record, that is noted separately.
    final me = auth.user?.username ?? 'unknown';
    final owner = existing?.collectedBy ?? me;
    values['personnel_id'] = values['personnel_id'] ?? owner;
    if (owner != me) {
      values['edited_by'] = me;
      values['edited_at'] = DateTime.now().toUtc().toIso8601String();
    }

    await appDb.upsertRecord(RecordsCompanion.insert(
      id: recordId,
      categoryId: widget.category.id,
      title: template.titleFor(values, widget.category.name),
      dataJson: jsonEncode(values),
      status: status,
      completion: Value(template.completion(values)),
      latitude: Value((values['latitude'] as num?)?.toDouble()),
      longitude: Value((values['longitude'] as num?)?.toDouble()),
      collectedBy: owner,
      createdAt: widget.existing?.createdAt ?? now,
      updatedAt: now,
    ));

    // Remember project fields for the next form.
    await appSettings.update(
      lastProjectId: projectId,
      lastProjectCode: (values['project_code'] as String?) ?? '',
    );

    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context);

    String msg = switch (status) {
      RecordStatus.draft => 'Saved as draft',
      _ => syncAfter ? 'Saved. Syncing…' : 'Saved on this phone',
    };
    messenger.showSnackBar(SnackBar(
        content: Text(msg), behavior: SnackBarBehavior.floating));

    if (syncAfter) {
      msg = await syncService.syncNow(onlyIds: [recordId]);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
            content: Text(msg), behavior: SnackBarBehavior.floating));
    }
  }

  /// X / Cancel: ask before throwing work away.
  Future<void> _close() async {
    if (!_dirty) {
      Navigator.pop(context);
      return;
    }
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Leave this form?'),
        content: const Text(
            'You have unsaved changes. Save them as a draft to finish later, '
            'or discard them.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, 'discard'),
              child: const Text('Discard',
                  style: TextStyle(color: AppColors.red))),
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Keep editing')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, 'draft'),
              child: const Text('Save draft')),
        ],
      ),
    );
    if (!mounted) return;
    if (choice == 'discard') Navigator.pop(context);
    if (choice == 'draft') _save(RecordStatus.draft);
  }

  // ------------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final title = _onReview
        ? (widget.readOnly ? 'Summary' : 'Review & save')
        : template.steps[_step].title;

    return FractionallySizedBox(
      heightFactor: .96,
      child: Container(
        decoration: BoxDecoration(
          color: c.background,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        ),
        // Full-width sheet; header, form and buttons stay centred and at a
        // comfortable reading width on tablets.
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _kFormMaxWidth),
            child: Column(children: [
          // Grab handle
          Container(
            width: 40,
            height: 5,
            margin: const EdgeInsets.only(top: 9, bottom: 4),
            decoration: BoxDecoration(
                color: c.line, borderRadius: BorderRadius.circular(3)),
          ),
          // Header
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 6, 12, 10),
            child: Row(children: [
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                          '${widget.category.name} · Step ${_step + 1} of $_stepCount'
                          '${widget.readOnly ? ' · view only' : ''}',
                          style: TextStyle(fontSize: 12, color: c.muted)),
                      const SizedBox(height: 2),
                      Text(title,
                          style: TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -.3,
                              color: c.text)),
                    ]),
              ),
              IconButton.outlined(
                onPressed: _busy ? null : _close,
                icon: const Icon(Icons.close_rounded),
                style: IconButton.styleFrom(
                    side: BorderSide(color: c.line),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12))),
              ),
            ]),
          ),
          // Progress segments – tap a finished one to jump back
          // (in view-only mode any step can be opened).
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Row(children: [
              for (var i = 0; i < _stepCount; i++)
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: (i < _step || widget.readOnly)
                        ? () => setState(() => _step = i)
                        : null,
                    // Taller invisible hit area around the thin bar.
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: AnimatedContainer(
                      duration: const Duration(milliseconds: 250),
                      height: 4,
                      margin: EdgeInsets.only(right: i == _stepCount - 1 ? 0 : 4),
                      decoration: BoxDecoration(
                        color: i <= _step ? c.accent : c.line,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    ),
                  ),
                ),
            ]),
          ),
          if (widget.readOnly) _viewOnlyBanner(c),
          // Body: fills the height, content centred vertically, scrolls when
          // long. In view-only mode every input ignores touches.
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              child: IgnorePointer(
                key: ValueKey(_step),
                ignoring: widget.readOnly,
                child: CenteredScroll(
                  maxWidth: _kFormMaxWidth,
                  padding: EdgeInsets.fromLTRB(
                      isTablet(context) ? 28 : 18, 4,
                      isTablet(context) ? 28 : 18, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: _onReview
                        ? _buildReview(c)
                        : [
                            for (final f in template.steps[_step].fields)
                              ..._buildField(f, c)
                          ],
                  ),
                ),
              ),
            ),
          ),
          _buildFooter(c),
        ]),
          ),
        ),
      ),
    );
  }

  /// Shown above the form when the record belongs to another collector.
  Widget _viewOnlyBanner(AppColors c) => Container(
        margin: const EdgeInsets.fromLTRB(18, 10, 18, 0),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: c.chip,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(children: [
          Icon(Icons.lock_outline_rounded, size: 18, color: c.muted),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'View only · collected by ${widget.existing?.collectedBy}. '
              'Only they or an administrator can change it.',
              style: TextStyle(fontSize: 12.5, color: c.text),
            ),
          ),
        ]),
      );

  /// Widgets for one field (label + control).
  List<Widget> _buildField(FieldDef f, AppColors c) {
    switch (f.type) {
      case FieldType.location:
        return [
          const SizedBox(height: 14),
          LocationTabs(
            locations: template.locations,
            value: values['location'] as String?,
            onChanged: (v) => _set('location', v),
          ),
        ];

      case FieldType.text:
      case FieldType.number:
        return [
          const SizedBox(height: 12),
          TextField(
            controller: _controllerFor(f),
            keyboardType: f.type == FieldType.number
                ? const TextInputType.numberWithOptions(
                    decimal: true, signed: true)
                : TextInputType.text,
            inputFormatters:
                f.type == FieldType.number ? [decimalFormatter] : null,
            textCapitalization: TextCapitalization.sentences,
            decoration: appInputDecoration(context,
                label: f.required ? '${f.label} *' : f.label,
                hint: f.hint,
                suffixText: f.unit),
          ),
        ];

      case FieldType.counter:
        return [
          FieldLabel(f),
          CounterField(
              value: (values[f.key] as num?)?.toInt(),
              onChanged: (v) => _set(f.key, v)),
        ];

      case FieldType.single:
      case FieldType.multi:
      case FieldType.swatch:
        return [
          FieldLabel(f,
              extra: f.type == FieldType.multi ? '· select all that apply' : null),
          ChoiceChipsField(
              field: f, value: values[f.key], onChanged: (v) => _set(f.key, v)),
        ];

      case FieldType.segmented:
        return [
          FieldLabel(f),
          SegmentedField(
              options: f.options,
              value: values[f.key] as String?,
              onChanged: (v) => _set(f.key, v)),
        ];

      case FieldType.time:
        return [
          const SizedBox(height: 12),
          TimeField(
              label: f.label,
              value: values[f.key] as String?,
              onChanged: (v) => _set(f.key, v)),
        ];

      case FieldType.photo:
        return [
          FieldLabel(f),
          PhotoField(
            recordId: recordId,
            fieldKey: f.key,
            paths: (values[f.key] as List?)?.cast<String>() ?? const [],
            onChanged: (v) => _set(f.key, v),
          ),
        ];

      case FieldType.barcodes:
        return [
          const SizedBox(height: 14),
          BarcodesField(
            codes: (values[f.key] as List?)?.cast<String>() ?? const [],
            hint: f.hint,
            onChanged: (v) => _set(f.key, v),
          ),
        ];

      case FieldType.siteContext:
        return [const SizedBox(height: 12), _siteContextCard(c)];
    }
  }

  /// GPS + weather card with Refresh and Edit.
  Widget _siteContextCard(AppColors c) {
    final lat = values['latitude'] as num?;
    final lon = values['longitude'] as num?;
    String v(String k, [String unit = '']) =>
        values[k] == null ? '—' : '${values[k]}$unit';

    Widget tile(String value, String label) => Expanded(
          child: Container(
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: c.line)),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(value,
                  style: TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w700, color: c.text)),
              Text(label, style: TextStyle(fontSize: 11, color: c.muted)),
            ]),
          ),
        );

    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const IconBadge(Icons.location_on_outlined),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                lat == null
                    ? (_capturing ? 'Finding location…' : 'No GPS fix')
                    : '${lat.toStringAsFixed(5)}, ${lon!.toStringAsFixed(5)}',
                style: TextStyle(
                    fontWeight: FontWeight.w600, fontSize: 14, color: c.text),
              ),
              Text(
                lat == null
                    ? 'Turn on location, or enter values with Edit'
                    : '±${values['gps_accuracy_m'] ?? '?'} m',
                style: TextStyle(fontSize: 12, color: c.muted),
              ),
            ]),
          ),
          _capturing
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : IconButton(
                  tooltip: 'Capture again',
                  onPressed: _captureContext,
                  icon: Icon(Icons.my_location_rounded, color: c.accent)),
        ]),
        Divider(height: 22, color: c.line),
        Row(children: [
          Icon(Icons.wb_sunny_outlined, size: 17, color: c.accent),
          const SizedBox(width: 6),
          Text('Weather',
              style: TextStyle(fontWeight: FontWeight.w600, color: c.text)),
          const Spacer(),
          Text(values['weather_source'] == 'open-meteo' ? 'Auto · ' : '',
              style: TextStyle(fontSize: 12, color: c.muted)),
          GestureDetector(
            onTap: _editContext,
            child: Text('Edit',
                style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: c.accent)),
          ),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          tile(v('air_temp', '°C'), 'Air temp'),
          const SizedBox(width: 8),
          tile(v('humidity', '%'), 'Humidity'),
          const SizedBox(width: 8),
          tile(
              values['wind_force_bft'] == null
                  ? '—'
                  : '${values['wind_force_bft']} ${values['wind_direction'] ?? ''}',
              'Wind (Bft)'),
        ]),
        const SizedBox(height: 8),
        Text(
          '${v('weather')} · Rain last 24 h: ${v('rain_24h_mm', ' mm')}',
          style: TextStyle(fontSize: 12, color: c.muted),
        ),
      ]),
    );
  }

  /// Dialog to correct GPS/weather values by hand.
  Future<void> _editContext() async {
    const keys = {
      'air_temp': 'Air temperature (°C)',
      'humidity': 'Relative humidity (%)',
      'wind_force_bft': 'Wind force (Beaufort 0–12)',
      'wind_direction': 'Wind direction (N, NE, …)',
      'weather': 'Weather condition',
      'rain_24h_mm': 'Rain last 24 h (mm)',
      'latitude': 'Latitude',
      'longitude': 'Longitude',
    };
    const textKeys = {'wind_direction', 'weather'};
    final ctrls = {
      for (final k in keys.keys)
        k: TextEditingController(text: values[k]?.toString() ?? '')
    };
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Edit conditions'),
        content: SizedBox(
          width: 360,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final e in keys.entries)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: TextField(
                    controller: ctrls[e.key],
                    keyboardType: textKeys.contains(e.key)
                        ? TextInputType.text
                        : const TextInputType.numberWithOptions(
                            decimal: true, signed: true),
                    decoration: appInputDecoration(ctx, label: e.value),
                  ),
                ),
            ]),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Save')),
        ],
      ),
    );
    if (ok == true) {
      setState(() {
        for (final e in ctrls.entries) {
          final t = e.value.text.trim();
          if (t.isEmpty) {
            values.remove(e.key);
          } else {
            values[e.key] = textKeys.contains(e.key) ? t : (num.tryParse(t) ?? t);
          }
        }
        values['weather_source'] = 'manual';
        _dirty = true;
      });
    }
    for (final c in ctrls.values) {
      c.dispose();
    }
  }

  /// Final step: completion ring, per-step summary with Edit links, notes,
  /// end time.
  List<Widget> _buildReview(AppColors c) {
    final pct = template.completion(values);
    final missing = template.missing(values);

    String show(Object? x) {
      if (x == null) return '';
      if (x is List) {
        return x.isEmpty
            ? ''
            : (x.first is String && (x.first as String).contains('/')
                ? '${x.length} photo${x.length == 1 ? '' : 's'}'
                : x.join(', '));
      }
      return x.toString();
    }

    return [
      const SizedBox(height: 12),
      SurfaceCard(
        child: Row(children: [
          SizedBox(
            width: 58,
            height: 58,
            child: Stack(alignment: Alignment.center, children: [
              SizedBox.expand(
                child: CircularProgressIndicator(
                  value: pct / 100,
                  strokeWidth: 6,
                  backgroundColor: c.line,
                  color: c.accent,
                ),
              ),
              Text('$pct%',
                  style: TextStyle(
                      fontWeight: FontWeight.w700, fontSize: 14, color: c.text)),
            ]),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(pct == 100 ? 'Everything filled in' : 'Ready to save',
                  style: TextStyle(
                      fontWeight: FontWeight.w600, fontSize: 14, color: c.text)),
              const SizedBox(height: 2),
              Text(
                missing.isEmpty
                    ? 'No empty fields.'
                    : 'Optional, still empty: ${missing.take(3).join(', ')}'
                        '${missing.length > 3 ? ' +${missing.length - 3} more' : ''}',
                style: TextStyle(fontSize: 12, color: c.muted),
              ),
            ]),
          ),
        ]),
      ),
      const SizedBox(height: 10),
      SurfaceCard(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        child: Column(children: [
          for (var i = 0; i < template.steps.length; i++)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(template.steps[i].title,
                  style: TextStyle(fontSize: 12, color: c.muted)),
              subtitle: Text(
                () {
                  final s = template.steps[i].summaryKeys
                      .map((k) => show(values[k]))
                      .where((s) => s.isNotEmpty)
                      .join(' · ');
                  return s.isEmpty ? 'Nothing entered' : s;
                }(),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 14, fontWeight: FontWeight.w600, color: c.text),
              ),
              trailing: widget.readOnly
                  ? null
                  : TextButton(
                      onPressed: () => setState(() => _step = i),
                      child: Text('Edit', style: TextStyle(color: c.accent)),
                    ),
            ),
        ]),
      ),
      const SizedBox(height: 14),
      TextField(
        controller: _controllerFor(
            const FieldDef('notes', 'Notes / comments', FieldType.text)),
        minLines: 2,
        maxLines: 5,
        textCapitalization: TextCapitalization.sentences,
        decoration: appInputDecoration(context,
            label: 'Notes / comments (optional)'),
      ),
      const SizedBox(height: 12),
      TimeField(
        label: 'End of collection',
        value: values['end_time'] as String?,
        placeholder: 'Set automatically when you save',
        onChanged: (v) => _set('end_time', v),
      ),
      const SizedBox(height: 12),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(Icons.person_outline_rounded, size: 16, color: c.muted),
        const SizedBox(width: 6),
        Text(
            widget.existing != null && widget.existing!.collectedBy != auth.user?.username
                ? 'Collected by ${widget.existing!.collectedBy}'
                : 'Signed as ${auth.user?.username ?? '—'}',
            style: TextStyle(fontSize: 12.5, color: c.muted)),
      ]),
    ];
  }

  Widget _buildFooter(AppColors c) {
    final bottom = MediaQuery.of(context).viewPadding.bottom;
    return Container(
      padding: EdgeInsets.fromLTRB(18, 12, 18, 14 + bottom),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.line)),
      ),
      child: widget.readOnly
          // View-only: just move between steps, or close.
          ? Row(children: [
              if (_step > 0) ...[
                Expanded(
                  flex: 2,
                  child: SecondaryButton(
                    label: 'Back',
                    icon: Icons.chevron_left_rounded,
                    onPressed: () => setState(() => _step--),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                flex: 3,
                child: _step < template.steps.length
                    ? PrimaryButton(
                        inverse: true,
                        label: 'Next',
                        onPressed: () => setState(() => _step++))
                    : PrimaryButton(
                        inverse: true,
                        label: 'Close',
                        onPressed: () => Navigator.pop(context)),
              ),
            ])
          : _onReview
          ? Column(mainAxisSize: MainAxisSize.min, children: [
              PrimaryButton(
                label: 'Save & sync now',
                icon: Icons.cloud_upload_outlined,
                busy: _busy,
                onPressed: () =>
                    _save(RecordStatus.pending, syncAfter: true),
              ),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  flex: 2,
                  child: TextButton(
                    onPressed: _busy ? null : _close,
                    child: Text('Cancel', style: TextStyle(color: c.muted)),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 3,
                  child: SecondaryButton(
                    label: 'Save on device',
                    icon: Icons.save_outlined,
                    onPressed:
                        _busy ? null : () => _save(RecordStatus.pending),
                  ),
                ),
              ]),
            ])
          : Row(children: [
              Expanded(
                flex: 2,
                child: _step == 0
                    ? TextButton(
                        onPressed: _close,
                        child: Text('Cancel', style: TextStyle(color: c.muted)),
                      )
                    : SecondaryButton(
                        label: 'Back',
                        icon: Icons.chevron_left_rounded,
                        onPressed: () => setState(() => _step--),
                      ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 3,
                child: PrimaryButton(
                  inverse: true,
                  label: _step == template.steps.length - 1 ? 'Review' : 'Next',
                  onPressed: () {
                    FocusScope.of(context).unfocus();
                    setState(() => _step++);
                  },
                ),
              ),
            ]),
    );
  }
}
