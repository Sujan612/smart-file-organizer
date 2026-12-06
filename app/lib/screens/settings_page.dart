import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../widgets/app_logo.dart';
import '../widgets/panel.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _ignoreInput = TextEditingController();
  final _ruleExt = TextEditingController();
  final _ruleCategory = TextEditingController();

  AppController get c => widget.controller;

  @override
  void dispose() {
    _ignoreInput.dispose();
    _ruleExt.dispose();
    _ruleCategory.dispose();
    super.dispose();
  }

  Future<void> _addIgnored() async {
    final text = _ignoreInput.text.trim();
    if (text.isEmpty) return;
    final ok = await c.saveConfig({
      'ignored_extensions': [...c.config.ignoredExtensions, text],
    });
    if (ok) _ignoreInput.clear();
  }

  Future<void> _addRule() async {
    final ext = _ruleExt.text.trim();
    final category = _ruleCategory.text.trim();
    if (ext.isEmpty || category.isEmpty) return;
    final ok = await c.saveConfig({
      'custom_rules': {...c.config.customRules, ext: category},
    });
    if (ok) {
      _ruleExt.clear();
      _ruleCategory.clear();
    }
  }

  Future<void> _reset() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Reset settings?'),
        content: const Text(
            'Theme, ignored types and custom rules go back to their defaults. History is kept.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Reset settings')),
        ],
      ),
    );
    if (ok == true) await c.resetConfig();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final compact = MediaQuery.of(context).size.width < 520;
    final titleStyle =
        theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600);

    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final cfg = c.config;
        return ListView(
          padding: EdgeInsets.all(MediaQuery.of(context).size.width < 500 ? 14 : 24),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 880),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Settings',
                        style: theme.textTheme.headlineSmall
                            ?.copyWith(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 20),
                    Panel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Appearance', style: titleStyle),
                          const SizedBox(height: 12),
                          SegmentedButton<String>(
                            showSelectedIcon: !compact,
                            segments: [
                              ButtonSegment(
                                  value: 'system',
                                  label: const Text('System'),
                                  icon: compact ? null : const Icon(Icons.brightness_auto)),
                              ButtonSegment(
                                  value: 'light',
                                  label: const Text('Light'),
                                  icon: compact ? null : const Icon(Icons.light_mode_outlined)),
                              ButtonSegment(
                                  value: 'dark',
                                  label: const Text('Dark'),
                                  icon: compact ? null : const Icon(Icons.dark_mode_outlined)),
                            ],
                            selected: {cfg.theme},
                            onSelectionChanged: (s) => c.saveConfig({'theme': s.first}),
                          ),
                        ],
                      ),
                    ),
                    Panel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Organizing', style: titleStyle),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Leave hidden files alone'),
                            subtitle: const Text(
                                'Hidden and system-flagged files are never moved.'),
                            value: cfg.ignoreHidden,
                            onChanged: (v) => c.saveConfig({'ignore_hidden': v}),
                          ),
                          const SizedBox(height: 8),
                          const Text('Files of unknown type'),
                          const SizedBox(height: 8),
                          SegmentedButton<String>(
                            showSelectedIcon: !compact,
                            segments: [
                              ButtonSegment(
                                  value: 'others',
                                  label: Text(compact ? 'Others' : 'Move to Others')),
                              ButtonSegment(
                                  value: 'skip',
                                  label: Text(compact ? 'Leave' : 'Leave in place')),
                            ],
                            selected: {cfg.unknownHandling},
                            onSelectionChanged: (s) =>
                                c.saveConfig({'unknown_handling': s.first}),
                          ),
                        ],
                      ),
                    ),
                    Panel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Ignored file types', style: titleStyle),
                          const SizedBox(height: 4),
                          Text(
                            'Files with these extensions are never moved. Unfinished downloads are ignored by default.',
                            style: TextStyle(color: muted),
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final ext in cfg.ignoredExtensions)
                                InputChip(
                                  label: Text(ext),
                                  onDeleted: () => c.saveConfig({
                                    'ignored_extensions': [
                                      for (final e in cfg.ignoredExtensions)
                                        if (e != ext) e
                                    ],
                                  }),
                                ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 12,
                            runSpacing: 12,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              SizedBox(
                                width: 200,
                                child: TextField(
                                  controller: _ignoreInput,
                                  decoration: const InputDecoration(
                                      labelText: 'Extension', hintText: '.bak', isDense: true),
                                  onSubmitted: (_) => _addIgnored(),
                                ),
                              ),
                              FilledButton.tonal(
                                  onPressed: _addIgnored, child: const Text('Add')),
                            ],
                          ),
                        ],
                      ),
                    ),
                    Panel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Custom rules', style: titleStyle),
                          const SizedBox(height: 4),
                          Text(
                            'Send an extension to a folder of your choice. Custom rules win over the built-in ones.',
                            style: TextStyle(color: muted),
                          ),
                          const SizedBox(height: 8),
                          for (final e in cfg.customRules.entries)
                            ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text('${e.key}  goes to  ${e.value}'),
                              trailing: IconButton(
                                tooltip: 'Remove rule',
                                icon: const Icon(Icons.close),
                                onPressed: () => c.saveConfig({
                                  'custom_rules': {
                                    for (final r in cfg.customRules.entries)
                                      if (r.key != e.key) r.key: r.value
                                  },
                                }),
                              ),
                            ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 12,
                            runSpacing: 12,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              SizedBox(
                                width: 160,
                                child: TextField(
                                  controller: _ruleExt,
                                  decoration: const InputDecoration(
                                      labelText: 'Extension', hintText: '.psd', isDense: true),
                                ),
                              ),
                              SizedBox(
                                width: 220,
                                child: TextField(
                                  controller: _ruleCategory,
                                  decoration: const InputDecoration(
                                      labelText: 'Folder name',
                                      hintText: 'Design work',
                                      isDense: true),
                                  onSubmitted: (_) => _addRule(),
                                ),
                              ),
                              FilledButton.tonal(
                                  onPressed: _addRule, child: const Text('Add rule')),
                            ],
                          ),
                        ],
                      ),
                    ),
                    Panel(
                      child: Theme(
                        data: theme.copyWith(dividerColor: Colors.transparent),
                        child: ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          childrenPadding: EdgeInsets.zero,
                          title: Text('Built-in folders (${c.categories.length})',
                              style: titleStyle),
                          subtitle: const Text('Which extensions go where'),
                          children: [
                            for (final e in c.categories.entries)
                              Padding(
                                padding: const EdgeInsets.symmetric(vertical: 6),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    SizedBox(
                                      width: 130,
                                      child: Text(e.key,
                                          style: const TextStyle(fontWeight: FontWeight.w600)),
                                    ),
                                    Expanded(
                                      child: Text(e.value.join('  '),
                                          style: TextStyle(color: muted)),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    Panel(
                      child: Row(
                        children: [
                          const AppLogo(size: 44),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Smart File Organizer', style: titleStyle),
                                Text(
                                  'Version ${c.engineVersion.isEmpty ? '1.0.0' : c.engineVersion}',
                                  style: TextStyle(color: muted),
                                ),
                                if (c.dataDir.isNotEmpty)
                                  SelectableText('Settings and history: ${c.dataDir}',
                                      style: theme.textTheme.bodySmall?.copyWith(color: muted)),
                              ],
                            ),
                          ),
                          if (!compact) ...[
                            const SizedBox(width: 12),
                            OutlinedButton(
                                onPressed: _reset, child: const Text('Reset settings')),
                          ],
                        ],
                      ),
                    ),
                    if (compact)
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton(
                            onPressed: _reset, child: const Text('Reset settings')),
                      ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
