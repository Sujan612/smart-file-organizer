import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../theme.dart';
import '../widgets/app_logo.dart';

/// Opening screen: the logo animates in while the Python engine starts.
/// If the engine can't start, the same screen explains why and offers a retry.
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1500));
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.of(context).disableAnimations) {
      _anim.value = 1; // respect "reduce motion"
    } else {
      _anim.forward();
    }
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      backgroundColor: Palette.ink,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedBuilder(
                animation: _anim,
                builder: (context, _) => AppLogo(size: 128, t: _anim.value),
              ),
              const SizedBox(height: 28),
              FadeTransition(
                opacity: CurvedAnimation(
                    parent: _anim, curve: const Interval(0.55, 1, curve: Curves.easeOut)),
                child: Column(
                  children: [
                    Text(
                      'Smart File Organizer',
                      style: textTheme.headlineSmall?.copyWith(
                          color: Colors.white, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Every file in its place.',
                      style: textTheme.bodyLarge?.copyWith(color: Colors.white70),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 40),
              ListenableBuilder(
                listenable: c,
                builder: (context, _) => c.status == EngineStatus.failed
                    ? _StartupError(controller: c)
                    : const _Starting(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Starting extends StatelessWidget {
  const _Starting();

  @override
  Widget build(BuildContext context) {
    return const Column(
      children: [
        SizedBox(
          width: 160,
          child: LinearProgressIndicator(
            minHeight: 3,
            color: Palette.teal,
            backgroundColor: Colors.white12,
          ),
        ),
        SizedBox(height: 12),
        Text('Starting engine', style: TextStyle(color: Colors.white60)),
      ],
    );
  }
}

class _StartupError extends StatelessWidget {
  const _StartupError({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 560),
      child: Column(
        children: [
          Text(
            controller.unsupportedPlatform
                ? 'This platform is not supported'
                : 'The organizer engine could not start',
            style: TextStyle(
                color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          if (!controller.unsupportedPlatform) ...[
            const Text(
              'The engine needs Python 3.9 or newer on your PATH, or the packaged '
              '"backend" folder next to the app.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 14),
          ],
          Container(
            constraints: const BoxConstraints(maxHeight: 150),
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.black26,
              borderRadius: BorderRadius.circular(8),
            ),
            child: SingleChildScrollView(
              child: SelectableText(
                controller.startupError ?? 'Unknown error.',
                style: const TextStyle(
                    color: Colors.white70, fontFamily: 'Consolas', fontSize: 12),
              ),
            ),
          ),
          if (!controller.unsupportedPlatform) ...[
            const SizedBox(height: 16),
            FilledButton(
              onPressed: controller.start,
              child: const Text('Try again'),
            ),
          ],
        ],
      ),
    );
  }
}
