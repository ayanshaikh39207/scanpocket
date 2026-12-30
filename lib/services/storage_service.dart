import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../core/constants/app_constants.dart';

/// Manages ScanPocket's strictly local filesystem layout and safe temp cleanup.
class StorageService {
  StorageService({Directory? rootOverride}) : _rootOverride = rootOverride;

  final Directory? _rootOverride;
  Directory? _rootDir;

  Future<Directory> get rootDir async {
    if (_rootDir != null) return _rootDir!;
    final base = _rootOverride ?? await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(base.path, 'scanpocket_vault'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _rootDir = dir;
    return dir;
  }

  Future<Directory> get originalsDir async => _subDir('originals');
  Future<Directory> get processedDir async => _subDir('processed');
  Future<Directory> get thumbnailsDir async => _subDir('thumbnails');
  Future<Directory> get signaturesDir async => _subDir('signatures');
  Future<Directory> get exportsDir async => _subDir('exports');
  Future<Directory> get tessdataDir async => _subDir(AppConstants.tessdataFolderName);

  Future<Directory> get tempDir async {
    final base = _rootOverride ?? await getTemporaryDirectory();
    final dir = Directory(p.join(base.path, 'scanpocket_tmp'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<Directory> _subDir(String name) async {
    final root = await rootDir;
    final dir = Directory(p.join(root.path, name));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<String> copyIntoOriginals(String sourcePath, String id) async {
    final dir = await originalsDir;
    final ext = p.extension(sourcePath).isEmpty ? '.jpg' : p.extension(sourcePath);
    final target = p.join(dir.path, '${id}_orig$ext');
    final copied = await File(sourcePath).copy(target);
    return copied.path;
  }

  Future<String> saveProcessedBytes(List<int> bytes, String id, {String ext = '.jpg'}) async {
    final dir = await processedDir;
    final target = p.join(dir.path, '${id}_${DateTime.now().microsecondsSinceEpoch}$ext');
    final file = File(target);
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  Future<String> saveThumbnailBytes(List<int> bytes, String id) async {
    final dir = await thumbnailsDir;
    final target = p.join(dir.path, '${id}_thumb.jpg');
    final file = File(target);
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  Future<String> saveSignatureBytes(List<int> bytes, String id) async {
    final dir = await signaturesDir;
    final target = p.join(dir.path, '$id.png');
    final file = File(target);
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  Future<String> saveTempBytes(List<int> bytes, String fileName) async {
    final dir = await tempDir;
    final file = File(p.join(dir.path, fileName));
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  Future<String> saveExportBytes(List<int> bytes, String fileName) async {
    final dir = await exportsDir;
    final file = File(p.join(dir.path, fileName));
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  Future<void> deleteFileIfExists(String? path) async {
    if (path == null || path.isEmpty) return;
    try {
      final f = File(path);
      if (await f.exists()) {
        await f.delete();
      }
    } catch (_) {
      // Ignore missing/already-removed files safely.
    }
  }

  Future<int> fileSize(String? path) async {
    if (path == null || path.isEmpty) return 0;
    try {
      final f = File(path);
      if (await f.exists()) return await f.length();
    } catch (_) {}
    return 0;
  }

  Future<int> directorySize(Directory dir) async {
    if (!await dir.exists()) return 0;
    int total = 0;
    try {
      await for (final entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is File) {
          total += await entity.length();
        }
      }
    } catch (_) {}
    return total;
  }

  Future<int> getDocumentsStorageBytes() async {
    final root = await rootDir;
    return directorySize(root);
  }

  Future<int> getTempStorageBytes() async {
    final dir = await tempDir;
    final exports = await exportsDir;
    return (await directorySize(dir)) + (await directorySize(exports));
  }

  /// Securely removes temporary working files and stale cached exports.
  Future<int> clearTempFiles() async {
    int freed = 0;
    for (final dir in <Directory>[await tempDir, await exportsDir]) {
      if (await dir.exists()) {
        await for (final entity in dir.list(recursive: false, followLinks: false)) {
          try {
            if (entity is File) {
              freed += await entity.length();
              await entity.delete();
            } else if (entity is Directory) {
              freed += await directorySize(entity);
              await entity.delete(recursive: true);
            }
          } catch (_) {}
        }
      }
    }
    return freed;
  }

  Future<String> getDatabasePath() async {
    final root = await rootDir;
    return p.join(root.path, AppConstants.dbName);
  }

  Future<bool> hasTessdataModel(String isoCode) async {
    final dir = await tessdataDir;
    final f = File(p.join(dir.path, '$isoCode.traineddata'));
    return await f.exists() && await f.length() > 1024;
  }

  Future<String> tessdataPath() async => (await tessdataDir).path;
}
