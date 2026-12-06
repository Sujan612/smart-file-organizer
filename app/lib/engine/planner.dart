/// Scan -> plan -> execute -> undo on a real file system (dart:io).
/// A port of backend/sfo/engine.py with the same rules:
///   * never overwrite, never delete
///   * every move is journaled so the run can be undone
///   * one bad file never stops the run
library;

import 'dart:io';
import 'dart:math' as math;

import 'engine_api.dart';
import 'plan_types.dart';
import 'rules.dart';

const int journalFlushEvery = 250;
const Set<String> skipDirNames = {
  'node_modules', '__pycache__', 'site-packages', 'venv', 'env',
};

typedef ProgressFn = void Function(int done, int total, String current);
typedef CancelFn = bool Function();
typedef Mover = Future<void> Function(String src, String dst);
typedef JournalFn = Future<void> Function(Map<String, dynamic> entry);

String get _sep => Platform.pathSeparator;

String joinPath(String a, String b) =>
    (a.endsWith('/') || a.endsWith(_sep)) ? '$a$b' : '$a$_sep$b';

/// Normalize for comparisons on case-insensitive file systems.
String foldPath(String p) =>
    (Platform.isWindows || Platform.isMacOS || Platform.isIOS) ? p.toLowerCase() : p;

Future<bool> pathExists(String p) async =>
    await FileSystemEntity.type(p, followLinks: false) != FileSystemEntityType.notFound;

// --------------------------------------------------------------------------- //
// Folder safety
// --------------------------------------------------------------------------- //
const List<String> _protectedTrees = [
  '/bin', '/sbin', '/usr', '/etc', '/lib', '/lib64', '/boot', '/dev', '/proc',
  '/sys', '/system', '/vendor', '/apex', '/System', '/Library', '/Applications',
];
const List<String> _protectedExact = [
  '/var', '/home', '/Users', '/opt', '/tmp', '/root', '/mnt', '/media',
  '/data', '/storage', '/storage/emulated', '/storage/emulated/0', '/sdcard',
];

Future<String> validateRoot(Object? path) async {
  if (path is! String || path.trim().isEmpty) {
    throw BackendException('invalid_folder', 'Choose a folder first.');
  }
  var root = path.trim();
  if (root.length > 1 && root.startsWith('"') && root.endsWith('"')) {
    root = root.substring(1, root.length - 1).trim();
  }
  root = Directory(root).absolute.path;
  while (root.length > 1 && (root.endsWith('/') || root.endsWith('\\'))) {
    final trimmed = root.substring(0, root.length - 1);
    if (RegExp(r'^[A-Za-z]:$').hasMatch(trimmed)) break; // keep "C:\"
    root = trimmed;
  }
  final type = await FileSystemEntity.type(root);
  if (type == FileSystemEntityType.notFound) {
    throw BackendException('folder_not_found', 'This folder does not exist: $root');
  }
  if (type != FileSystemEntityType.directory) {
    throw BackendException('not_a_folder', 'That path is a file, not a folder.');
  }
  if (root == '/' || RegExp(r'^[A-Za-z]:[\\/]?$').hasMatch(root)) {
    throw BackendException('protected_folder',
        "A whole drive can't be organized. Pick a folder inside it.");
  }
  final folded = foldPath(root);
  final blocked = _protectedExact.map(foldPath).contains(folded) ||
      _protectedTrees
          .map(foldPath)
          .any((t) => folded == t || folded.startsWith('$t/'));
  if (blocked) {
    throw BackendException('protected_folder', "System folders can't be organized.");
  }
  try {
    await Directory(root).list().isEmpty; // proves the folder is readable
  } on FileSystemException {
    throw BackendException(
        'no_permission', "You don't have permission to change this folder.");
  }
  return root;
}

// --------------------------------------------------------------------------- //
// Planning
// --------------------------------------------------------------------------- //
Future<(String, bool)> _uniqueDest(
  String destDir, String name, String stem, String ext, Set<String> taken,
) async {
  var candidate = name;
  var n = 0;
  while (taken.contains(foldPath(joinPath(destDir, candidate))) ||
      await pathExists(joinPath(destDir, candidate))) {
    n++;
    if (n > 100000) {
      throw BackendException('too_many_duplicates', 'Too many files named like $name.');
    }
    candidate = '$stem ($n)$ext';
  }
  return (joinPath(destDir, candidate), n > 0);
}

