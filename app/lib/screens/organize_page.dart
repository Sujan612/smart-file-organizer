import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../models.dart';
import '../theme.dart';
import '../utils.dart';
import '../widgets/panel.dart';

class OrganizePage extends StatefulWidget {
  const OrganizePage({super.key, required this.controller});

  final AppController controller;

  @override
  State<OrganizePage> createState() => _OrganizePageState();
}

class _OrganizePageState extends State<OrganizePage> {
  late final TextEditingController _path =
      TextEditingController(text: widget.controller.folder);

  AppController get c => widget.controller;

  @override
  void dispose() {
    _path.dispose();
    super.dispose();
  }

  void _choose(String path) {
    _path.text = path;
    _path.selection = TextSelection.collapsed(offset: path.length);
    c.setFolder(path);
  }

  Future<void> _browse() async {
    try {
      final picked =
          await FilePicker.platform.getDirectoryPath(dialogTitle: 'Choose a folder to organize');
      if (picked != null) _choose(picked);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Could not open the folder dialog: $e')));
    }
  }

  /// Web: browsers can't read or move a folder, so the user picks files to preview.
  Future<void> _pickFiles() async {
    try {
      final picked = await FilePicker.platform
          .pickFiles(allowMultiple: true, withData: false);
      if (picked == null || picked.files.isEmpty) return;
      await c.analyzeFiles([
        for (final f in picked.files) {'name': f.name, 'size': f.size},
      ]);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Could not open the file dialog: $e')));
    }
  }

  Future<void> _confirmOrganize() async {
    final a = c.analysis;
    if (a == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Move ${plural(a.totalCount, 'file')}?'),
        content: Text(
          'Files in "${baseName(a.folder)}" will be sorted into category folders. '
          'Nothing is overwritten, and you can undo this from History.',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Move files')),
        ],
      ),
    );
    if (ok == true) await c.organize();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final busy = c.isBusy;
        return ListView(
          padding: EdgeInsets.all(MediaQuery.of(context).size.width < 500 ? 14 : 24),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 880),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Organize a folder',
                        style: Theme.of(context)
                            .textTheme
                            .headlineSmall
                            ?.copyWith(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 4),
                    Text(
                      c.previewOnly
                          ? 'Choose files to see where each one would go.'
                          : 'Choose a folder and preview what will move. Nothing changes until you confirm.',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: 20),
                    if (c.previewOnly)
                      _previewPanel(context, busy)
                    else
                      _folderPanel(context, busy),
                    if (c.busy == Busy.analyzing) _analyzingPanel(),
                    if (c.busy == Busy.organizing || c.busy == Busy.undoing)
                      _ProgressPanel(controller: c),
                    if (!busy && c.analysis != null)
                      _AnalysisPanel(controller: c, onConfirm: _confirmOrganize),
                    if (!busy && c.lastResult != null) _ResultPanel(controller: c),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _folderPanel(BuildContext context, bool busy) {
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _path,
                  enabled: !busy,
                  decoration: const InputDecoration(
                    labelText: 'Folder',
                    hintText: r'C:\Users\you\Downloads',
                    prefixIcon: Icon(Icons.folder_open_outlined),
                  ),
                  onChanged: c.setFolder,
                  onSubmitted: (_) => c.analyze(),
                ),
              ),
              const SizedBox(width: 12),
              FilledButton.tonalIcon(
                onPressed: busy ? null : _browse,
                icon: const Icon(Icons.folder_open),
                label: const Text('Browse'),
              ),
            ],
          ),
          if (c.quickFolders.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final q in c.quickFolders)
                  ActionChip(
                    avatar: const Icon(Icons.folder_outlined, size: 18),
                    label: Text(q.label),
                    onPressed: busy ? null : () => _choose(q.path),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Include subfolders'),
            subtitle: const Text(
                'Files inside subfolders are moved up into the category folders.'),
            value: c.config.includeSubfolders,
            onChanged: busy
                ? null
                : (v) => c.saveConfig({'include_subfolders': v}),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: busy || c.folder.trim().isEmpty ? null : c.analyze,
            icon: const Icon(Icons.search),
            label: const Text('Preview changes'),
          ),
        ],
      ),
    );
  }

  Widget _previewPanel(BuildContext context, bool busy) {
    final theme = Theme.of(context);
    return Panel(
      accent: Palette.amber,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Web preview',
              style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text(
            'Browsers cannot move files on your computer. Here you can choose files '
            'and see where each would go. To actually organize them, use the Windows, '
            'macOS, Linux, Android or iOS app.',
            style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: busy ? null : _pickFiles,
            icon: const Icon(Icons.upload_file),
            label: const Text('Choose files to preview'),
          ),
        ],
      ),
    );
  }

  Widget _analyzingPanel() {
    return Panel(
      child: Row(
        children: [
          const SizedBox(
              width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
          const SizedBox(width: 16),
          const Expanded(child: Text('Reading the folder')),
          TextButton(onPressed: c.cancel, child: const Text('Cancel')),
        ],
      ),
    );
  }
}

class _ProgressPanel extends StatelessWidget {
  const _ProgressPanel({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final p = controller.progress;
    final undoing = controller.busy == Busy.undoing;
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            undoing ? 'Restoring files' : 'Moving files',
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 12),
          LinearProgressIndicator(value: p?.fraction, minHeight: 6),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  p == null || p.total == 0
                      ? 'Working'
                      : '${p.done} of ${p.total}'
                          '${p.current.isEmpty ? '' : '  ${p.current}'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              OutlinedButton(
                  onPressed: controller.cancel, child: const Text('Stop')),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Stopping keeps everything already moved, and you can undo it.',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class _AnalysisPanel extends StatelessWidget {
  const _AnalysisPanel({required this.controller, required this.onConfirm});

