import 'dart:async';

import 'package:flutter/material.dart';

import 'engine/engine_api.dart';
import 'engine_factory.dart';
import 'models.dart';
import 'utils.dart';

enum EngineStatus { starting, ready, failed }

enum Busy { none, analyzing, organizing, undoing }

/// All app state and every call to the Python engine live here, so the
/// screens stay thin and only draw what the controller tells them.
class AppController extends ChangeNotifier {
  AppController({Engine? client}) : _client = client ?? createEngine();

  final Engine _client;
  final StreamController<String> _messages = StreamController<String>.broadcast();

  /// Short user-facing notices (shown as snack bars by the shell).
  Stream<String> get messages => _messages.stream;

  /// Separate notifier so changing the theme does not rebuild every screen.
  final ValueNotifier<ThemeMode> themeMode = ValueNotifier(ThemeMode.system);

  EngineStatus status = EngineStatus.starting;
  String? startupError;
  String? startupCode;

  bool get unsupportedPlatform => startupCode == 'unsupported_platform';
  String engineVersion = '';
  String dataDir = '';

  AppConfig config = AppConfig.defaults();
  List<QuickFolder> quickFolders = [];
  List<HistoryEntry> history = [];
  Map<String, List<String>> categories = {};

  String folder = '';
  Analysis? analysis;
  OrganizeResult? lastResult;
  Busy busy = Busy.none;
  Progress? progress;

  bool get isBusy => busy != Busy.none;

  /// True in web browsers: files can be previewed but not moved.
  bool get previewOnly => !_client.canMoveFiles;
  bool _disposed = false;

