/// Settings + undo-history persistence: two JSON files, written atomically.
library;

import 'dart:convert';
import 'dart:io';

import 'config.dart';

const int maxHistoryEntries = 25;

Future<void> _atomicWrite(File file, Object payload) async {
  final tmp = File('${file.path}.tmp');
  await tmp.writeAsString(const JsonEncoder.withIndent(' ').convert(payload), flush: true);
  await tmp.rename(file.path);
}

Future<Object?> _readJson(File file) async {
  if (!await file.exists()) return null;
  try {
    return jsonDecode(await file.readAsString());
  } catch (_) {
    try {
      await file.rename('${file.path}.corrupt'); // keep it for inspection
    } on FileSystemException {
      // ignore
    }
    return null;
  }
}

class ConfigStore {
  ConfigStore(Directory dir) : _file = File('${dir.path}${Platform.pathSeparator}config.json');

  final File _file;

  Future<Map<String, dynamic>> load() async => loadConfigLeniently(await _readJson(_file));

  Future<Map<String, dynamic>> update(Map<String, dynamic> patch) async {
    final cfg = validateConfig({...await load(), ...patch});
    await _atomicWrite(_file, cfg);
    return cfg;
  }

  Future<Map<String, dynamic>> reset() async {
    final keep = (await load())['last_folder'] ?? '';
    final cfg = validateConfig({'last_folder': keep});
    await _atomicWrite(_file, cfg);
    return cfg;
  }
}

class HistoryStore {
  HistoryStore(Directory dir) : _file = File('${dir.path}${Platform.pathSeparator}history.json');

  final File _file;

  Future<List<Map<String, dynamic>>> _load() async {
    final data = await _readJson(_file);
    if (data is! List) return [];
    return data
        .whereType<Map>()
        .where((e) => e.containsKey('id'))
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  Future<void> upsert(Map<String, dynamic> entry) async {
    final entries = (await _load()).where((e) => e['id'] != entry['id']).toList();
    entries.insert(0, entry);
    entries.sort((a, b) =>
        '${b['created_at'] ?? ''}'.compareTo('${a['created_at'] ?? ''}'));
    await _atomicWrite(_file, entries.take(maxHistoryEntries).toList());
  }

  Future<Map<String, dynamic>?> get(String id) async {
    for (final e in await _load()) {
      if (e['id'] == id) return e;
    }
    return null;
  }

  Future<List<Map<String, dynamic>>> listSummaries() async {
    return [
      for (final e in await _load())
        {
          for (final k in e.keys)
            if (k != 'moves' && k != 'created_dirs') k: e[k],
          'move_count': (e['moves'] as List? ?? const []).length,
        }
    ];
  }

  Future<void> clear() => _atomicWrite(_file, <Object>[]);
}
