// Self-test for the Dart engine (no packages needed):  dart run tool/engine_check.dart
import 'dart:convert';
import 'dart:io';

import '../lib/engine/config.dart';
import '../lib/engine/dart_engine.dart';
import '../lib/engine/default_categories.dart';
import '../lib/engine/engine_api.dart';
import '../lib/engine/planner.dart';
import '../lib/engine/preview_engine.dart';
import '../lib/engine/rules.dart';
import '../lib/engine/store.dart';

int passed = 0, failed = 0;

void check(String name, bool ok, [Object? detail]) {
  if (ok) {
    passed++;
  } else {
    failed++;
    stdout.writeln('FAIL $name ${detail ?? ''}');
  }
}

Future<void> throwsCode(String name, Future<void> Function() f, String code) async {
  try {
    await f();
    check(name, false, 'did not throw');
  } on BackendException catch (e) {
    check(name, e.code == code, 'got ${e.code}');
  }
}

RuleSet rules({Map<String, String> custom = const {}, String unknown = 'others'}) => RuleSet(
    defaultCategoryMap,
    custom: custom,
    ignored: defaultIgnoredExtensions,
    unknownHandling: unknown);

Future<Directory> temp() => Directory.systemTemp.createTemp('sfo_check_');

Future<void> touch(Directory root, String rel, [String? content]) async {
  final f = File('${root.path}/$rel');
  await f.parent.create(recursive: true);
  await f.writeAsString(content ?? rel);
}

Future<List<String>> files(Directory root) async => (await root
        .list(recursive: true)
        .where((e) => e is File)
        .map((e) => e.path.substring(root.path.length + 1))
        .toList())
    ..sort();