Future<Plan> buildPlan(
  String root,
  RuleSet rules, {
  required bool includeSubfolders,
  bool ignoreHidden = true,
  CancelFn? shouldCancel,
}) async {
  final plan = Plan(root, includeSubfolders);
  final taken = <String>{};
  final blockedCache = <String, bool>{};
  final stack = <String>[root];

  while (stack.isNotEmpty) {
    if (shouldCancel != null && shouldCancel()) {
      throw BackendException('cancelled', 'Cancelled.');
    }
    final current = stack.removeLast();
    List<FileSystemEntity> entries;
    try {
      entries = await Directory(current).list(followLinks: false).toList();
    } on FileSystemException {
      plan.skip(current, baseNameOf(current), 'unreadable');
      continue;
    }
    entries.sort((a, b) => baseNameOf(a.path)
        .toLowerCase()
        .compareTo(baseNameOf(b.path).toLowerCase()));

    final subdirs = <String>[];
    for (final entity in entries) {
      final name = baseNameOf(entity.path);
      if (entity is Link) {
        plan.skip(entity.path, name, 'symlink');
        continue;
      }
      if (entity is Directory) {
        if (!includeSubfolders) continue;
        if (name.startsWith('.') || skipDirNames.contains(name.toLowerCase())) continue;
        if (current == root && rules.categoryNamesLower.contains(name.toLowerCase())) {
          continue; // already-organized folder
        }
        subdirs.add(entity.path);
        continue;
      }
      if (entity is! File) continue;

      int size;
      try {
        size = await entity.length();
      } on FileSystemException {
        plan.skip(entity.path, name, 'unreadable');
        continue;
      }

      final cls = rules.classify(name);
      if (cls.ignoredReason != null) {
        plan.skip(entity.path, name, cls.ignoredReason!);
        continue;
      }
      if (ignoreHidden && name.startsWith('.')) {
        plan.skip(entity.path, name, 'hidden');
        continue;
      }
      final category = cls.category ?? rules.categoryForUnknown();
      if (category == null) {
        plan.skip(entity.path, name, 'unknown_type');
        continue;
      }

      final destDir = joinPath(root, category);
      if (!blockedCache.containsKey(destDir)) {
        final t = await FileSystemEntity.type(destDir, followLinks: false);
        blockedCache[destDir] =
            t != FileSystemEntityType.notFound && t != FileSystemEntityType.directory;
      }
      if (blockedCache[destDir]!) {
        plan.skip(entity.path, name, 'blocked');
        continue;
      }

      final (dest, renamed) = await _uniqueDest(destDir, name, cls.stem, cls.ext, taken);
      taken.add(foldPath(dest));
      plan.moves.add(Move(
        src: entity.path,
        name: name,
        category: category,
        size: size,
        destDir: destDir,
        dest: dest,
        renamed: renamed,
      ));
    }
    stack.addAll(subdirs.reversed); // keep alphabetical order
  }
  return plan;
}

// --------------------------------------------------------------------------- //
// Moving
// --------------------------------------------------------------------------- //
/// Rename, falling back to copy + verify + delete (needed across volumes).
Future<void> moveFile(String src, String dst) async {
  try {
    await File(src).rename(dst);
    return;
  } on FileSystemException {
    // maybe a cross-device move; try copying below
  }
  await File(src).copy(dst);
  if (await File(dst).length() != await File(src).length()) {
    try {
      await File(dst).delete();
    } on FileSystemException {
      // best effort
    }
    throw FileSystemException('The copy could not be verified', dst);
  }
  await File(src).delete();
}

String explain(Object e) {
  if (e is BackendException) return e.message;
  if (e is FileSystemException) {
    final code = e.osError?.errorCode;
    if (code == 13 || code == 1 || code == 5 || code == 32) {
      return 'Permission denied, or the file is open in another program.';
    }
    if (code == 2 || code == 3) return 'The file is no longer there.';
    if (code == 28 || code == 112) return 'Not enough free disk space.';
    if (e.message.isNotEmpty) return e.message;
  }
  if (e is StateError) return e.message;
  return e.toString();
}

String _newId() {
  final r = math.Random.secure();
  return List.generate(12, (_) => r.nextInt(16).toRadixString(16)).join();
}

String _now() {
  final iso = DateTime.now().toUtc().toIso8601String();
  return iso.replaceFirst(RegExp(r'\.\d+Z$'), '+00:00');
}

String nowStamp() => _now();

