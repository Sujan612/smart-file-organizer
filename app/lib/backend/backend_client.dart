import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;

import '../engine/engine_api.dart';

class _Launch {
  const _Launch(this.executable, this.args);

  final String executable;
  final List<String> args;

  String get label => [executable, ...args].join(' ');
}

/// Talks to `backend/server.py` over stdin/stdout, one JSON object per line.
class BackendClient implements Engine {
  Process? _process;
  int _nextId = 1;
  Completer<void>? _ready;
  final Map<int, Completer<dynamic>> _pending = {};
  final Map<int, ProgressHandler> _progress = {};
  final List<String> _stderrTail = [];

  @override
  bool get canMoveFiles => true;

  /// Last lines the engine wrote to stderr. Shown when startup fails.
  @override
  String get diagnostics => _stderrTail.join('\n');

  bool get isRunning => _process != null;

  @override
  Future<void> start() async {
    if (kIsWeb || !(Platform.isWindows || Platform.isMacOS || Platform.isLinux)) {
      throw BackendException(
        'unsupported_platform',
        'The organizer engine runs as a local Python process, which only desktop '
        'systems (Windows, macOS and Linux) can start.\n\nPlease use the desktop '
        'version of this app.',
      );
    }
    await _stop();
    final problems = <String>[];
    for (final launch in _candidates()) {
      try {
        await _spawn(launch);
        return;
      } catch (e) {
        problems.add('${launch.label}\n    ${_oneLine(e)}');
        await _stop();
      }
    }
    throw BackendException(
      'backend_unavailable',
      problems.isEmpty
          ? 'The organizer engine was not found. Reinstall the app, or keep the '
              '"backend" folder next to it.'
          : 'The organizer engine could not be started.\n\nTried:\n'
              '${problems.join('\n')}',
    );
  }

  /// Order: packaged exe -> SFO_BACKEND override -> dev script via Python.
  List<_Launch> _candidates() {
    final sep = Platform.pathSeparator;
    final out = <_Launch>[];

    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final bundled = Platform.isWindows
        ? '$exeDir${sep}backend${sep}sfo_backend.exe'
        : '$exeDir${sep}backend${sep}sfo_backend';
    if (File(bundled).existsSync()) out.add(_Launch(bundled, const []));

    final pythons = Platform.isWindows
        ? const [_Launch('python', []), _Launch('py', ['-3'])]
        : const [
            _Launch('python3', []),
            _Launch('python', []),
            // Apps started from Finder/the launcher often get a short PATH.
            _Launch('/usr/bin/python3', []),
            _Launch('/opt/homebrew/bin/python3', []),
            _Launch('/usr/local/bin/python3', []),
          ];

    final override = Platform.environment['SFO_BACKEND'];
    if (override != null && override.isNotEmpty) {
      if (override.toLowerCase().endsWith('.py')) {
        for (final py in pythons) {
          out.add(_Launch(py.executable, [...py.args, override]));
        }
      } else {
        out.add(_Launch(override, const []));
      }
    }

    final seen = <String>{};
    for (final root in _searchRoots()) {
      final script = '$root${sep}backend${sep}server.py';
      if (seen.add(script) && File(script).existsSync()) {
        for (final py in pythons) {
          out.add(_Launch(py.executable, [...py.args, script]));
        }
      }
    }
    return out;
  }

  Iterable<String> _searchRoots() sync* {
    final starts = [
      Directory.current.path,
      File(Platform.resolvedExecutable).parent.path,
    ];
    for (final start in starts) {
      var dir = Directory(start);
      for (var i = 0; i < 8; i++) {
        yield dir.path;
        final parent = dir.parent;
        if (parent.path == dir.path) break;
        dir = parent;
      }
    }
  }

