/// Plan data shared by the disk engine and the web preview. Pure Dart.
library;

class Move {
  Move({
    required this.src,
    required this.name,
    required this.category,
    required this.size,
    required this.destDir,
    required this.dest,
    this.renamed = false,
  });

  final String src;
  final String name;
  final String category;
  final int size;
  final String destDir;
  final String dest;
  final bool renamed;

  Map<String, dynamic> publicJson() => {
        'name': name,
        'category': category,
        'size': size,
        'final_name': baseNameOf(dest),
        'renamed': renamed,
        'source_dir': dirNameOf(src),
      };
}

class Plan {
  Plan(this.root, this.includeSubfolders);

  final String root;
  final bool includeSubfolders;
  final List<Move> moves = [];
  final List<Map<String, String>> skipped = [];
  final Map<String, int> skippedCounts = {};

  void skip(String path, String name, String reason) {
    skippedCounts[reason] = (skippedCounts[reason] ?? 0) + 1;
    if (skipped.length < 500) {
      skipped.add({'name': name, 'reason': reason, 'path': path});
    }
  }
}

String baseNameOf(String path) {
  final i = path.lastIndexOf(RegExp(r'[\\/]'));
  return i < 0 ? path : path.substring(i + 1);
}

String dirNameOf(String path) {
  final i = path.lastIndexOf(RegExp(r'[\\/]'));
  return i < 0 ? '' : path.substring(0, i);
}

Map<String, dynamic> summarize(Plan plan, {int itemLimit = 1000}) {
  final cats = <String, Map<String, dynamic>>{};
  var totalSize = 0;
  var renamed = 0;
  for (final m in plan.moves) {
    final c = cats.putIfAbsent(
        m.category, () => {'category': m.category, 'count': 0, 'size': 0});
    c['count'] = (c['count'] as int) + 1;
    c['size'] = (c['size'] as int) + m.size;
    totalSize += m.size;
    if (m.renamed) renamed++;
  }
  final categories = cats.values.toList()
    ..sort((a, b) {
      final byCount = (b['count'] as int).compareTo(a['count'] as int);
      if (byCount != 0) return byCount;
      return (a['category'] as String)
          .toLowerCase()
          .compareTo((b['category'] as String).toLowerCase());
    });
  return {
    'folder': plan.root,
    'include_subfolders': plan.includeSubfolders,
    'total_count': plan.moves.length,
    'total_size': totalSize,
    'renamed_count': renamed,
    'categories': categories,
    'items': plan.moves.take(itemLimit).map((m) => m.publicJson()).toList(),
    'items_truncated': plan.moves.length > itemLimit,
    'skipped_counts': Map<String, int>.of(plan.skippedCounts),
    'skipped': plan.skipped.take(200).toList(),
  };
}
