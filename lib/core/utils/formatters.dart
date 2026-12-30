import 'package:intl/intl.dart';

/// Human-readable formatting helpers for file sizes and timestamps.
class Formatters {
  Formatters._();

  static final DateFormat _shortDate = DateFormat('MMM d, y');
  static final DateFormat _dateTime = DateFormat('MMM d, y • HH:mm');
  static final DateFormat _fileStamp = DateFormat('yyyyMMdd_HHmmss');

  static String fileSize(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    final kb = bytes / 1024;
    if (kb < 1024) return '${kb.toStringAsFixed(kb < 10 ? 1 : 0)} KB';
    final mb = kb / 1024;
    if (mb < 1024) return '${mb.toStringAsFixed(mb < 10 ? 2 : 1)} MB';
    final gb = mb / 1024;
    return '${gb.toStringAsFixed(2)} GB';
  }

  static String shortDate(DateTime dt) => _shortDate.format(dt);

  static String dateTime(DateTime dt) => _dateTime.format(dt);

  static String fileStamp([DateTime? dt]) => _fileStamp.format(dt ?? DateTime.now());

  static String relativeDate(DateTime dt) {
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays == 1) return 'Yesterday';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    return _shortDate.format(dt);
  }

  static String sanitizeFileName(String raw) {
    final cleaned = raw.trim().replaceAll(RegExp(r'[\\/:*?"<>|]+'), '_');
    final collapsed = cleaned.replaceAll(RegExp(r'\s+'), ' ').trim();
    return collapsed.isEmpty ? 'ScanPocket_${fileStamp()}' : collapsed;
  }
}
