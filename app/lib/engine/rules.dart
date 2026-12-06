/// Extension parsing and file classification. Pure Dart, a port of backend/sfo/rules.py.
library;

import 'dart:math' as math;

const int maxSuffixParts = 3; // ".tar.gz" has 2 parts; we look at up to 3
const String othersCategory = 'Others';

const List<String> defaultIgnoredExtensions = [
  '.crdownload', '.part', '.partial', '.tmp', '.temp',
  '.download', '.opdownload', '.!ut', '.aria2',
];

/// Files that belong to the OS / file manager. Never touched.
const Set<String> systemFileNames = {
  'desktop.ini', 'thumbs.db', 'ehthumbs.db', '.ds_store',
};

const Set<String> _invalidNameChars = {
  '<', '>', ':', '"', '/', '\\', '|', '?', '*',
};

final Set<String> _reservedWindowsNames = {
  'con', 'prn', 'aux', 'nul',
  for (var i = 1; i <= 9; i++) 'com$i',
  for (var i = 1; i <= 9; i++) 'lpt$i',
};

final RegExp _whitespace = RegExp(r'\s');

/// Raised when a user-supplied rule or setting is invalid.
class RuleError implements Exception {
  RuleError(this.message);
  final String message;
  @override
  String toString() => message;
}

String validateCategoryName(Object? name) {
  if (name is! String) throw RuleError('Category name must be text.');
  final n = name.trim();
  if (n.isEmpty) throw RuleError('Category name cannot be empty.');
  if (n.runes.length > 64) {
    throw RuleError('Category name is too long (max 64 characters).');
  }
  if (n == '.' || n == '..') {
    throw RuleError("Category name cannot be '.' or '..'.");
  }
  for (final r in n.runes) {
    if (r < 32 || _invalidNameChars.contains(String.fromCharCode(r))) {
      throw RuleError('Category name cannot contain any of < > : " / \\ | ? *');
    }
  }
  if (n.endsWith('.') || n.endsWith(' ')) {
    throw RuleError('Category name cannot end with a dot or space.');
  }
  if (_reservedWindowsNames.contains(n.split('.').first.toLowerCase())) {
    throw RuleError("'$n' is a reserved name on Windows.");
  }
  return n;
}

/// 'JPG' or '.JPG' -> '.jpg'. Throws RuleError for anything unusable.
String normalizeExtension(Object? ext) {
  if (ext is! String) throw RuleError('Extension must be text.');
  var e = ext.trim().toLowerCase();
  if (e.isEmpty) throw RuleError('Extension cannot be empty.');
  if (!e.startsWith('.')) e = '.$e';
  if (e.runes.length > 32) throw RuleError('Extension is too long.');
  final body = e.substring(1);
  for (final r in body.runes) {
    final ch = String.fromCharCode(r);
    if (r < 32 || _whitespace.hasMatch(ch) || _invalidNameChars.contains(ch)) {
      throw RuleError("'$e' is not a valid extension.");
    }
  }
  final parts = body.split('.');
  if (parts.any((p) => p.isEmpty) || parts.length > maxSuffixParts) {
    throw RuleError("'$e' is not a valid extension.");
  }
  return e;
}

class Suffix {
  const Suffix(this.key, this.ext, this.stem);
  final String key; // lowercase, for lookups
  final String ext; // original case
  final String stem;
}

/// All possible extensions of [filename], longest first.
///
///   "backup.tar.gz" -> [.tar.gz (stem backup), .gz (stem backup.tar)]
///   ".gitignore"    -> []
List<Suffix> candidateSuffixes(String filename) {
  var lead = 0;
  while (lead < filename.length && filename[lead] == '.') {
    lead++;
  }
  final body = filename.substring(lead);
  if (body.isEmpty || body.endsWith('.') || !body.contains('.')) return [];
  final parts = body.split('.');
  final out = <Suffix>[];
  final maxK = math.min(parts.length - 1, maxSuffixParts);
  for (var k = maxK; k >= 1; k--) {
    final extParts = parts.sublist(parts.length - k);
    if (extParts.any((p) => p.isEmpty)) continue;
    final extLen =
        1 + extParts.fold<int>(0, (a, p) => a + p.length) + (k - 1);
    final ext = filename.substring(filename.length - extLen);
    final stem = filename.substring(0, filename.length - extLen);
    if (stem.isNotEmpty) out.add(Suffix(ext.toLowerCase(), ext, stem));
  }
  return out;
}

/// (stem, ext) used when a " (1)" suffix has to be inserted.
(String, String) splitName(String filename) {
  final c = candidateSuffixes(filename);
  if (c.isEmpty) return (filename, '');
  final last = c.last;
  return (last.stem, last.ext);
}

class Classification {
  const Classification(this.category, this.stem, this.ext, this.ignoredReason);
  final String? category; // null -> unknown type
  final String stem;
  final String ext; // original-case extension ('' if none)
  final String? ignoredReason; // null, 'system_file' or 'ignored_type'
}

class RuleSet {
  RuleSet(
    Map<String, String> defaults, {
    Map<String, String> custom = const {},
    Iterable<String> ignored = const [],
    this.unknownHandling = 'others',
  }) {
    final canonical = <String, String>{}; // lowercase category -> spelling
    String canon(String cat) => canonical.putIfAbsent(cat.toLowerCase(), () => cat);

    map = {};
    defaults.forEach((ext, cat) => map[ext] = canon(cat));
    custom.forEach((ext, cat) {
      map[normalizeExtension(ext)] = canon(validateCategoryName(cat));
    });
    canon(othersCategory);
    this.ignored = ignored.map(normalizeExtension).toSet();
    categoryNamesLower = canonical.values.map((c) => c.toLowerCase()).toSet();
    others = canonical[othersCategory.toLowerCase()]!;
  }

  final String unknownHandling;
  late final Map<String, String> map;
  late final Set<String> ignored;
  late final Set<String> categoryNamesLower;
  late final String others;

  Classification classify(String filename) {
    if (systemFileNames.contains(filename.toLowerCase())) {
      return Classification(null, filename, '', 'system_file');
    }
    final cands = candidateSuffixes(filename);
    for (final c in cands) {
      if (ignored.contains(c.key)) {
        return Classification(null, filename, '', 'ignored_type');
      }
    }
    for (final c in cands) {
      final cat = map[c.key]; // longest match first
      if (cat != null) return Classification(cat, c.stem, c.ext, null);
    }
    if (cands.isNotEmpty) {
      final last = cands.last;
      return Classification(null, last.stem, last.ext, null);
    }
    return Classification(null, filename, '', null);
  }

  String? categoryForUnknown() => unknownHandling == 'others' ? others : null;

  Map<String, List<String>> grouped() {
    final groups = <String, List<String>>{};
    map.forEach((ext, cat) => groups.putIfAbsent(cat, () => []).add(ext));
    final keys = groups.keys.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return {
      for (final k in keys) k: (groups[k]!..sort()),
    };
  }
}
