import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import '../core/utils/formatters.dart';
import 'database_service.dart';
import 'storage_service.dart';

/// Creates and restores complete offline `.zip` backups of the ScanPocket vault
/// (SQLite database + originals + processed images + thumbnails + signatures).
class BackupService {
  BackupService({
    required this.storageService,
    required this.databaseService,
  });

  final StorageService storageService;
  final DatabaseService databaseService;

  Future<Uint8List> createBackupArchive() async {
    final root = await storageService.rootDir;
    final archive = Archive();

    await for (final entity in root.list(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final rel = p.relative(entity.path, from: root.path);
      // Skip temporary export cache inside backups.
      if (rel.startsWith('exports${p.separator}') || rel.startsWith('exports/')) {
        continue;
      }
      final bytes = await entity.readAsBytes();
      archive.addFile(ArchiveFile(rel.replaceAll('\\', '/'), bytes.length, bytes));
    }

    final encoded = ZipEncoder().encode(archive);
    return Uint8List.fromList(encoded);
  }

  Future<String> createBackupFile() async {
    final bytes = await createBackupArchive();
    final name = 'ScanPocket_Backup_${Formatters.fileStamp()}.zip';
    return storageService.saveExportBytes(bytes, name);
  }

  Future<int> restoreFromArchiveBytes(Uint8List zipBytes) async {
    final archive = ZipDecoder().decodeBytes(zipBytes);
    final root = await storageService.rootDir;
    await databaseService.close();

    var restoredFiles = 0;
    for (final entry in archive) {
      if (!entry.isFile) continue;
      // Guard against zip-slip path traversal.
      final normalized = p.normalize(entry.name);
      if (normalized.startsWith('..') || p.isAbsolute(normalized)) continue;

      final target = File(p.join(root.path, normalized));
      await target.parent.create(recursive: true);
      final content = entry.content;
      await target.writeAsBytes(content, flush: true);
      restoredFiles++;
    }

    final dbPath = await storageService.getDatabasePath();
    await databaseService.init(dbPath);
    return restoredFiles;
  }
}
