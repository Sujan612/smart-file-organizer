import 'dart:async';

import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../widgets/app_logo.dart';
import 'history_page.dart';
import 'organize_page.dart';
import 'settings_page.dart';

/// Navigation frame: a side rail on wide windows, a bottom bar on narrow ones.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.controller});

  final AppController controller;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;
  StreamSubscription<String>? _messages;

  @override
  void initState() {
    super.initState();
    _messages = widget.controller.messages.listen(_showMessage);
  }

  @override
  void dispose() {
    _messages?.cancel();
    super.dispose();
  }

  void _showMessage(String text) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(
      content: Text(text),
      behavior: SnackBarBehavior.floating,
      margin: const EdgeInsets.fromLTRB(24, 0, 24, 24),
      duration: const Duration(seconds: 5),
    ));
  }

  static const _destinations = [
    (Icons.folder_copy_outlined, Icons.folder_copy, 'Organize'),
    (Icons.history, Icons.history, 'History'),
    (Icons.tune, Icons.tune, 'Settings'),
  ];

  @override
  Widget build(BuildContext context) {
    final pages = IndexedStack(
      index: _index,
      children: [
        OrganizePage(controller: widget.controller),
        HistoryPage(controller: widget.controller),
        SettingsPage(controller: widget.controller),
      ],
    );
    final size = MediaQuery.of(context).size;
    final wide = size.width >= 760 && size.height >= 440;

    if (!wide) {
      return Scaffold(
        body: SafeArea(child: pages),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _index,
          onDestinationSelected: (i) => setState(() => _index = i),
          destinations: [
            for (final d in _destinations)
              NavigationDestination(
                  icon: Icon(d.$1), selectedIcon: Icon(d.$2), label: d.$3),
          ],
        ),
      );
    }

    return Scaffold(
      body: Row(
        children: [
          NavigationRail(
            selectedIndex: _index,
            onDestinationSelected: (i) => setState(() => _index = i),
            labelType: NavigationRailLabelType.all,
            leading: const Padding(
              padding: EdgeInsets.only(top: 20, bottom: 16),
              child: AppLogo(size: 44),
            ),
            destinations: [
              for (final d in _destinations)
                NavigationRailDestination(
                    icon: Icon(d.$1), selectedIcon: Icon(d.$2), label: Text(d.$3)),
            ],
          ),
          const VerticalDivider(width: 1),
          Expanded(child: pages),
        ],
      ),
    );
  }
}
