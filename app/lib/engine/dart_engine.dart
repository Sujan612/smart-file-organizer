/// The engine for Android and iOS (and usable anywhere dart:io exists).
/// Same methods and JSON shapes as the Python engine, so the UI cannot tell them apart.
library;

import 'dart:io';

import 'default_categories.dart';
import 'engine_api.dart';
import 'planner.dart';
import 'plan_types.dart';
import 'rules.dart';
import 'store.dart';

const String engineVersion = '1.0.0';

class DartEngine implements Engine {
  DartEngine({required this.dataDir, this.ensureAccess});

  /// Where settings and history live.
  final Future<Directory> Function() dataDir;

  /// Optional storage-permission check (Android). Return false to refuse the job.
  final Future<bool> Function()? ensureAccess;

  late Directory _dir;
  late ConfigStore _config;
  late HistoryStore _history;
  bool _busy = false;
  bool _cancel = false;

  @override
  bool get canMoveFiles => true;

  @override
  String get diagnostics => '';

  @override
  Future<void> start() async {
    _dir = await dataDir();
    await _dir.create(recursive: true);
    _config = ConfigStore(_dir);
    _history = HistoryStore(_dir);
  }

  @override
  Future<void> dispose() async {}

  RuleSet _rules(Map<String, dynamic> cfg) => RuleSet(
        defaultCategoryMap,
        custom: Map<String, String>.from(cfg['custom_rules'] as Map),
        ignored: List<String>.from(cfg['ignored_extensions'] as List),
        unknownHandling: cfg['unknown_handling'] as String,
      );

  @override
  Future<Map<String, dynamic>> call(
    String method, [
    Map<String, dynamic> params = const {},
    ProgressHandler? onProgress,
  ]) async {
    try {
      switch (method) {
        case 'ping':
          return {'version': engineVersion, 'platform': Platform.operatingSystem, 'data_dir': _dir.path};
        case 'get_config':
          return await _config.load();
        case 'set_config':
          final patch = params['patch'];
          if (patch is! Map) throw BackendException('bad_request', "'patch' must be an object.");
          return await _config.update(Map<String, dynamic>.from(patch));
        case 'reset_config':
          return await _config.reset();
        case 'get_categories':
          return {'categories': _rules(await _config.load()).grouped()};
        case 'quick_folders':
          return {'folders': _quickFolders()};
        case 'get_history':
          return {'entries': await _history.listSummaries()};
        case 'clear_history':
          await _history.clear();
          return {'ok': true};
        case 'cancel':
          if (_busy) _cancel = true;
          return {'cancelling': _busy};
        case 'analyze':
        case 'organize':
        case 'undo':
          return await _longJob(method, params, onProgress);
        default:
          throw BackendException('unknown_method', "Unknown method '$method'.");
      }
    } on RuleError catch (e) {
      throw BackendException('invalid_setting', e.message);
    }
  }

  List<Map<String, String>> _quickFolders() {
    final candidates = <(String, List<String>)>[];
    if (Platform.isAndroid) {
      candidates.addAll([
        ('Downloads', ['/storage/emulated/0/Download']),
        ('Documents', ['/storage/emulated/0/Documents']),
        ('Pictures', ['/storage/emulated/0/Pictures']),
      ]);
    }
    return [
      for (final (label, paths) in candidates)
        for (final p in paths.take(1))
          if (Directory(p).existsSync()) {'label': label, 'path': p},
    ];
  }

  Future<Map<String, dynamic>> _longJob(
      String method, Map<String, dynamic> params, ProgressHandler? onProgress) async {
    if (_busy) throw BackendException('busy', 'Another operation is still running.');
    _busy = true;
    _cancel = false;
    try {
      if (ensureAccess != null && !await ensureAccess!()) {
        throw BackendException(
          'no_permission',
          'Storage access was not granted. Allow "All files access" for this app in '
              'system settings, then try again.',
        );
      }
      bool cancelled() => _cancel;
      Throttled? throttled;
      if (onProgress != null) {
        throttled = Throttled((done, total, current, phase) => onProgress({
              'event': 'progress',
              'phase': phase,
              'done': done,
              'total': total,
              'current': current,
            }));
      }

      switch (method) {
        case 'analyze':
          final (_, plan) = await _plan(params, cancelled);
          return summarize(plan);
        case 'organize':
          final (_, plan) = await _plan(params, cancelled);
          final result = await executePlan(
            plan,
            _history.upsert,
            progress: throttled == null
                ? null
                : (d, t, c) => throttled!.report(d, t, c, 'organize'),
            shouldCancel: cancelled,
          );
          final entry = result['entry'] as Map<String, dynamic>;
          final moves = entry['moves'] as List;
          if (moves.isNotEmpty || (entry['failed'] as int) > 0) {
            await _history.upsert(entry);
          }
          try {
            await _config.update({'last_folder': plan.root});
          } catch (_) {
            // not important
          }
          return {
            'id': entry['id'],
            'folder': plan.root,
            'moved': entry['moved'],
            'failed': entry['failed'],
            'skipped': entry['skipped'],
            'bytes': entry['bytes'],
            'cancelled': entry['cancelled'],
            'errors': result['errors'],
            'can_undo': moves.isNotEmpty,
          };
        default: // undo
          final id = params['id'];
          final entry = id is String ? await _history.get(id) : null;
          if (entry == null) {
            throw BackendException('not_found', 'That run is no longer in the history.');
          }
          final result = await undoEntry(
            entry,
            progress: throttled == null
                ? null
                : (d, t, c) => throttled!.report(d, t, c, 'undo'),
            shouldCancel: cancelled,
          );
          entry['moves'] = result['remaining_moves'];
          if (result['complete'] == true) {
            entry['undone'] = true;
            entry['undone_at'] = nowStamp();
          }
          await _history.upsert(entry);
          result.remove('remaining_moves');
          return result;
      }
    } finally {
      _busy = false;
    }
  }

  Future<(Map<String, dynamic>, Plan)> _plan(
      Map<String, dynamic> params, CancelFn cancelled) async {
    final cfg = await _config.load();
    final root = await validateRoot(params['folder']);
    final include = params['include_subfolders'] ?? cfg['include_subfolders'];
    if (include is! bool) {
      throw BackendException('bad_request', "'include_subfolders' must be true or false.");
    }
    final plan = await buildPlan(
      root,
      _rules(cfg),
      includeSubfolders: include,
      ignoreHidden: cfg['ignore_hidden'] as bool,
      shouldCancel: cancelled,
    );
    return (cfg, plan);
  }
}

/// Limits progress events to about 20 per second (the last one always passes).
class Throttled {
  Throttled(this._emit);

  final void Function(int done, int total, String current, String phase) _emit;
  final Stopwatch _clock = Stopwatch()..start();
  int _lastMs = -1000;

  void report(int done, int total, String current, String phase) {
    final now = _clock.elapsedMilliseconds;
    if (done < total && now - _lastMs < 50) return;
    _lastMs = now;
    _emit(done, total, current, phase);
  }
}