  void _say(String text) {
    if (!_messages.isClosed) _messages.add(text);
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  // ------------------------------------------------------------------ startup
  Future<void> start() async {
    status = EngineStatus.starting;
    startupError = null;
    startupCode = null;
    notifyListeners();
    try {
      await _client.start();
      final info = await _client.call('ping');
      engineVersion = '${info['version'] ?? ''}';
      dataDir = '${info['data_dir'] ?? ''}';
      _applyConfig(AppConfig.fromJson(await _client.call('get_config')));
      folder = config.lastFolder;
      await Future.wait([loadQuickFolders(), refreshHistory(), loadCategories()]);
      status = EngineStatus.ready;
    } on BackendException catch (e) {
      status = EngineStatus.failed;
      startupCode = e.code;
      startupError = e.message;
    } catch (e) {
      status = EngineStatus.failed;
      startupError = 'Unexpected error while starting: $e';
    }
    notifyListeners();
  }

  void _applyConfig(AppConfig next) {
    config = next;
    themeMode.value = switch (next.theme) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
  }

  Future<void> loadQuickFolders() async {
    try {
      final r = await _client.call('quick_folders');
      quickFolders = _list(r['folders']).map(QuickFolder.fromJson).toList();
    } on BackendException {
      quickFolders = [];
    }
  }

  Future<void> loadCategories() async {
    try {
      final r = await _client.call('get_categories');
      final raw = r['categories'];
      categories = raw is Map
          ? raw.map((k, v) => MapEntry(
              '$k', v is List ? v.map((e) => '$e').toList() : <String>[]))
          : {};
    } on BackendException {
      // non-critical: the list just stays as it was
    }
  }

  Future<void> refreshHistory() async {
    try {
      final r = await _client.call('get_history');
      history = _list(r['entries']).map(HistoryEntry.fromJson).toList();
    } on BackendException {
      // keep the previous list
    }
    notifyListeners();
  }

  // ------------------------------------------------------------ organizing
  void setFolder(String path) {
    folder = path.trim();
    analysis = null;
    lastResult = null;
    notifyListeners();
  }

  Future<void> analyze() async {
    if (isBusy) return;
    if (folder.trim().isEmpty) {
      _say('Choose a folder first.');
      return;
    }
    busy = Busy.analyzing;
    analysis = null;
    lastResult = null;
    notifyListeners();
    try {
      analysis = Analysis.fromJson(await _client.call('analyze', {'folder': folder}));
    } on BackendException catch (e) {
      if (!e.isCancelled) _say(e.message);
    } finally {
      busy = Busy.none;
      notifyListeners();
    }
  }

  /// Web only: classify files the user picked (name and size, no disk access).
  Future<void> analyzeFiles(List<Map<String, dynamic>> files) async {
    if (isBusy || files.isEmpty) return;
    busy = Busy.analyzing;
    analysis = null;
    lastResult = null;
    notifyListeners();
    try {
      analysis = Analysis.fromJson(await _client.call('analyze', {'files': files}));
    } on BackendException catch (e) {
      if (!e.isCancelled) _say(e.message);
    } finally {
      busy = Busy.none;
      notifyListeners();
    }
  }

  Future<void> organize() async {
    if (isBusy || analysis == null || analysis!.totalCount == 0) return;
    busy = Busy.organizing;
    progress = Progress(phase: 'organize', done: 0, total: analysis!.totalCount, current: '');
    notifyListeners();
    try {
      final r = await _client.call('organize', {'folder': folder}, (event) {
        progress = Progress.fromJson(event);
        notifyListeners();
      });
      lastResult = OrganizeResult.fromJson(r);
      analysis = null;
      await refreshHistory();
    } on BackendException catch (e) {
      _say(e.isCancelled ? 'Stopped before anything was moved.' : e.message);
    } finally {
      busy = Busy.none;
      progress = null;
      notifyListeners();
    }
  }

  Future<void> undo(String id) async {
    if (isBusy) return;
    busy = Busy.undoing;
    progress = const Progress(phase: 'undo', done: 0, total: 0, current: '');
    notifyListeners();
    try {
      final r = UndoResult.fromJson(await _client.call('undo', {'id': id}, (event) {
        progress = Progress.fromJson(event);
        notifyListeners();
      }));
      if (lastResult?.id == id && r.complete) lastResult = null;
      final parts = <String>['Restored ${plural(r.restored, 'file')}'];
      if (r.missing > 0) parts.add('${r.missing} no longer existed');
      if (r.failed > 0) parts.add('${r.failed} could not be restored');
      _say('${parts.join(', ')}.');
      await refreshHistory();
    } on BackendException catch (e) {
      _say(e.message);
    } finally {
      busy = Busy.none;
      progress = null;
      notifyListeners();
    }
  }

  Future<void> cancel() async {
    if (!isBusy) return;
    try {
      await _client.call('cancel');
    } on BackendException {
      // the job probably just finished
    }
  }

  void dismissResult() {
    lastResult = null;
    notifyListeners();
  }

  // -------------------------------------------------------------- settings
  Future<bool> saveConfig(Map<String, dynamic> patch) async {
    try {
      _applyConfig(AppConfig.fromJson(await _client.call('set_config', {'patch': patch})));
      if (patch.containsKey('custom_rules')) await loadCategories();
      analysis = null; // rules changed: an old preview would be misleading
      notifyListeners();
      return true;
    } on BackendException catch (e) {
      _say(e.message);
      return false;
    }
  }

  Future<void> resetConfig() async {
    try {
      _applyConfig(AppConfig.fromJson(await _client.call('reset_config')));
      await loadCategories();
      analysis = null;
      _say('Settings reset to defaults.');
    } on BackendException catch (e) {
      _say(e.message);
    }
    notifyListeners();
  }

  Future<void> clearHistory() async {
    try {
      await _client.call('clear_history');
      lastResult = null;
      _say('History cleared.');
    } on BackendException catch (e) {
      _say(e.message);
    }
    await refreshHistory();
  }

  List<Map<String, dynamic>> _list(Object? v) => v is List
      ? v.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList()
      : <Map<String, dynamic>>[];

  @override
  void dispose() {
    _disposed = true;
    _messages.close();
    themeMode.dispose();
    _client.dispose();
    super.dispose();
  }
}
