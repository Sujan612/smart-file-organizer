// Runs the Dart engine over stdin/stdout with the same JSON-lines protocol as
// backend/server.py. Used to test the Dart engine against the Python one:
//   dart run tool/engine_cli.dart <data-dir>
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../lib/engine/dart_engine.dart';
import '../lib/engine/engine_api.dart';

void send(Map<String, dynamic> m) => stdout.writeln(jsonEncode(m));

Future<void> main(List<String> args) async {
  final dir = Directory(args.isNotEmpty ? args[0] : '${Directory.systemTemp.path}/sfo_dart_data');
  final engine = DartEngine(dataDir: () async => dir);
  await engine.start();
  send({'event': 'ready', 'version': engineVersion});

  final pending = <Future<void>>[];
  await for (final line in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
    if (line.trim().isEmpty) continue;
    Map<String, dynamic> req;
    try {
      req = Map<String, dynamic>.from(jsonDecode(line) as Map);
    } catch (_) {
      send({'id': null, 'ok': false, 'error': {'code': 'bad_request', 'message': 'bad json'}});
      continue;
    }
    final id = req['id'];
    // Not awaited: a "cancel" request must be handled while a job is running.
    pending.add(() async {
      try {
        final result = await engine.call(
          req['method'] as String,
          Map<String, dynamic>.from((req['params'] as Map?) ?? {}),
          (event) => send({...event, 'id': id}),
        );
        send({'id': id, 'ok': true, 'result': result});
      } on BackendException catch (e) {
        send({'id': id, 'ok': false, 'error': {'code': e.code, 'message': e.message}});
      } catch (e) {
        send({'id': id, 'ok': false, 'error': {'code': 'internal', 'message': '$e'}});
      }
    }());
  }
  await Future.wait(pending);
}
