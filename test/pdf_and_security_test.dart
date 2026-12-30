import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:scanpocket/core/utils/formatters.dart';
import 'package:scanpocket/core/utils/page_sizes.dart';
import 'package:scanpocket/models/scan_models.dart';
import 'package:scanpocket/services/backup_service.dart';
import 'package:scanpocket/services/database_service.dart';
import 'package:scanpocket/services/pdf_security_service.dart';
import 'package:scanpocket/services/pdf_service.dart';
import 'package:scanpocket/services/security_service.dart';
import 'package:scanpocket/services/storage_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  group('PDF generation & RC4-128 encryption', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('scanpocket_pdf_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('RC4 cipher round-trip matches original plaintext', () {
      final key = Uint8List.fromList(utf8.encode('ScanPocketKey123'));
      final plain = Uint8List.fromList(utf8.encode('Confidential document payload'));
      final cipher = PdfSecurityService.rc4(key, plain);
      expect(cipher, isNot(equals(plain)));
      final decrypted = PdfSecurityService.rc4(key, cipher);
      expect(decrypted, equals(plain));
    });

    test('buildPdfFromImages builds valid PDF across all standard & custom page sizes', () async {
      final sampleImg = img.Image(width: 200, height: 300);
      img.fill(sampleImg, color: img.ColorRgb8(240, 244, 248));
      final imgPath = '${tempDir.path}/sample.jpg';
      await File(imgPath).writeAsBytes(img.encodeJpg(sampleImg));

      final pdfService = PdfService();
      for (final size in PdfPageSizePreset.values) {
        final bytes = await pdfService.buildPdfFromImages(
          imagePaths: [imgPath],
          ocrTexts: const ['Hello ScanPocket invoice 12345'],
          options: PdfExportOptions(
            fileName: 'Test_${size.name}',
            pageSize: size,
            customWidthMm: 180,
            customHeightMm: 260,
            searchableOcr: true,
          ),
        );
        final header = ascii.decode(bytes.sublist(0, 5));
        expect(header, equals('%PDF-'));
        final tail = latin1.decode(bytes.sublist(bytes.length - 16));
        expect(tail, contains('%%EOF'));
      }
    });

    test('encrypted PDF contains Standard RC4-128 /Encrypt dictionary and /ID', () async {
      final sampleImg = img.Image(width: 180, height: 240);
      img.fill(sampleImg, color: img.ColorRgb8(255, 255, 255));
      final imgPath = '${tempDir.path}/secret.jpg';
      await File(imgPath).writeAsBytes(img.encodeJpg(sampleImg));

      final pdfService = PdfService();
      final encBytes = await pdfService.buildPdfFromImages(
        imagePaths: [imgPath],
        options: const PdfExportOptions(
          fileName: 'LockedDoc',
          userPassword: 'my-secret-password',
          ownerPassword: 'owner-password',
        ),
      );
      final text = latin1.decode(encBytes);
      expect(text, startsWith('%PDF-1.4'));
      expect(text, contains('/Filter /Standard'));
      expect(text, contains('/V 2'));
      expect(text, contains('/R 3'));
      expect(text, contains('/Length 128'));
      expect(text, contains('/Encrypt '));
      expect(text, contains('/ID ['));
      expect(text, contains('%%EOF'));
    });
  });

  group('Security & formatting utilities', () {
    test('salted SHA-256 PIN hashing is deterministic per salt and differs across salts', () {
      final s1 = SecurityService.generateSalt();
      final s2 = SecurityService.generateSalt();
      final h1 = SecurityService.hashPin('4821', s1);
      expect(h1, equals(SecurityService.hashPin('4821', s1)));
      expect(h1, isNot(equals(SecurityService.hashPin('4821', s2))));
      expect(h1, isNot(equals(SecurityService.hashPin('1234', s1))));
    });

    test('Formatters handle sizes and sanitize unsafe filenames', () {
      expect(Formatters.fileSize(0), '0 B');
      expect(Formatters.fileSize(512), '512 B');
      expect(Formatters.fileSize(2048), '2.0 KB');
      expect(Formatters.fileSize(5 * 1024 * 1024), '5.00 MB');
      expect(Formatters.sanitizeFileName('a/b:c*d?e'), 'a_b_c_d_e');
    });
  });

  group('Offline ZIP backup & restore', () {
    test('backup archive captures DB and vault files and restores cleanly', () async {
      final dir1 = await Directory.systemTemp.createTemp('sp_bk_src_');
      final dir2 = await Directory.systemTemp.createTemp('sp_bk_dst_');
      try {
        final storage1 = StorageService(rootOverride: dir1);
        final db1 = DatabaseService(factory: databaseFactoryFfi);
        await db1.init(await storage1.getDatabasePath());

        final now = DateTime.now();
        await db1.insertFolder(FolderModel(
          id: 'f1',
          name: 'Tax 2026',
          colorValue: 0xFF2563EB,
          createdAt: now,
          updatedAt: now,
        ));
        await db1.insertDocument(DocumentModel(
          id: 'd1',
          title: 'Receipt #1',
          folderId: 'f1',
          pageCount: 1,
          createdAt: now,
          updatedAt: now,
        ));
        await db1.close();

        final backup1 = BackupService(storageService: storage1, databaseService: db1);
        final zipBytes = await backup1.createBackupArchive();
        expect(zipBytes.isNotEmpty, isTrue);

        final storage2 = StorageService(rootOverride: dir2);
        final db2 = DatabaseService(factory: databaseFactoryFfi);
        final backup2 = BackupService(storageService: storage2, databaseService: db2);
        final restoredCount = await backup2.restoreFromArchiveBytes(zipBytes);
        expect(restoredCount, greaterThan(0));

        final restoredDocs = await db2.getDocuments();
        expect(restoredDocs.length, 1);
        expect(restoredDocs.first.title, 'Receipt #1');
        await db2.close();
      } finally {
        await dir1.delete(recursive: true);
        await dir2.delete(recursive: true);
      }
    });
  });
}
