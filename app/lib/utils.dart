/// Small pure helpers (no Flutter imports so they are trivially testable).

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  const units = ['KB', 'MB', 'GB', 'TB'];
  double value = bytes / 1024;
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final text = value < 10 ? value.toStringAsFixed(1) : value.toStringAsFixed(0);
  return '$text ${units[unit]}';
}

String plural(int count, String singular, [String? pluralForm]) =>
    '$count ${count == 1 ? singular : (pluralForm ?? '${singular}s')}';

/// Last path segment, for both `C:\a\b` and `/a/b`.
String baseName(String path) {
  final trimmed = path.replaceAll(RegExp(r'[\\/]+$'), '');
  final i = trimmed.lastIndexOf(RegExp(r'[\\/]'));
  return i < 0 ? trimmed : trimmed.substring(i + 1);
}

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

String formatDateTime(String iso) {
  final parsed = DateTime.tryParse(iso);
  if (parsed == null) return iso;
  final d = parsed.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.day} ${_months[d.month - 1]} ${d.year}, ${two(d.hour)}:${two(d.minute)}';
}

/// Plain-language labels for the reasons the engine leaves a file alone.
String skipReasonLabel(String reason, int count) {
  final noun = count == 1 ? 'file' : 'files';
  switch (reason) {
    case 'hidden':
      return 'hidden $noun left alone';
    case 'system_file':
      return 'system $noun left alone';
    case 'ignored_type':
      return '$noun ignored (unfinished downloads or ignored types)';
    case 'unknown_type':
      return '$noun of unknown type left in place';
    case 'symlink':
      return count == 1 ? 'link left alone' : 'links left alone';
    case 'unreadable':
      return count == 1 ? 'item could not be read' : 'items could not be read';
    case 'blocked':
      return '$noun blocked by a file named like a category folder';
    default:
      return '$noun skipped';
  }
}