// --------------------------------------------------------------------------- //
// Execute
// --------------------------------------------------------------------------- //
Future<Map<String, dynamic>> executePlan(
  Plan plan,
  JournalFn journal, {
  ProgressFn? progress,
  CancelFn? shouldCancel,
  Mover mover = moveFile,
}) async {
  final entry = <String, dynamic>{
    'id': _newId(),
    'created_at': _now(),
    'folder': plan.root,
    'include_subfolders': plan.includeSubfolders,
    'moved': 0,
    'failed': 0,
    'skipped': plan.skippedCounts.values.fold<int>(0, (a, b) => a + b),
    'bytes': 0,
    'cancelled': false,
    'undone': false,
    'created_dirs': <String>[],
    'moves': <Map<String, String>>[],
  };
  final errors = <Map<String, String>>[];
  final doneDirs = <String>{};
  final taken = <String>{};
  final total = plan.moves.length;
  var sinceFlush = 0;
  final moves = entry['moves'] as List<Map<String, String>>;
  final createdDirs = entry['created_dirs'] as List<String>;

  try {
    for (var i = 0; i < total; i++) {
      final mv = plan.moves[i];
      if (shouldCancel != null && shouldCancel()) {
        entry['cancelled'] = true;
        break;
      }
      progress?.call(i, total, mv.name);
      try {
        if (!doneDirs.contains(mv.destDir)) {
          if (!await Directory(mv.destDir).exists()) {
            await Directory(mv.destDir).create(recursive: true);
            createdDirs.add(mv.destDir);
          }
          doneDirs.add(mv.destDir);
        }
        var dest = mv.dest;
        if (await pathExists(dest) || taken.contains(foldPath(dest))) {
          final (stem, ext) = splitName(baseNameOf(dest)); // appeared since planning
          dest = (await _uniqueDest(mv.destDir, baseNameOf(dest), stem, ext, taken)).$1;
        }
        if (!await pathExists(mv.src)) {
          throw FileSystemException('file disappeared before it could be moved', mv.src);
        }
        await mover(mv.src, dest);
        taken.add(foldPath(dest));
        moves.add({'src': mv.src, 'dst': dest});
        entry['moved'] = (entry['moved'] as int) + 1;
        entry['bytes'] = (entry['bytes'] as int) + mv.size;
        sinceFlush++;
      } catch (e) {
        entry['failed'] = (entry['failed'] as int) + 1;
        errors.add({'name': mv.name, 'error': _explainMissing(e)});
      }
      if (sinceFlush >= journalFlushEvery) {
        await journal(entry);
        sinceFlush = 0;
      }
    }
    progress?.call(
        entry['cancelled'] == true
            ? (entry['moved'] as int) + (entry['failed'] as int)
            : total,
        total,
        '');
  } finally {
    if (moves.isNotEmpty) await journal(entry); // survives a crash right here
  }
  return {
    'entry': entry,
    'errors': errors.take(200).toList(),
    'error_count': errors.length,
  };
}

String _explainMissing(Object e) {
  if (e is FileSystemException && e.message.contains('disappeared')) {
    return 'The file is no longer there.';
  }
  return explain(e);
}

// --------------------------------------------------------------------------- //
// Undo
// --------------------------------------------------------------------------- //
Future<Map<String, dynamic>> undoEntry(
  Map<String, dynamic> entry, {
  ProgressFn? progress,
  CancelFn? shouldCancel,
  Mover mover = moveFile,
}) async {
  if (entry['undone'] == true) {
    throw BackendException('already_undone', 'This run was already undone.');
  }
  final moves = (entry['moves'] as List? ?? [])
      .map((m) => Map<String, String>.from(m as Map))
      .toList();
  var restored = 0, missing = 0, failed = 0;
  final errors = <Map<String, String>>[];
  final remaining = <Map<String, String>>[];
  final total = moves.length;

  for (var i = 0; i < total; i++) {
    final mv = moves[total - 1 - i]; // newest first
    if (shouldCancel != null && shouldCancel()) {
      remaining.add(mv);
      for (var j = total - i - 2; j >= 0; j--) {
        remaining.add(moves[j]);
      }
      break;
    }
    final src = mv['src']!, dst = mv['dst']!;
    progress?.call(i, total, baseNameOf(dst));
    try {
      if (!await pathExists(dst)) {
        missing++;
        continue;
      }
      var target = src;
      if (await pathExists(target)) {
        // original spot is taken: don't overwrite
        final (stem, ext) = splitName(baseNameOf(src));
        final dir = dirNameOf(src);
        var n = 1;
        while (await pathExists(joinPath(dir, '$stem (restored $n)$ext'))) {
          n++;
        }
        target = joinPath(dir, '$stem (restored $n)$ext');
      }
      await Directory(dirNameOf(target)).create(recursive: true);
      await mover(dst, target);
      restored++;
    } catch (e) {
      failed++;
      remaining.add(mv);
      errors.add({'name': baseNameOf(dst), 'error': explain(e)});
    }
  }

  for (final d in ((entry['created_dirs'] as List? ?? []).reversed)) {
    try {
      await Directory(d as String).delete(); // only succeeds when empty
    } on FileSystemException {
      // not empty: leave it
    }
  }

  progress?.call(total, total, '');
  return {
    'restored': restored,
    'missing': missing,
    'failed': failed,
    'errors': errors.take(200).toList(),
    'complete': remaining.isEmpty,
    'remaining_moves': remaining.reversed.toList(),
  };
}
