/// Dart mirrors of the JSON the Python engine sends. Parsing is defensive:
/// a missing or odd field falls back to a safe default instead of crashing.

int _int(Object? v) => v is num ? v.toInt() : 0;
String _str(Object? v) => v is String ? v : '';
bool _bool(Object? v, [bool fallback = false]) => v is bool ? v : fallback;
List<Map<String, dynamic>> _maps(Object? v) => v is List
    ? v.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList()
    : <Map<String, dynamic>>[];

class AppConfig {
  const AppConfig({
    required this.includeSubfolders,
    required this.ignoreHidden,
    required this.unknownHandling,
    required this.ignoredExtensions,
    required this.customRules,
    required this.theme,
    required this.lastFolder,
  });

  factory AppConfig.defaults() => const AppConfig(
        includeSubfolders: false,
        ignoreHidden: true,
        unknownHandling: 'others',
        ignoredExtensions: [],
        customRules: {},
        theme: 'system',
        lastFolder: '',
      );

  factory AppConfig.fromJson(Map<String, dynamic> json) => AppConfig(
        includeSubfolders: _bool(json['include_subfolders']),
        ignoreHidden: _bool(json['ignore_hidden'], true),
        unknownHandling: _str(json['unknown_handling']).isEmpty
            ? 'others'
            : _str(json['unknown_handling']),
        ignoredExtensions: json['ignored_extensions'] is List
            ? (json['ignored_extensions'] as List).whereType<String>().toList()
            : <String>[],
        customRules: json['custom_rules'] is Map
            ? (json['custom_rules'] as Map)
                .map((k, v) => MapEntry(k.toString(), v.toString()))
            : <String, String>{},
        theme: _str(json['theme']).isEmpty ? 'system' : _str(json['theme']),
        lastFolder: _str(json['last_folder']),
      );

  final bool includeSubfolders;
  final bool ignoreHidden;
  final String unknownHandling; // 'others' | 'skip'
  final List<String> ignoredExtensions;
  final Map<String, String> customRules;
  final String theme; // 'system' | 'light' | 'dark'
  final String lastFolder;
}

class PlanItem {
  const PlanItem({
    required this.name,
    required this.category,
    required this.size,
    required this.finalName,
    required this.renamed,
  });

  factory PlanItem.fromJson(Map<String, dynamic> j) => PlanItem(
        name: _str(j['name']),
        category: _str(j['category']),
        size: _int(j['size']),
        finalName: _str(j['final_name']),
        renamed: _bool(j['renamed']),
      );

  final String name;
  final String category;
  final int size;
  final String finalName;
  final bool renamed;
}

class CategoryStat {
  const CategoryStat(
      {required this.category, required this.count, required this.size});

  factory CategoryStat.fromJson(Map<String, dynamic> j) => CategoryStat(
      category: _str(j['category']),
      count: _int(j['count']),
      size: _int(j['size']));

  final String category;
  final int count;
  final int size;
}

class Analysis {
  const Analysis({
    required this.folder,
    required this.totalCount,
    required this.totalSize,
    required this.renamedCount,
    required this.categories,
    required this.items,
    required this.itemsTruncated,
    required this.skippedCounts,
  });

  factory Analysis.fromJson(Map<String, dynamic> j) => Analysis(
        folder: _str(j['folder']),
        totalCount: _int(j['total_count']),
        totalSize: _int(j['total_size']),
        renamedCount: _int(j['renamed_count']),
        categories:
            _maps(j['categories']).map(CategoryStat.fromJson).toList(),
        items: _maps(j['items']).map(PlanItem.fromJson).toList(),
        itemsTruncated: _bool(j['items_truncated']),
        skippedCounts: j['skipped_counts'] is Map
            ? (j['skipped_counts'] as Map)
                .map((k, v) => MapEntry(k.toString(), _int(v)))
            : <String, int>{},
      );

  final String folder;
  final int totalCount;
  final int totalSize;
  final int renamedCount;
  final List<CategoryStat> categories;
  final List<PlanItem> items;
  final bool itemsTruncated;
  final Map<String, int> skippedCounts;

  int get skippedTotal => skippedCounts.values.fold(0, (a, b) => a + b);
}

class FileError {
  const FileError({required this.name, required this.error});
  factory FileError.fromJson(Map<String, dynamic> j) =>
      FileError(name: _str(j['name']), error: _str(j['error']));
  final String name;
  final String error;
}

class OrganizeResult {
  const OrganizeResult({
    required this.id,
    required this.folder,
    required this.moved,
    required this.failed,
    required this.skipped,
    required this.bytes,
    required this.cancelled,
    required this.errors,
    required this.canUndo,
  });

  factory OrganizeResult.fromJson(Map<String, dynamic> j) => OrganizeResult(
        id: _str(j['id']),
        folder: _str(j['folder']),
        moved: _int(j['moved']),
        failed: _int(j['failed']),
        skipped: _int(j['skipped']),
        bytes: _int(j['bytes']),
        cancelled: _bool(j['cancelled']),
        errors: _maps(j['errors']).map(FileError.fromJson).toList(),
        canUndo: _bool(j['can_undo']),
      );

  final String id;
  final String folder;
  final int moved;
  final int failed;
  final int skipped;
  final int bytes;
  final bool cancelled;
  final List<FileError> errors;
  final bool canUndo;
}

class UndoResult {
  const UndoResult(
      {required this.restored,
      required this.missing,
      required this.failed,
      required this.complete});
  factory UndoResult.fromJson(Map<String, dynamic> j) => UndoResult(
        restored: _int(j['restored']),
        missing: _int(j['missing']),
        failed: _int(j['failed']),
        complete: _bool(j['complete']),
      );
  final int restored;
  final int missing;
  final int failed;
  final bool complete;
}

class HistoryEntry {
  const HistoryEntry({
    required this.id,
    required this.createdAt,
    required this.folder,
    required this.moved,
    required this.failed,
    required this.bytes,
    required this.cancelled,
    required this.undone,
    required this.moveCount,
  });

  factory HistoryEntry.fromJson(Map<String, dynamic> j) => HistoryEntry(
        id: _str(j['id']),
        createdAt: _str(j['created_at']),
        folder: _str(j['folder']),
        moved: _int(j['moved']),
        failed: _int(j['failed']),
        bytes: _int(j['bytes']),
        cancelled: _bool(j['cancelled']),
        undone: _bool(j['undone']),
        moveCount: _int(j['move_count']),
      );

  final String id;
  final String createdAt;
  final String folder;
  final int moved;
  final int failed;
  final int bytes;
  final bool cancelled;
  final bool undone;
  final int moveCount; // moves still restorable

  bool get canUndo => !undone && moveCount > 0;
}

class QuickFolder {
  const QuickFolder({required this.label, required this.path});
  factory QuickFolder.fromJson(Map<String, dynamic> j) =>
      QuickFolder(label: _str(j['label']), path: _str(j['path']));
  final String label;
  final String path;
}

class Progress {
  const Progress(
      {required this.phase,
      required this.done,
      required this.total,
      required this.current});
  factory Progress.fromJson(Map<String, dynamic> j) => Progress(
        phase: _str(j['phase']),
        done: _int(j['done']),
        total: _int(j['total']),
        current: _str(j['current']),
      );
  final String phase;
  final int done;
  final int total;
  final String current;

  double? get fraction => total > 0 ? (done / total).clamp(0.0, 1.0) : null;
}
