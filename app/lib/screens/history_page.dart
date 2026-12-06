import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../models.dart';
import '../utils.dart';
import '../widgets/panel.dart';

class HistoryPage extends StatelessWidget {
  const HistoryPage({super.key, required this.controller});

  final AppController controller;

  Future<bool> _confirm(BuildContext context,
      {required String title, required String body, required String action}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true), child: Text(action)),
        ],
      ),
    );
    return ok == true;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final entries = controller.history;
        return ListView(
          padding: EdgeInsets.all(MediaQuery.of(context).size.width < 500 ? 14 : 24),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 880),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text('History',
                              style: theme.textTheme.headlineSmall
                                  ?.copyWith(fontWeight: FontWeight.w600)),
                        ),
                        if (entries.isNotEmpty)
                          TextButton.icon(
                            onPressed: controller.isBusy
                                ? null
                                : () async {
                                    final ok = await _confirm(
                                      context,
                                      title: 'Clear history?',
                                      body:
                                          'Your files stay where they are, but these runs can no longer be undone.',
                                      action: 'Clear history',
                                    );
                                    if (ok) await controller.clearHistory();
                                  },
                            icon: const Icon(Icons.delete_outline),
                            label: const Text('Clear history'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Each run can be undone while it is listed here. The last 25 runs are kept.',
                      style: theme.textTheme.bodyMedium
                          ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: 20),
                    if (controller.busy == Busy.undoing)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 16),
                        child: LinearProgressIndicator(minHeight: 4),
                      ),
                    if (entries.isEmpty)
                      Panel(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('No runs yet',
                                style: theme.textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w600)),
                            const SizedBox(height: 4),
                            Text(
                              'After you organize a folder, the run appears here so you can undo it.',
                              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                    for (final e in entries)
                      _EntryTile(
                        entry: e,
                        busy: controller.isBusy,
                        onUndo: () async {
                          final ok = await _confirm(
                            context,
                            title: 'Undo this run?',
                            body:
                                '${plural(e.moveCount, 'file')} will go back to where '
                                '${e.moveCount == 1 ? 'it was' : 'they were'} in "${baseName(e.folder)}". '
                                'Files that were deleted since are skipped.',
                            action: 'Undo run',
                          );
                          if (ok) await controller.undo(e.id);
                        },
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

class _EntryTile extends StatelessWidget {
  const _EntryTile({required this.entry, required this.busy, required this.onUndo});

  final HistoryEntry entry;
  final bool busy;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final notes = <String>[
      'Moved ${plural(entry.moved, 'file')} (${formatBytes(entry.bytes)})',
      if (entry.failed > 0) '${entry.failed} failed',
      if (entry.cancelled) 'stopped early',
    ];
    return Panel(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(baseName(entry.folder),
                    style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
                Text(entry.folder,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(color: muted)),
                const SizedBox(height: 6),
                Text('${formatDateTime(entry.createdAt)}. ${notes.join(', ')}.'),
              ],
            ),
          ),
          const SizedBox(width: 12),
          if (entry.undone)
            const Chip(label: Text('Undone'), visualDensity: VisualDensity.compact)
          else if (entry.canUndo)
            OutlinedButton.icon(
              onPressed: busy ? null : onUndo,
              icon: const Icon(Icons.undo),
              label: const Text('Undo'),
            ),
        ],
      ),
    );
  }
}