Future<void> main() async {
  // ---- classification (same cases as the Python tests) ----
  final rs = rules();
  var c = rs.classify('forge-ai-chat.tar.gz');
  check('tar.gz', c.category == 'Archives' && c.stem == 'forge-ai-chat' && c.ext == '.tar.gz');
  c = rs.classify('PHOTO.JPG');
  check('upper', c.category == 'Images' && c.ext == '.JPG');
  check('dots', rs.classify('my.report.v2.final.pdf').category == 'Documents');
  check('version', rs.classify('release-1.5').category == null);
  for (final n in ['.gitignore', '.bashrc', 'Makefile', 'README', '..hidden', 'name.']) {
    check('noext $n', rs.classify(n).category == null && rs.classify(n).ext == '');
  }
  check('a..txt', rs.classify('a..txt').stem == 'a.');
  check('nepali', rs.classify('नेपाली फाइल.pdf').category == 'Documents');
  check('ignored', rs.classify('m.mp4.crdownload').ignoredReason == 'ignored_type');
  check('system', rs.classify('Thumbs.db').ignoredReason == 'system_file');
  check('longest', rules(custom: {'.gz': 'Gzip'}).classify('x.tar.gz').category == 'Archives');
  check('custom canon', rules(custom: {'.abc': 'images'}).classify('a.abc').category == 'Images');
  for (final bad in ['', '  ', 'a/b', 'a\\b', '..', '.', 'con', 'NUL.txt', 'x' * 65, 'bad:', 'trail.', 'q?']) {
    try {
      validateCategoryName(bad);
      check('bad category "$bad"', false);
    } on RuleError {
      check('bad category', true);
    }
  }
  for (final bad in ['', '.', 'a b', 'a/b', '..x', 'x..', '.a.b.c.d']) {
    try {
      normalizeExtension(bad);
      check('bad ext "$bad"', false);
    } on RuleError {
      check('bad ext', true);
    }
  }
  check('normalize', normalizeExtension(' .Tar.GZ ') == '.tar.gz' && normalizeExtension('JPG') == '.jpg');

  // ---- run + failures ----
  var root = await temp();
  for (final n in ['a.jpg', 'b.jpg', 'c.jpg']) {
    await touch(root, n);
  }
  var plan = await buildPlan(root.path, rs, includeSubfolders: false);
  final saved = <int>[];
  var res = await executePlan(plan, (e) async => saved.add((e['moves'] as List).length),
      mover: (s, d) async {
    if (s.endsWith('b.jpg')) throw const FileSystemException('locked', '', OSError('denied', 13));
    await moveFile(s, d);
  });
  var entry = res['entry'] as Map<String, dynamic>;
  check('failing file continues', entry['moved'] == 2 && entry['failed'] == 1, entry);
  check('failure explained', ((res['errors'] as List).first as Map)['error'].toString().contains('Permission denied'));
  check('failed file stays', await File('${root.path}/b.jpg').exists());
  check('journal written', saved.isNotEmpty);

  // file vanishes between preview and move
  root = await temp();
  await touch(root, 'a.jpg');
  await touch(root, 'b.jpg');
  plan = await buildPlan(root.path, rs, includeSubfolders: false);
  await File('${root.path}/a.jpg').delete();
  res = await executePlan(plan, (e) async {});
  entry = res['entry'] as Map<String, dynamic>;
  check('vanished file', entry['moved'] == 1 && entry['failed'] == 1);

  // destination appears after planning
  root = await temp();
  await touch(root, 'p.png', 'NEW');
  plan = await buildPlan(root.path, rs, includeSubfolders: false);
  await touch(root, 'Images/p.png', 'RACE');
  await executePlan(plan, (e) async {});
  check('race: existing kept', await File('${root.path}/Images/p.png').readAsString() == 'RACE');
  check('race: new renamed', await File('${root.path}/Images/p (1).png').readAsString() == 'NEW');

  // symlink skipped, dirs untouched
  root = await temp();
  await touch(root, 'a.jpg');
  await touch(root, 'Sub/inner.png');
  await Link('${root.path}/link.jpg').create('${root.path}/a.jpg');
  plan = await buildPlan(root.path, rs, includeSubfolders: false);
  check('symlink skipped', plan.skippedCounts['symlink'] == 1 && plan.moves.length == 1);

  // unreadable folder reported
  if (!Platform.isWindows && Platform.environment['USER'] != 'root' && Process.runSync('id', ['-u']).stdout.toString().trim() != '0') {
    root = await temp();
    await touch(root, 'ok.png');
    await touch(root, 'locked/x.png');
    await Process.run('chmod', ['000', '${root.path}/locked']);
    plan = await buildPlan(root.path, rs, includeSubfolders: true);
    check('unreadable subfolder', plan.skippedCounts['unreadable'] == 1 && plan.moves.length == 1);
    await Process.run('chmod', ['755', '${root.path}/locked']);
  }

  // ---- engine: organize / undo / cancel / history ----
  Future<(DartEngine, Directory, Directory)> engineWithFolder() async {
    final data = await temp();
    final r = await temp();
    final e = DartEngine(dataDir: () async => data);
    await e.start();
    return (e, r, data);
  }

  var (eng, dir, _) = await engineWithFolder();
  await touch(dir, 'a.jpg');
  await touch(dir, 'b.pdf');
  await touch(dir, 'c.zip');
  var org = await eng.call('organize', {'folder': dir.path});
  check('organize moved', org['moved'] == 3 && org['can_undo'] == true);
  var und = await eng.call('undo', {'id': org['id']});
  check('undo restored', und['restored'] == 3 && und['complete'] == true);
  check('undo listing', (await files(dir)).join(',') == 'a.jpg,b.pdf,c.zip');
  check('created dirs removed', (await dir.list().map((e) => e.path).toList()).length == 3);
  await throwsCode('double undo', () async => await eng.call('undo', {'id': org['id']}), 'already_undone');
  await throwsCode('unknown id', () async => await eng.call('undo', {'id': 'nope'}), 'not_found');
  check('history shows undone', ((await eng.call('get_history'))['entries'] as List).first['undone'] == true);

  // undo when the original spot is taken / file deleted
  (eng, dir, _) = await engineWithFolder();
  await touch(dir, 'a.jpg', 'ORIGINAL');
  await touch(dir, 'b.jpg', 'B');
  org = await eng.call('organize', {'folder': dir.path});
  await touch(dir, 'a.jpg', 'NEWER');
  await File('${dir.path}/Images/b.jpg').delete();
  und = await eng.call('undo', {'id': org['id']});
  check('undo spot taken', await File('${dir.path}/a.jpg').readAsString() == 'NEWER' &&
      await File('${dir.path}/a (restored 1).jpg').readAsString() == 'ORIGINAL');
  check('undo missing counted', und['missing'] == 1 && und['restored'] == 1 && und['complete'] == true);

  // keeps a pre-existing category folder on undo
  (eng, dir, _) = await engineWithFolder();
  await touch(dir, 'Images/keep.png');
  await touch(dir, 'new.png');
  org = await eng.call('organize', {'folder': dir.path});
  await eng.call('undo', {'id': org['id']});
  check('keeps old folder', await File('${dir.path}/Images/keep.png').exists() && await File('${dir.path}/new.png').exists());

  // recursive restore to nested places
  (eng, dir, _) = await engineWithFolder();
  await touch(dir, 'a.png', '1');
  await touch(dir, 'sub/a.png', '2');
  await touch(dir, 'sub/deep/n.txt', '3');
  org = await eng.call('organize', {'folder': dir.path, 'include_subfolders': true});
  check('recursive moved', org['moved'] == 3);
  await eng.call('undo', {'id': org['id']});
  check('recursive undo', (await files(dir)).join(',') == 'a.png,sub/a.png,sub/deep/n.txt' &&
      await File('${dir.path}/sub/a.png').readAsString() == '2');

  // cancel mid-run keeps an undo journal; progress events arrive
  (eng, dir, _) = await engineWithFolder();
  for (var i = 0; i < 400; i++) {
    await touch(dir, 'f${i.toString().padLeft(3, '0')}.jpg');
  }
  final events = <Map<String, dynamic>>[];
  var cancelSent = false;
  final job = eng.call('organize', {'folder': dir.path}, (ev) {
    events.add(ev);
    if (!cancelSent && (ev['done'] as int) >= 50) {
      cancelSent = true;
      eng.call('cancel');
    }
  });
  org = await job;
  check('cancelled flag', org['cancelled'] == true && (org['moved'] as int) >= 50 && (org['moved'] as int) < 400, org['moved']);
  check('progress events', events.isNotEmpty && events.every((e) => e['event'] == 'progress'));
  und = await eng.call('undo', {'id': org['id']});
  check('cancel then undo', und['restored'] == org['moved'] && (await files(dir)).length == 400);

  // busy
  (eng, dir, _) = await engineWithFolder();
  for (var i = 0; i < 300; i++) {
    await touch(dir, 'g$i.txt');
  }
  final first = eng.call('organize', {'folder': dir.path});
  await throwsCode('busy', () async => await eng.call('analyze', {'folder': dir.path}), 'busy');
  await first;
  check('not busy after', (await eng.call('analyze', {'folder': dir.path}))['total_count'] == 0);

  // permission gate
  final gated = DartEngine(dataDir: temp, ensureAccess: () async => false);
  await gated.start();
  await throwsCode('permission gate', () async => await gated.call('analyze', {'folder': dir.path}), 'no_permission');

  // ---- storage ----
  var data = await temp();
  File('${data.path}/config.json').writeAsStringSync('{ not json');
  check('corrupt config -> defaults', jsonEncode(await ConfigStore(data).load()) == jsonEncode(validateConfig({})));
  check('corrupt kept', File('${data.path}/config.json.corrupt').existsSync());
  data = await temp();
  File('${data.path}/config.json').writeAsStringSync(jsonEncode({'theme': 'dark', 'unknown_handling': 'boom'}));
  var cfg = await ConfigStore(data).load();
  check('partial config', cfg['theme'] == 'dark' && cfg['unknown_handling'] == 'others');
  cfg = await ConfigStore(data).update({'custom_rules': {'XYZ': 'Stuff'}});
  check('rule normalized', (cfg['custom_rules'] as Map)['.xyz'] == 'Stuff');
  final h = HistoryStore(data);
  for (var i = 0; i < 30; i++) {
    await h.upsert({'id': 'id$i', 'created_at': '2026-01-01T00:00:${i.toString().padLeft(2, '0')}', 'moves': [{'src': 'a', 'dst': 'b'}]});
  }
  final sums = await h.listSummaries();
  check('history cap/order', sums.length == 25 && sums.first['id'] == 'id29' && !sums.first.containsKey('moves') && sums.first['move_count'] == 1);
  File('${data.path}/history.json').writeAsStringSync('garbage');
  check('corrupt history', (await HistoryStore(data).listSummaries()).isEmpty);
  check('no tmp left', !data.listSync().any((e) => e.path.endsWith('.tmp')));

  // ---- root validation ----
  for (final (p, code) in [('', 'invalid_folder'), ('/nope/missing', 'folder_not_found'), ('/', 'protected_folder'),
      ('/etc', 'protected_folder'), ('/tmp', 'protected_folder'), ('/usr/bin', 'protected_folder'),
      // does not exist off-device; on Android it is refused as protected
      ('/storage/emulated/0', 'folder_not_found')]) {
    await throwsCode('root "$p"', () async => await validateRoot(p), code);
  }
  final f = await temp();
  await touch(f, 'file.txt');
  await throwsCode('file as folder', () async => await validateRoot('${f.path}/file.txt'), 'not_a_folder');
  await Directory('${f.path}/My Folder').create();
  check('quotes+spaces', await validateRoot('  "${f.path}/My Folder"  ') == '${f.path}/My Folder');

  // ---- performance: 3000 files ----
  (eng, dir, _) = await engineWithFolder();
  final sw = Stopwatch()..start();
  const exts = ['jpg', 'pdf', 'mp3', 'zip', 'txt', 'xyz'];
  for (var i = 0; i < 3000; i++) {
    File('${dir.path}/file$i.${exts[i % 6]}').writeAsBytesSync([1]);
  }
  final an = await eng.call('analyze', {'folder': dir.path});
  check('3000 analyze', an['total_count'] == 3000 && an['items_truncated'] == true && (an['items'] as List).length == 1000);
  org = await eng.call('organize', {'folder': dir.path});
  und = await eng.call('undo', {'id': org['id']});
  check('3000 round trip', org['moved'] == 3000 && und['restored'] == 3000 && (await dir.list().length) == 3000);
  stdout.writeln('3000-file analyze+organize+undo: ${sw.elapsedMilliseconds} ms');

  // ---- web preview engine ----
  final web = PreviewEngine();
  await web.start();
  check('web cannot move', web.canMoveFiles == false);
  final pa = await web.call('analyze', {
    'files': [
      {'name': 'a.jpg', 'size': 10},
      {'name': 'A.JPG', 'size': 5},
      {'name': 'a.jpg', 'size': 7},
      {'name': 'b.tar.gz', 'size': 1},
      {'name': '.hid', 'size': 1},
      {'name': 'x.crdownload', 'size': 1},
      {'name': 'weird.zzz', 'size': 2},
    ]
  });
  check('web analyze', pa['total_count'] == 5 && pa['renamed_count'] == 2 && pa['total_size'] == 25 && (pa['skipped_counts'] as Map).length == 2, pa);
  await throwsCode('web organize refused', () async => await web.call('organize', {'folder': 'x'}), 'web_preview_only');
  final wc = await web.call('set_config', {'patch': {'theme': 'dark'}});
  check('web config', wc['theme'] == 'dark');
  await throwsCode('web bad config', () async => await web.call('set_config', {'patch': {'theme': 'neon'}}), 'invalid_setting');

  stdout.writeln('\n$passed checks passed, $failed failed');
  exit(failed == 0 ? 0 : 1);
}
