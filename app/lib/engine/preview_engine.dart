/// The engine for web browsers. Browsers cannot move files on disk, so this one
/// only *classifies* the files the user picks and shows what would happen.
/// Pure Dart, no dart:io, so it compiles for the web.
library;

import 'config.dart';
import 'default_categories.dart';
import 'engine_api.dart';
import 'plan_types.dart';
import 'rules.dart';

class PreviewEngine implements Engine {
  Map<String, dynamic> _config = defaultConfig();

  @override
  bool get canMoveFiles => false;

  @override
  String get diagnostics => '';

  @override
  Future<void> start() async {}

  @override
  Future<void> dispose() async {}

  RuleSet _rules() => RuleSet(
        defaultCategoryMap,
        custom: Map<String, String>.from(_config['custom_rules'] as Map),
        ignored: List<String>.from(_config['ignored_extensions'] as List),
        unknownHandling: _config['unknown_handling'] as String,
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
          return {'version': '1.0.0 (web preview)', 'platform': 'web', 'data_dir': ''};
        case 'get_config':
          return _config;
        case 'set_config':
          final patch = params['patch'];
          if (patch is! Map) throw BackendException('bad_request', "'patch' must be an object.");
          return _config = validateConfig({..._config, ...Map<String, dynamic>.from(patch)});
        case 'reset_config':
          return _config = validateConfig({'last_folder': _config['last_folder']});
        case 'get_categories':
          return {'categories': _rules().grouped()};
        case 'quick_folders':
          return {'folders': <Object>[]};
        case 'get_history':
          return {'entries': <Object>[]};
        case 'clear_history':
          return {'ok': true};
        case 'cancel':
          return {'cancelling': false};
        case 'analyze':
          return summarize(_plan(params['files']));
        default:
          throw BackendException(
            'web_preview_only',
            'Browsers cannot move files on your computer. Use the Windows, macOS, '
                'Linux, Android or iOS app to organize them.',
          );
      }
    } on RuleError catch (e) {
      throw BackendException('invalid_setting', e.message);
    }
  }

  Plan _plan(Object? files) {
    if (files is! List) throw BackendException('bad_request', "'files' must be a list.");
    final rules = _rules();
    final plan = Plan('Selected files', false);
    final taken = <String>{};
    for (final f in files) {
      if (f is! Map) continue;
      final name = '${f['name'] ?? ''}';
      final size = f['size'] is num ? (f['size'] as num).toInt() : 0;
      if (name.isEmpty) continue;
      final cls = rules.classify(name);
      if (cls.ignoredReason != null) {
        plan.skip(name, name, cls.ignoredReason!);
        continue;
      }
      if (_config['ignore_hidden'] == true && name.startsWith('.')) {
        plan.skip(name, name, 'hidden');
        continue;
      }
      final category = cls.category ?? rules.categoryForUnknown();
      if (category == null) {
        plan.skip(name, name, 'unknown_type');
        continue;
      }
      var candidate = name;
      var n = 0;
      while (taken.contains('$category/$candidate'.toLowerCase())) {
        n++;
        candidate = '${cls.stem} ($n)${cls.ext}';
      }
      taken.add('$category/$candidate'.toLowerCase());
      plan.moves.add(Move(
        src: name,
        name: name,
        category: category,
        size: size,
        destDir: category,
        dest: '$category/$candidate',
        renamed: n > 0,
      ));
    }
    return plan;
  }
}