  Future<void> _spawn(_Launch launch) async {
    _stderrTail.clear();
    final process = await Process.start(
      launch.executable,
      launch.args,
      environment: {
        ...Platform.environment,
        'PYTHONUTF8': '1',
        'PYTHONIOENCODING': 'utf-8',
      },
    );
    _process = process;
    final ready = Completer<void>();
    _ready = ready;

    process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(_onLine, onError: (_) {});
    process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
      _stderrTail.add(line);
      if (_stderrTail.length > 60) _stderrTail.removeAt(0);
    }, onError: (_) {});
    // Writing to a dead process must not surface as an unhandled async error.
    process.stdin.done.catchError((_) {});
    unawaited(process.exitCode.then((code) => _onExit(process, code)));

    await ready.future.timeout(
      const Duration(seconds: 20),
      onTimeout: () =>
          throw TimeoutException('the engine did not report ready in 20 s'),
    );
  }

  void _onExit(Process process, int code) {
    if (!identical(_process, process)) return; // an old process we already replaced
    _process = null;
    final error = BackendException(
      'backend_exited',
      'The organizer engine stopped unexpectedly (exit code $code).'
      '${diagnostics.isEmpty ? '' : '\n$diagnostics'}',
    );
    final ready = _ready;
    if (ready != null && !ready.isCompleted) ready.completeError(error);
    final pending = List<Completer<dynamic>>.of(_pending.values);
    _pending.clear();
    _progress.clear();
    for (final c in pending) {
      if (!c.isCompleted) c.completeError(error);
    }
  }

  void _onLine(String raw) {
    final line = raw.trim();
    if (line.isEmpty) return;
    Object? decoded;
    try {
      decoded = jsonDecode(line);
    } catch (_) {
      return; // not protocol output; ignore
    }
    if (decoded is! Map) return;
    final msg = Map<String, dynamic>.from(decoded);

    final event = msg['event'];
    if (event == 'ready') {
      final ready = _ready;
      if (ready != null && !ready.isCompleted) ready.complete();
      return;
    }
    if (event == 'progress') {
      final id = msg['id'];
      if (id is int) _progress[id]?.call(msg);
      return;
    }

    final id = msg['id'];
    if (id is! int) return;
    _progress.remove(id);
    final completer = _pending.remove(id);
    if (completer == null) return;
    if (msg['ok'] == true) {
      completer.complete(msg['result']);
    } else {
      final err = msg['error'];
      final code = err is Map ? '${err['code']}' : 'internal';
      final text = err is Map ? '${err['message']}' : 'Unknown engine error.';
      completer.completeError(BackendException(code, text));
    }
  }

  /// Sends one request and resolves with its `result` object.
  @override
  Future<Map<String, dynamic>> call(
    String method, [
    Map<String, dynamic> params = const {},
    ProgressHandler? onProgress,
  ]) async {
    final process = _process;
    if (process == null) {
      throw BackendException('backend_exited', 'The organizer engine is not running.');
    }
    final id = _nextId++;
    final completer = Completer<dynamic>();
    _pending[id] = completer;
    if (onProgress != null) _progress[id] = onProgress;
    try {
      final line = jsonEncode({'id': id, 'method': method, 'params': params});
      process.stdin.add(utf8.encode('$line\n')); // explicit UTF-8: Windows default is ANSI
    } catch (e) {
      _pending.remove(id);
      _progress.remove(id);
      throw BackendException('backend_exited', 'Could not reach the engine: ${_oneLine(e)}');
    }
    final result = await completer.future;
    return result is Map ? Map<String, dynamic>.from(result) : <String, dynamic>{};
  }

  @override
  Future<void> dispose() => _stop();

  Future<void> _stop() async {
    final process = _process;
    _process = null;
    if (process == null) return;
    try {
      await process.stdin.close(); // EOF makes the engine finish and exit
    } catch (_) {}
    try {
      await process.exitCode.timeout(const Duration(seconds: 3));
    } catch (_) {
      process.kill();
    }
  }

  String _oneLine(Object e) => e.toString().split('\n').first;
}