  final AppController controller;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    final a = controller.analysis!;
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;

    if (a.totalCount == 0) {
      return Panel(
        accent: Palette.teal,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Nothing to organize',
                style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(
              a.skippedTotal == 0
                  ? 'This folder has no loose files.'
                  : '${plural(a.skippedTotal, 'file')} left as they are.',
              style: TextStyle(color: muted),
            ),
            if (a.skippedCounts.isNotEmpty) ...[
              const SizedBox(height: 12),
              _SkippedChips(counts: a.skippedCounts),
            ],
          ],
        ),
      );
    }

    final maxCount = a.categories.fold<int>(1, (m, e) => e.count > m ? e.count : m);
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${plural(a.totalCount, 'file')} ${controller.previewOnly ? 'would' : 'will'} move into '
            '${plural(a.categories.length, 'folder')}',
            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Text(
            '${formatBytes(a.totalSize)} in total.'
            '${a.renamedCount > 0 ? ' ${plural(a.renamedCount, 'file')} will be renamed so nothing is overwritten.' : ''}',
            style: TextStyle(color: muted),
          ),
          const SizedBox(height: 16),
          for (final cat in a.categories) _CategoryRow(stat: cat, maxCount: maxCount),
          if (a.skippedCounts.isNotEmpty) ...[
            const SizedBox(height: 8),
            _SkippedChips(counts: a.skippedCounts),
          ],
          const SizedBox(height: 8),
          Theme(
            data: theme.copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('Show files'),
              children: [
                for (final item in a.items.take(100))
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.circle, size: 10, color: categoryColor(item.category)),
                    title: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                      '${item.category}/${item.finalName}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Text(formatBytes(item.size)),
                  ),
                if (a.totalCount > 100)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text('Showing the first 100 of ${a.totalCount} files.',
                        style: TextStyle(color: muted)),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          if (controller.previewOnly)
            Text(
              'Preview only. Nothing was changed.',
              style: TextStyle(color: muted),
            )
          else
            FilledButton.icon(
              onPressed: onConfirm,
              icon: const Icon(Icons.drive_file_move_outline),
              label: Text('Move ${plural(a.totalCount, 'file')}'),
            ),
        ],
      ),
    );
  }
}

class _CategoryRow extends StatelessWidget {
  const _CategoryRow({required this.stat, required this.maxCount});

  final CategoryStat stat;
  final int maxCount;

  @override
  Widget build(BuildContext context) {
    final color = categoryColor(stat.category);
    final track = Theme.of(context).colorScheme.surfaceContainerHighest;
    final bar = ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: SizedBox(
        height: 10,
        child: Stack(
          children: [
            Positioned.fill(child: ColoredBox(color: track)),
            FractionallySizedBox(
              widthFactor: (stat.count / maxCount).clamp(0.02, 1.0),
              child: ColoredBox(color: color),
            ),
          ],
        ),
      ),
    );
    final amount = '${stat.count}  (${formatBytes(stat.size)})';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth < 420) {
            // Narrow: name and amount on one line, bar underneath.
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(stat.category,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                    const SizedBox(width: 8),
                    Text(amount),
                  ],
                ),
                const SizedBox(height: 4),
                bar,
              ],
            );
          }
          return Row(
            children: [
              SizedBox(
                width: 130,
                child: Text(stat.category,
                    maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              Expanded(child: bar),
              SizedBox(
                width: 130,
                child: Text(amount, textAlign: TextAlign.right),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SkippedChips extends StatelessWidget {
  const _SkippedChips({required this.counts});

  final Map<String, int> counts;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final e in counts.entries)
          Chip(
            visualDensity: VisualDensity.compact,
            label: Text('${e.value} ${skipReasonLabel(e.key, e.value)}'),
          ),
      ],
    );
  }
}

class _ResultPanel extends StatelessWidget {
  const _ResultPanel({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final r = controller.lastResult!;
    final theme = Theme.of(context);
    final headline = r.cancelled
        ? 'Stopped after moving ${plural(r.moved, 'file')}'
        : r.moved == 0 && r.failed == 0
            ? 'Nothing needed moving'
            : 'Moved ${plural(r.moved, 'file')}';
    return Panel(
      accent: r.failed > 0 ? Palette.amber : Palette.teal,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(headline,
              style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text(
            '${formatBytes(r.bytes)} sorted in "${baseName(r.folder)}".'
            '${r.failed > 0 ? ' ${plural(r.failed, 'file')} could not be moved.' : ''}',
            style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
          ),
          if (r.errors.isNotEmpty)
            Theme(
              data: theme.copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('Why some files were not moved'),
                children: [
                  for (final e in r.errors.take(50))
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(e.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(e.error),
                    ),
                ],
              ),
            ),
          const SizedBox(height: 12),
          Row(
            children: [
              if (r.canUndo)
                OutlinedButton.icon(
                  onPressed: () => controller.undo(r.id),
                  icon: const Icon(Icons.undo),
                  label: const Text('Undo'),
                ),
              if (r.canUndo) const SizedBox(width: 8),
              TextButton(onPressed: controller.dismissResult, child: const Text('Done')),
            ],
          ),
        ],
      ),
    );
  }
}
