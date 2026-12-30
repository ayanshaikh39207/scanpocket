import 'dart:io';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scanpocket/app.dart';
import 'package:scanpocket/models/scan_models.dart';
import 'package:scanpocket/providers/app_state_provider.dart';
import 'package:scanpocket/services/database_service.dart';
import 'package:scanpocket/services/storage_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  group('DatabaseService SQLite persistence', () {
    late Directory tempDir;
    late DatabaseService db;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('scanpocket_db_test_');
      db = DatabaseService(factory: databaseFactoryFfi);
      await db.init('${tempDir.path}/test.db');
    });

    tearDown(() async {
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('persists folders, documents, pages, reordering, search, trash, and settings', () async {
      final now = DateTime.now();
      await db.insertFolder(FolderModel(
        id: 'folder-1',
        name: 'Receipts',
        colorValue: 0xFF2563EB,
        createdAt: now,
        updatedAt: now,
      ));

      await db.insertDocument(DocumentModel(
        id: 'doc-1',
        title: 'Invoice Alpha',
        folderId: 'folder-1',
        isFavorite: true,
        createdAt: now,
        updatedAt: now,
      ));

      await db.insertPagesBatch([
        DocumentPageModel(
          id: 'p1',
          documentId: 'doc-1',
          pageOrder: 0,
          originalPath: '/tmp/o1.jpg',
          processedPath: '/tmp/p1.jpg',
          thumbnailPath: '/tmp/t1.jpg',
          sizeBytes: 1200,
          ocrText: 'Electricity Bill January',
          createdAt: now,
          updatedAt: now,
        ),
        DocumentPageModel(
          id: 'p2',
          documentId: 'doc-1',
          pageOrder: 1,
          originalPath: '/tmp/o2.jpg',
          processedPath: '/tmp/p2.jpg',
          thumbnailPath: '/tmp/t2.jpg',
          sizeBytes: 2400,
          ocrText: 'Total Due 420',
          createdAt: now,
          updatedAt: now,
        ),
      ]);

      final doc = await db.getDocumentById('doc-1');
      expect(doc!.pageCount, 2);
      expect(doc.totalSizeBytes, 3600);
      expect(doc.ocrText, contains('Electricity Bill'));

      // Reorder pages.
      await db.reorderPages('doc-1', ['p2', 'p1']);
      final reordered = await db.getPagesForDocument('doc-1');
      expect(reordered.map((p) => p.id).toList(), ['p2', 'p1']);

      // Search by OCR text.
      final found = await db.getDocuments(query: 'Electricity');
      expect(found.length, 1);
      expect(found.first.id, 'doc-1');

      // Soft delete -> Trash -> Restore.
      await db.softDeleteDocument('doc-1');
      expect((await db.getDocuments()).length, 0);
      expect((await db.getDocuments(onlyDeleted: true)).length, 1);
      await db.restoreDocument('doc-1');
      expect((await db.getDocuments()).length, 1);

      // Save & reload draft recovery.
      await db.saveScanDraft(ScanSessionDraft(
        id: 'draft-1',
        imagePaths: ['/tmp/scan1.jpg', '/tmp/scan2.jpg'],
        updatedAt: now,
      ));
      final draft = await db.getLatestScanDraft();
      expect(draft?.imagePaths.length, 2);
      await db.clearScanDraft('draft-1');
      expect(await db.getLatestScanDraft(), isNull);

      // Settings persistence.
      await db.saveSettings(const AppSettings(
        themeMode: AppThemeMode.dark,
        defaultOcrLanguage: OcrLanguage.hindi,
        autoCaptureEnabled: true,
      ));
      final loaded = await db.loadSettings();
      expect(loaded.themeMode, AppThemeMode.dark);
      expect(loaded.defaultOcrLanguage, OcrLanguage.hindi);
      expect(loaded.autoCaptureEnabled, isTrue);
    });
  });

  group('ScanPocket widget smoke tests', () {
    testWidgets('renders Home, Files, Tools, and Settings navigation cleanly', (tester) async {
      late Directory dir;
      late AppStateProvider provider;
      await tester.runAsync(() async {
        dir = await Directory.systemTemp.createTemp('scanpocket_widget_');
        provider = AppStateProvider(
          storageService: StorageService(rootOverride: dir),
          databaseService: DatabaseService(factory: databaseFactoryFfi),
        );
        await provider.init();
      });

      addTearDown(() async {
        await provider.db.close();
        if (await dir.exists()) await dir.delete(recursive: true);
      });

      await tester.pumpWidget(ScanPocketApp(provider: provider));
      await tester.pumpAndSettle(const Duration(milliseconds: 200));

      expect(find.text('ScanPocket'), findsOneWidget);
      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Files'), findsOneWidget);
      expect(find.text('Tools'), findsOneWidget);
      expect(find.text('Settings'), findsOneWidget);

      // Navigate to Tools tab and confirm core PDF tools render.
      await tester.tap(find.text('Tools'));
      await tester.pumpAndSettle(const Duration(milliseconds: 200));
      expect(find.text('Image to PDF'), findsOneWidget);
      expect(find.text('Merge PDF'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Scan ID Card'),
        220,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('Protect PDF'), findsOneWidget);
      expect(find.text('Scan ID Card'), findsOneWidget);

      // Navigate to Settings tab.
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle(const Duration(milliseconds: 200));
      await tester.scrollUntilVisible(
        find.text('Backup vault to ZIP'),
        250,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('Privacy Policy'), findsOneWidget);
      expect(find.text('Backup vault to ZIP'), findsOneWidget);
    });
  });
}
