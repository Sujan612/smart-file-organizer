import 'package:flutter/material.dart';

import 'app_controller.dart';
import 'screens/home_shell.dart';
import 'screens/splash_screen.dart';
import 'theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SmartFileOrganizerApp());
}

class SmartFileOrganizerApp extends StatefulWidget {
  const SmartFileOrganizerApp({super.key});

  @override
  State<SmartFileOrganizerApp> createState() => _SmartFileOrganizerAppState();
}

class _SmartFileOrganizerAppState extends State<SmartFileOrganizerApp> {
  late final AppController _controller = AppController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: _controller.themeMode,
      builder: (context, mode, _) => MaterialApp(
        title: 'Smart File Organizer',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.light),
        darkTheme: buildTheme(Brightness.dark),
        themeMode: mode,
        home: RootGate(controller: _controller),
      ),
    );
  }
}

/// Shows the splash until the engine is ready AND the logo animation has had
/// time to play, then fades into the app.
class RootGate extends StatefulWidget {
  const RootGate({super.key, required this.controller});

  final AppController controller;

  @override
  State<RootGate> createState() => _RootGateState();
}

class _RootGateState extends State<RootGate> {
  bool _minimumTimeElapsed = false;

  @override
  void initState() {
    super.initState();
    widget.controller.start();
    Future<void>.delayed(const Duration(milliseconds: 2200), () {
      if (mounted) setState(() => _minimumTimeElapsed = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final ready =
            widget.controller.status == EngineStatus.ready && _minimumTimeElapsed;
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 400),
          child: ready
              ? HomeShell(key: const ValueKey('home'), controller: widget.controller)
              : SplashScreen(key: const ValueKey('splash'), controller: widget.controller),
        );
      },
    );
  }
}
