// ---------------------------------------------------------------------------
// templates.dart
//
// Declarative form definitions. Each sampling category points at one
// template; the multi-step modal (collection_sheet.dart) renders whatever is
// described here. To add or change a question, edit the lists below — no UI
// code needs to change.
//
// Only Project-ID is required. Everything else is optional and simply counts
// towards the completion percentage.
// ---------------------------------------------------------------------------
import 'package:material_ui/material_ui.dart';

/// The kinds of input the form engine knows how to draw.
enum FieldType {
  text, // free text
  number, // decimal number (with optional unit)
  counter, // whole number with − / + buttons
  single, // pick one (chips)
  multi, // pick several (chips)
  segmented, // pick one of 2–4 short options (segmented bar)
  swatch, // pick one colour (chips with colour dots)
  photo, // camera / gallery, several photos
  barcodes, // scan / type / auto-generate several codes
  time, // HH:mm, pre-filled with "now"
  siteContext, // GPS + weather card, captured automatically
  location, // sampling-location selector shown as tabs
}

/// One answer choice.
class FieldOption {
  const FieldOption(this.value, [this.label, this.swatch]);
  final String value;
  final String? label;
  final Color? swatch;
  String get text => label ?? value;
}

/// One question.
class FieldDef {
  const FieldDef(
    this.key,
    this.label,
    this.type, {
    this.options = const [],
    this.required = false,
    this.hint,
    this.unit,
    this.exclusive,
    this.countsToCompletion = true,
  });

  /// Key used in the saved JSON and in the MySQL column / JSON path.
  final String key;
  final String label;
  final FieldType type;
  final List<FieldOption> options;
  final bool required;
  final String? hint;
  final String? unit;

  /// For [FieldType.multi]: an option (e.g. "None") that clears the others.
  final String? exclusive;

  /// Auto-filled fields (times, personnel) don't affect the percentage.
  final bool countsToCompletion;
}

/// One page of the multi-step modal.
class FormStepDef {
  const FormStepDef(this.title, this.fields, {this.summaryKeys = const []});
  final String title;
  final List<FieldDef> fields;

  /// Keys whose values are shown in the review summary for this step.
  final List<String> summaryKeys;
}

/// A complete form.
class FormTemplate {
  const FormTemplate({
    required this.id,
    required this.steps,
    this.locations = const [],
  });

  final String id;
  final List<FormStepDef> steps;

  /// Sampling locations shown as tabs (wastewater only).
  final List<String> locations;

  Iterable<FieldDef> get allFields => steps.expand((s) => s.fields);

  /// Keys of every photo field (the SyncService uploads these files).
  List<String> get photoKeys => [
        for (final f in allFields)
          if (f.type == FieldType.photo) f.key
      ];

  /// Percentage (0–100) of countable fields that have a value.
  int completion(Map<String, dynamic> v) {
    final fields = allFields.where((f) => f.countsToCompletion).toList();
    if (fields.isEmpty) return 100;
    final filled = fields.where((f) => isFilled(f, v)).length;
    return (filled * 100 / fields.length).round();
  }

  /// Names of countable fields that are still empty (shown on review).
  List<String> missing(Map<String, dynamic> v) => [
        for (final f in allFields)
          if (f.countsToCompletion && !isFilled(f, v)) f.label
      ];

  /// List label, e.g. "L1 · Edge — REDI-NET Phase IV".
  String titleFor(Map<String, dynamic> v, String categoryName) {
    final loc = v['location'] as String?;
    final project = (v['project_id'] as String?)?.trim();
    final parts = [
      if (loc != null && loc.isNotEmpty) loc,
      if (id == 'feces' && v['species'] != null) v['species'] as String,
      if (project != null && project.isNotEmpty) project,
    ];
    return parts.isEmpty ? categoryName : parts.join(' — ');
  }

  static bool isFilled(FieldDef f, Map<String, dynamic> v) {
    if (f.type == FieldType.siteContext) return v['latitude'] != null;
    final x = v[f.key];
    if (x == null) return false;
    if (x is String) return x.trim().isNotEmpty;
    if (x is List) return x.isNotEmpty;
    return true;
  }
}

/// Looks up a template by id (falls back to the basic form).
FormTemplate templateFor(String id) => switch (id) {
      'wastewater' => wastewaterTemplate,
      'feces' => fecesTemplate,
      _ => basicTemplate,
    };

/// Templates a user can base a new category on.
const templateChoices = {
  'wastewater': 'Wastewater-style (water observations)',
  'feces': 'Feces-style (species & bags)',
  'basic': 'Basic (site, photo, bags, notes)',
};

// ============================================================ shared fields

const _projectId = FieldDef('project_id', 'Project-ID', FieldType.text,
    required: true, hint: 'e.g. REDI-NET Phase IV');
const _projectCode =
    FieldDef('project_code', 'Associated project code', FieldType.text);
const _siteContext = FieldDef(
    'site_context', 'Location & weather', FieldType.siteContext);
const _startTime = FieldDef('start_time', 'Start of collection',
    FieldType.time, countsToCompletion: false);
const _barcodes = FieldDef('barcodes', 'Bag barcodes', FieldType.barcodes,
    hint: 'Optional. Scan each Whirl-Pak bag, type the code, or auto-generate.');

// ======================================================== wastewater (water)

