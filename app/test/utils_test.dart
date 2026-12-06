import 'package:flutter_test/flutter_test.dart';
import 'package:smart_file_organizer/models.dart';
import 'package:smart_file_organizer/utils.dart';

void main() {
  group('utils', () {
    test('formatBytes', () {
      expect(formatBytes(0), '0 B');
      expect(formatBytes(1023), '1023 B');
      expect(formatBytes(1024), '1.0 KB');
      expect(formatBytes(1536), '1.5 KB');
      expect(formatBytes(10 * 1024), '10 KB');
      expect(formatBytes(1024 * 1024), '1.0 MB');
      expect(formatBytes(5 * 1024 * 1024 * 1024), '5.0 GB');
    });

    test('plural', () {
      expect(plural(1, 'file'), '1 file');
      expect(plural(2, 'file'), '2 files');
      expect(plural(0, 'file'), '0 files');
      expect(plural(2, 'copy', 'copies'), '2 copies');
    });

    test('baseName handles Windows and POSIX paths', () {
      expect(baseName(r'C:\Users\me\Downloads'), 'Downloads');
      expect(baseName(r'C:\Users\me\Downloads\'), 'Downloads');
      expect(baseName('/home/me/Downloads/'), 'Downloads');
      expect(baseName('Downloads'), 'Downloads');
    });

    test('formatDateTime falls back to the raw text', () {
      expect(formatDateTime('not a date'), 'not a date');
      expect(formatDateTime('2026-11-13T10:42:00+00:00').contains('2026'), isTrue);
    });

    test('skipReasonLabel never returns an empty label', () {
      for (final r in [
        'hidden', 'system_file', 'ignored_type', 'unknown_type',
        'symlink', 'unreadable', 'blocked', 'something_new'
      ]) {
        expect(skipReasonLabel(r, 2).isNotEmpty, isTrue);
      }
    });
  });

  group('models', () {
    test('parse a real analyze payload', () {
      final a = Analysis.fromJson({
        'folder': '/x',
        'total_count': 3,
        'total_size': 2048,
        'renamed_count': 1,
        'categories': [
          {'category': 'Images', 'count': 2, 'size': 1024},
          {'category': 'Others', 'count': 1, 'size': 1024},
        ],
        'items': [
          {
            'name': 'a.jpg',
            'category': 'Images',
            'size': 10,
            'final_name': 'a (1).jpg',
            'renamed': true,
          }
        ],
        'items_truncated': false,
        'skipped_counts': {'hidden': 2, 'unknown_type': 1},
      });
      expect(a.totalCount, 3);
      expect(a.categories.first.category, 'Images');
      expect(a.items.single.renamed, isTrue);
      expect(a.skippedTotal, 3);
    });

    test('parsing tolerates missing and odd fields', () {
      final a = Analysis.fromJson({'total_count': 'x', 'categories': 5});
      expect(a.totalCount, 0);
      expect(a.categories, isEmpty);
      final c = AppConfig.fromJson({});
      expect(c.ignoreHidden, isTrue);
      expect(c.theme, 'system');
      expect(c.unknownHandling, 'others');
    });

    test('progress fraction', () {
      expect(const Progress(phase: 'p', done: 5, total: 10, current: '').fraction, 0.5);
      expect(const Progress(phase: 'p', done: 0, total: 0, current: '').fraction, isNull);
    });

    test('history entry undo availability', () {
      HistoryEntry e(bool undone, int moves) => HistoryEntry(
          id: 'i', createdAt: '', folder: '', moved: 1, failed: 0,
          bytes: 0, cancelled: false, undone: undone, moveCount: moves);
      expect(e(false, 3).canUndo, isTrue);
      expect(e(true, 3).canUndo, isFalse);
      expect(e(false, 0).canUndo, isFalse);
    });
  });
}
