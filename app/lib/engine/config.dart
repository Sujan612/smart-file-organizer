/// Settings validation. Pure Dart, a port of validate_config in backend/sfo/storage.py.
library;

import 'rules.dart';

const List<String> themes = ['system', 'light', 'dark'];
const List<String> unknownModes = ['others', 'skip'];

Map<String, dynamic> defaultConfig() => {
      'include_subfolders': false,
      'ignore_hidden': true,
      'unknown_handling': 'others',
      'ignored_extensions': List<String>.of(defaultIgnoredExtensions),
      'custom_rules': <String, String>{},
      'theme': 'system',
      'last_folder': '',
    };

/// Returns a fully valid config built from [raw]. Throws RuleError on bad input.
Map<String, dynamic> validateConfig(Map<String, dynamic> raw) {
  final cfg = defaultConfig();
  for (final key in ['include_subfolders', 'ignore_hidden']) {
    if (raw.containsKey(key)) {
      if (raw[key] is! bool) throw RuleError("'$key' must be true or false.");
      cfg[key] = raw[key];
    }
  }
  if (raw.containsKey('unknown_handling')) {
    if (!unknownModes.contains(raw['unknown_handling'])) {
      throw RuleError("unknown_handling must be 'others' or 'skip'.");
    }
    cfg['unknown_handling'] = raw['unknown_handling'];
  }
  if (raw.containsKey('theme')) {
    if (!themes.contains(raw['theme'])) {
      throw RuleError("theme must be 'system', 'light' or 'dark'.");
    }
    cfg['theme'] = raw['theme'];
  }
  if (raw.containsKey('last_folder')) {
    if (raw['last_folder'] is! String) throw RuleError('last_folder must be text.');
    cfg['last_folder'] = raw['last_folder'];
  }
  if (raw.containsKey('ignored_extensions')) {
    final items = raw['ignored_extensions'];
    if (items is! List || items.length > 200) {
      throw RuleError('ignored_extensions must be a list of at most 200 items.');
    }
    final set = items.map(normalizeExtension).toSet().toList()..sort();
    cfg['ignored_extensions'] = set;
  }
  if (raw.containsKey('custom_rules')) {
    final rules = raw['custom_rules'];
    if (rules is! Map || rules.length > 500) {
      throw RuleError('custom_rules must be a mapping of at most 500 rules.');
    }
    final out = <String, String>{};
    rules.forEach((k, v) => out[normalizeExtension(k)] = validateCategoryName(v));
    cfg['custom_rules'] = out;
  }
  return cfg;
}

/// Lenient load: drop invalid fields one by one instead of failing.
Map<String, dynamic> loadConfigLeniently(Object? raw) {
  final good = <String, dynamic>{};
  if (raw is Map) {
    raw.forEach((k, v) {
      try {
        validateConfig({'$k': v});
        good['$k'] = v;
      } on RuleError {
        // ignore this field
      }
    });
  }
  return validateConfig(good);
}
