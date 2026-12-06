import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import 'backend/backend_client.dart';
import 'engine/dart_engine.dart';
import 'engine/engine_api.dart';
import 'engine/preview_engine.dart';

/// Picks the engine for the platform:
///   web                      -> PreviewEngine (classifies picked files, cannot move)
///   Windows / macOS / Linux  -> Python engine (BackendClient)
///   Android / iOS            -> DartEngine (same logic, written in Dart)
Engine createEngine() {
  if (kIsWeb) return PreviewEngine();
  if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
    return BackendClient();
  }
  return DartEngine(
    dataDir: getApplicationSupportDirectory,
    ensureAccess: _ensureStorageAccess,
  );
}

/// Android needs "All files access" (or the classic storage permission on
/// Android 10 and older) to move files in shared folders like Downloads.
/// iOS has no such permission: it only reaches folders the user picks.
Future<bool> _ensureStorageAccess() async {
  if (!Platform.isAndroid) return true;
  if (await Permission.manageExternalStorage.isGranted) return true;
  if ((await Permission.manageExternalStorage.request()).isGranted) return true;
  return (await Permission.storage.request()).isGranted;
}