const wastewaterTemplate = FormTemplate(
  id: 'wastewater',
  locations: ['L1 · Edge', 'L1 · 1 m', 'L2 · Edge', 'L2 · 1 m'],
  steps: [
    FormStepDef('Site & conditions', [
      FieldDef('location', 'Sampling location', FieldType.location,
          countsToCompletion: false),
      _projectId,
      _projectCode,
      _siteContext,
      _startTime,
      FieldDef('photo_water_body', 'Photo of water body', FieldType.photo),
    ], summaryKeys: [
      'location',
      'project_id',
      'air_temp',
    ]),
    FormStepDef('Surroundings', [
      FieldDef('precipitation_24h', 'Precipitation in the last 24 h',
          FieldType.segmented,
          options: [FieldOption('Yes'), FieldOption('No')]),
      FieldDef('contamination', 'Contamination sources present',
          FieldType.multi,
          exclusive: 'None',
          options: [
            FieldOption('Swimmers'),
            FieldOption('Fishing Gear'),
            FieldOption('Companion Animals'),
            FieldOption('Other'),
            FieldOption('None'),
          ]),
      FieldDef('permanence', 'Permanence of water body', FieldType.segmented,
          options: [FieldOption('Permanent'), FieldOption('Semi-permanent')]),
      FieldDef('surroundings', 'Surrounding characteristics', FieldType.multi,
          options: [
            FieldOption('Clean'),
            FieldOption('Animal Traces'),
            FieldOption('Signs of Human Presence'),
            FieldOption('Dirty (litter)'),
          ]),
    ], summaryKeys: [
      'permanence',
      'contamination',
      'surroundings',
    ]),
    FormStepDef('Water observations', [
      FieldDef('water_color', 'Water colour', FieldType.swatch, options: [
        FieldOption('Colorless', null, Color(0xFFFFFFFF)),
        FieldOption('Blue', null, Color(0xFF3B82F6)),
        FieldOption('Blue-green', null, Color(0xFF14B8A6)),
        FieldOption('Green', null, Color(0xFF22C55E)),
        FieldOption('Green-yellow', null, Color(0xFFA3C93A)),
        FieldOption('Yellow', null, Color(0xFFEAB308)),
        FieldOption('Brown', null, Color(0xFF92400E)),
      ]),
      FieldDef('water_coloration', 'Coloration', FieldType.segmented,
          options: [
            FieldOption('Colorless'),
            FieldOption('Slightly Colored', 'Slightly'),
            FieldOption('Very Colored', 'Very'),
          ]),
      FieldDef('water_clarity', 'Clarity', FieldType.segmented, options: [
        FieldOption('Clear'),
        FieldOption('Cloudy'),
        FieldOption('Murky'),
      ]),
      FieldDef('water_odor', 'Odour', FieldType.multi,
          exclusive: 'None',
          options: [
            FieldOption('None'),
            FieldOption('Sulfides'),
            FieldOption('Sewage'),
            FieldOption('Petroleum'),
            FieldOption('Mixed'),
            FieldOption('Other'),
          ]),
      FieldDef('observed_flow', 'Observed flow', FieldType.single, options: [
        FieldOption('NA'),
        FieldOption('Dry Waterbed'),
        FieldOption('No Obs Flow', 'No flow'),
        FieldOption('Isolated Pool'),
        FieldOption('Trickle'),
      ]),
    ], summaryKeys: [
      'water_color',
      'water_clarity',
      'water_odor',
      'observed_flow',
    ]),
    FormStepDef('Measurements', [
      FieldDef('depth_cm', 'Depth at sampling location', FieldType.number,
          unit: 'cm'),
      FieldDef('water_temp_c', 'Water temperature', FieldType.number,
          unit: '°C'),
      FieldDef('water_ph', 'Water pH', FieldType.number, hint: '0 – 14'),
    ], summaryKeys: [
      'depth_cm',
      'water_temp_c',
      'water_ph',
    ]),
    FormStepDef('Bags & barcodes', [_barcodes], summaryKeys: ['barcodes']),
  ],
);

// ============================================================ feces (field)

const fecesTemplate = FormTemplate(
  id: 'feces',
  steps: [
    FormStepDef('Site & conditions', [
      _projectId,
      _projectCode,
      _siteContext,
      _startTime,
      FieldDef('photo_site', 'Photo of sampling site', FieldType.photo),
    ], summaryKeys: [
      'project_id',
      'air_temp',
      'humidity',
    ]),
    FormStepDef('Sample', [
      FieldDef('species', 'Species', FieldType.single, options: [
        FieldOption('Cattle'),
        FieldOption('Avian - Domestic'),
        FieldOption('Avian - Wild'),
        FieldOption('Sheep'),
      ]),
      FieldDef('bags_collected', 'Number of bags collected', FieldType.counter),
      _barcodes,
    ], summaryKeys: [
      'species',
      'bags_collected',
      'barcodes',
    ]),
  ],
);

// ============================================== basic (user-added categories)

const basicTemplate = FormTemplate(
  id: 'basic',
  steps: [
    FormStepDef('Site & conditions', [
      _projectId,
      _projectCode,
      _siteContext,
      _startTime,
      FieldDef('photo_site', 'Photo of sampling site', FieldType.photo),
    ], summaryKeys: [
      'project_id',
      'air_temp',
    ]),
    FormStepDef('Sample', [
      FieldDef('sample_description', 'Sample description', FieldType.text),
      FieldDef('bags_collected', 'Number of bags collected', FieldType.counter),
      _barcodes,
    ], summaryKeys: [
      'sample_description',
      'bags_collected',
      'barcodes',
    ]),
  ],
);
