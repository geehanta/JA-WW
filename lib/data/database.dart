// ---------------------------------------------------------------------------
// database.dart
//
// Local, on-device storage using Drift (type-safe SQLite).
// The phone is always the primary copy in the field; the server is a backup
// that records are pushed to by the SyncService.
//
// After editing this file, regenerate the companion code with:
//   dart run build_runner build --delete-conflicting-outputs
// ---------------------------------------------------------------------------
import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

part 'database.g.dart';

/// Allowed values for [Records.status].
class RecordStatus {
  /// Saved part-way; never synced until the user completes and saves it.
  static const draft = 'draft';

  /// Saved on the device and waiting for the next sync.
  static const pending = 'pending';

  /// Confirmed received by the server.
  static const synced = 'synced';

  /// Last sync attempt failed; it will be retried automatically.
  static const failed = 'failed';

  /// Statuses that the SyncService should send.
  static const toSync = [pending, failed];
}

/// A sampling category such as "Wastewater Sampling".
/// [template] picks which form definition (see forms/templates.dart) to use.
@DataClassName('SamplingCategory')
class Categories extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();

  /// Key mapped to an icon in widgets/common.dart (`categoryIcon`).
  TextColumn get iconKey => text().withDefault(const Constant('science'))();

  /// Form template id: 'wastewater', 'feces' or 'basic'.
  TextColumn get template => text()();

  /// Built-in categories cannot be deleted.
  BoolColumn get builtIn => boolean().withDefault(const Constant(false))();

  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}

/// One saved form (one sample / sampling location).
/// Answers are stored as JSON in [dataJson] so new fields never need a
/// database migration; frequently queried values get their own columns.
@DataClassName('SampleRecord')
class Records extends Table {
  /// UUID generated on the device, so records from many phones never clash.
  TextColumn get id => text()();
  TextColumn get categoryId => text()();

  /// Human-readable label shown in lists, e.g. "L1 · Edge — 3 Dec 13:09".
  TextColumn get title => text()();

  /// All form answers as a JSON object (field key -> value).
  TextColumn get dataJson => text()();

  /// One of the [RecordStatus] values.
  TextColumn get status => text()();

  /// 0-100, how many fields have been filled in.
  IntColumn get completion => integer().withDefault(const Constant(0))();

  RealColumn get latitude => real().nullable()();
  RealColumn get longitude => real().nullable()();

  /// Username of the collector (Personnel ID).
  TextColumn get collectedBy => text()();

  /// Last sync error message, if any.
  TextColumn get syncError => text().nullable()();

  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  DateTimeColumn get syncedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

@DriftDatabase(tables: [Categories, Records])
class AppDatabase extends _$AppDatabase {
  /// Opens (or creates) `ja_ww.sqlite` in the app's private storage.
  AppDatabase() : super(driftDatabase(name: 'ja_ww'));

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await m.createAll();
          await _seedCategories();
        },
      );

  /// Inserts the two built-in study categories on first launch.
  Future<void> _seedCategories() async {
    await batch((b) {
      b.insertAll(categories, [
        CategoriesCompanion.insert(
          id: 'wastewater',
          name: 'Wastewater Sampling',
          template: 'wastewater',
          iconKey: const Value('drop'),
          builtIn: const Value(true),
        ),
        CategoriesCompanion.insert(
          id: 'feces',
          name: 'Feces Field Sampling',
          template: 'feces',
          iconKey: const Value('paw'),
          builtIn: const Value(true),
        ),
      ]);
    });
  }

  // ---------------------------------------------------------------- categories

  /// Live list of categories, oldest first (built-ins stay on top).
  Stream<List<SamplingCategory>> watchCategories() =>
      (select(categories)..orderBy([(c) => OrderingTerm.asc(c.createdAt)]))
          .watch();

  Future<SamplingCategory?> categoryById(String id) =>
      (select(categories)..where((c) => c.id.equals(id))).getSingleOrNull();

  Future<void> addCategory(CategoriesCompanion c) =>
      into(categories).insert(c);

  Future<void> deleteCategory(String id) async {
    await (delete(records)..where((r) => r.categoryId.equals(id))).go();
    await (delete(categories)..where((c) => c.id.equals(id))).go();
  }

  // ------------------------------------------------------------------ records

  /// Live list of records, newest first, optionally filtered.
  Stream<List<SampleRecord>> watchRecords({
    List<String>? statuses,
    String? categoryId,
    String? collectedBy, // only records saved by this username
  }) {
    final q = select(records)
      ..orderBy([(r) => OrderingTerm.desc(r.updatedAt)]);
    if (statuses != null) q.where((r) => r.status.isIn(statuses));
    if (categoryId != null) q.where((r) => r.categoryId.equals(categoryId));
    if (collectedBy != null) q.where((r) => r.collectedBy.equals(collectedBy));
    return q.watch();
  }

  /// Insert a new record or overwrite an existing one with the same id.
  Future<void> upsertRecord(RecordsCompanion r) =>
      into(records).insertOnConflictUpdate(r);

  /// Records waiting to be sent to the server.
  Future<List<SampleRecord>> recordsToSync() => (select(records)
        ..where((r) => r.status.isIn(RecordStatus.toSync))
        ..orderBy([(r) => OrderingTerm.asc(r.createdAt)]))
      .get();

  Future<void> markSynced(String id) =>
      (update(records)..where((r) => r.id.equals(id))).write(
        RecordsCompanion(
          status: const Value(RecordStatus.synced),
          syncedAt: Value(DateTime.now()),
          syncError: const Value(null),
        ),
      );

  Future<void> markFailed(String id, String error) =>
      (update(records)..where((r) => r.id.equals(id))).write(
        RecordsCompanion(
          status: const Value(RecordStatus.failed),
          syncError: Value(error),
        ),
      );

  Future<void> deleteRecord(String id) =>
      (delete(records)..where((r) => r.id.equals(id))).go();
}
