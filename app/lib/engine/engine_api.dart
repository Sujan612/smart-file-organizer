/// The contract every engine implements. The UI only ever talks to this.
///
///  * BackendClient  : desktop. Spawns the Python engine.
///  * DartEngine     : Android and iOS. Same logic, written in Dart.
///  * PreviewEngine  : web. Classifies files the user picks; cannot move them.
library;

typedef ProgressHandler = void Function(Map<String, dynamic> event);

/// An error reported by an engine (or by the connection to it).
class BackendException implements Exception {
  BackendException(this.code, this.message);

  final String code;
  final String message;

  bool get isCancelled => code == 'cancelled';

  @override
  String toString() => message;
}

abstract class Engine {
  Future<void> start();

  Future<Map<String, dynamic>> call(
    String method, [
    Map<String, dynamic> params = const {},
    ProgressHandler? onProgress,
  ]);

  Future<void> dispose();

  /// Last diagnostic lines (shown if startup fails).
  String get diagnostics;

  /// False on the web, where browsers cannot move files on disk.
  bool get canMoveFiles;
}
