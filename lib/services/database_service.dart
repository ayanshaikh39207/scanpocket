import 'package:sqflite/sqflite.dart';
import '../core/constants/app_constants.dart';
import '../core/utils/page_sizes.dart';
import '../models/scan_models.dart';

/// Persistent SQLite storage for ScanPocket documents, pages, folders, signatures,
/// scan session drafts, and user settings.
class DatabaseService {
  DatabaseService({DatabaseFactory? factory, String? dbPath})
      : _factory = factory,
        _dbPathOverride = dbPath;

  final DatabaseFactory? _factory;
  final String? _dbPathOverride;
  Database? _db;

  Future<Database> get database async {
    if (_db != null && _db!.isOpen) return _db!;
    throw StateError('DatabaseService.init() must be called before use.');
  }

  Future<void> init(String dbPath) async {
    if (_db != null && _db!.isOpen) return;
    final factory = _factory ?? databaseFactory;
    final target = _dbPathOverride ?? dbPath;
    _db = await factory.openDatabase(
      target,
      options: OpenDatabaseOptions(
        version: AppConstants.dbVersion,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON');
        },
        onCreate: _onCreate,
      ),
    );
  }

  Future<void> close() async {
    if (_db != null && _db!.isOpen) {
      await _db!.close();
      _db = null;
    }
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE folders (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        color_value INTEGER NOT NULL,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE documents (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        folder_id TEXT,
        is_favorite INTEGER NOT NULL DEFAULT 0,
        is_deleted INTEGER NOT NULL DEFAULT 0,
        deleted_at INTEGER,
        page_count INTEGER NOT NULL DEFAULT 0,
        total_size_bytes INTEGER NOT NULL DEFAULT 0,
        cover_thumbnail_path TEXT,
        ocr_text TEXT NOT NULL DEFAULT '',
        default_page_size TEXT NOT NULL DEFAULT 'a4',
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        FOREIGN KEY (folder_id) REFERENCES folders (id) ON DELETE SET NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE document_pages (
        id TEXT PRIMARY KEY,
        document_id TEXT NOT NULL,
        page_order INTEGER NOT NULL,
        original_path TEXT NOT NULL,
        processed_path TEXT NOT NULL,
        thumbnail_path TEXT NOT NULL,
        width INTEGER NOT NULL DEFAULT 0,
        height INTEGER NOT NULL DEFAULT 0,
        size_bytes INTEGER NOT NULL DEFAULT 0,
        rotation_degrees INTEGER NOT NULL DEFAULT 0,
        filter_type TEXT NOT NULL DEFAULT 'original',
        adjustments_json TEXT NOT NULL DEFAULT '{}',
        crop_corners_json TEXT NOT NULL DEFAULT '[]',
        annotations_json TEXT NOT NULL DEFAULT '[]',
        ocr_text TEXT NOT NULL DEFAULT '',
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        FOREIGN KEY (document_id) REFERENCES documents (id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE signatures (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        image_path TEXT NOT NULL,
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE scan_sessions (
        id TEXT PRIMARY KEY,
        image_paths_json TEXT NOT NULL,
        folder_id TEXT,
        updated_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE app_settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');

    await db.execute('CREATE INDEX idx_docs_deleted ON documents(is_deleted, updated_at)');
    await db.execute('CREATE INDEX idx_docs_folder ON documents(folder_id)');
    await db.execute('CREATE INDEX idx_pages_doc_order ON document_pages(document_id, page_order)');
  }

  // ---------------------------------------------------------------------------
  // Folders
  // ---------------------------------------------------------------------------

  Future<List<FolderModel>> getFolders() async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT f.*, COUNT(d.id) AS doc_count
      FROM folders f
      LEFT JOIN documents d ON d.folder_id = f.id AND d.is_deleted = 0
      GROUP BY f.id
      ORDER BY f.name COLLATE NOCASE ASC
    ''');
    return rows
        .map((r) => FolderModel.fromMap(r, documentCount: (r['doc_count'] as num?)?.toInt() ?? 0))
        .toList();
  }

  Future<void> insertFolder(FolderModel folder) async {
    final db = await database;
    await db.insert('folders', folder.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> updateFolder(FolderModel folder) async {
    final db = await database;
    await db.update('folders', folder.toMap(), where: 'id = ?', whereArgs: [folder.id]);
  }

  Future<void> deleteFolder(String folderId) async {
    final db = await database;
    await db.update('documents', {'folder_id': null}, where: 'folder_id = ?', whereArgs: [folderId]);
    await db.delete('folders', where: 'id = ?', whereArgs: [folderId]);
  }

  // ---------------------------------------------------------------------------
  // Documents
  // ---------------------------------------------------------------------------

  Future<List<DocumentModel>> getDocuments({
    bool includeDeleted = false,
    bool onlyDeleted = false,
    String? folderId,
    bool onlyFavorites = false,
    String? query,
    DocumentSortBy sortBy = DocumentSortBy.dateDesc,
  }) async {
    final db = await database;
    final where = <String>[];
    final args = <Object?>[];

    if (onlyDeleted) {
      where.add('is_deleted = 1');
    } else if (!includeDeleted) {
      where.add('is_deleted = 0');
    }

    if (folderId != null) {
      where.add('folder_id = ?');
      args.add(folderId);
    }

    if (onlyFavorites) {
      where.add('is_favorite = 1');
    }

    if (query != null && query.trim().isNotEmpty) {
      final like = '%${query.trim()}%';
      where.add('(title LIKE ? COLLATE NOCASE OR ocr_text LIKE ? COLLATE NOCASE)');
      args.addAll([like, like]);
    }

    final orderBy = switch (sortBy) {
      DocumentSortBy.dateDesc => 'updated_at DESC',
      DocumentSortBy.dateAsc => 'updated_at ASC',
      DocumentSortBy.nameAsc => 'title COLLATE NOCASE ASC',
      DocumentSortBy.nameDesc => 'title COLLATE NOCASE DESC',
      DocumentSortBy.sizeDesc => 'total_size_bytes DESC',
      DocumentSortBy.sizeAsc => 'total_size_bytes ASC',
    };

    final rows = await db.query(
      'documents',
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: orderBy,
    );
    return rows.map(DocumentModel.fromMap).toList();
  }

  Future<DocumentModel?> getDocumentById(String id) async {
    final db = await database;
    final rows = await db.query('documents', where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) return null;
    return DocumentModel.fromMap(rows.first);
  }

  Future<void> insertDocument(DocumentModel doc) async {
    final db = await database;
    await db.insert('documents', doc.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> updateDocument(DocumentModel doc) async {
    final db = await database;
    await db.update('documents', doc.toMap(), where: 'id = ?', whereArgs: [doc.id]);
  }

  Future<void> softDeleteDocument(String id) async {
    final db = await database;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.update(
      'documents',
      {'is_deleted': 1, 'deleted_at': now, 'updated_at': now},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> restoreDocument(String id) async {
    final db = await database;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.update(
      'documents',
      {'is_deleted': 0, 'deleted_at': null, 'updated_at': now},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> deleteDocumentPermanently(String id) async {
    final db = await database;
    await db.delete('documents', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> moveDocumentToFolder(String documentId, String? folderId) async {
    final db = await database;
    await db.update(
      'documents',
      {'folder_id': folderId, 'updated_at': DateTime.now().millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [documentId],
    );
  }

  Future<void> toggleFavorite(String documentId, bool value) async {
    final db = await database;
    await db.update(
      'documents',
      {'is_favorite': value ? 1 : 0, 'updated_at': DateTime.now().millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [documentId],
    );
  }

  // ---------------------------------------------------------------------------
  // Document Pages
  // ---------------------------------------------------------------------------

  Future<List<DocumentPageModel>> getPagesForDocument(String documentId) async {
    final db = await database;
    final rows = await db.query(
      'document_pages',
      where: 'document_id = ?',
      whereArgs: [documentId],
      orderBy: 'page_order ASC',
    );
    return rows.map(DocumentPageModel.fromMap).toList();
  }

  Future<void> insertPage(DocumentPageModel page) async {
    final db = await database;
    await db.insert('document_pages', page.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
    await recalculateDocumentStats(page.documentId);
  }

  Future<void> insertPagesBatch(List<DocumentPageModel> pages) async {
    if (pages.isEmpty) return;
    final db = await database;
    final batch = db.batch();
    for (final page in pages) {
      batch.insert('document_pages', page.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);
    final docIds = pages.map((p) => p.documentId).toSet();
    for (final docId in docIds) {
      await recalculateDocumentStats(docId);
    }
  }

  Future<void> updatePage(DocumentPageModel page) async {
    final db = await database;
    await db.update('document_pages', page.toMap(), where: 'id = ?', whereArgs: [page.id]);
    await recalculateDocumentStats(page.documentId);
  }

  Future<void> deletePage(String pageId, String documentId) async {
    final db = await database;
    await db.delete('document_pages', where: 'id = ?', whereArgs: [pageId]);
    await normalizePageOrders(documentId);
    await recalculateDocumentStats(documentId);
  }

  Future<void> reorderPages(String documentId, List<String> orderedPageIds) async {
    final db = await database;
    final now = DateTime.now().millisecondsSinceEpoch;
    final batch = db.batch();
    for (var i = 0; i < orderedPageIds.length; i++) {
      batch.update(
        'document_pages',
        {'page_order': i, 'updated_at': now},
        where: 'id = ? AND document_id = ?',
        whereArgs: [orderedPageIds[i], documentId],
      );
    }
    await batch.commit(noResult: true);
    await recalculateDocumentStats(documentId);
  }

  Future<void> normalizePageOrders(String documentId) async {
    final pages = await getPagesForDocument(documentId);
    final db = await database;
    final batch = db.batch();
    for (var i = 0; i < pages.length; i++) {
      if (pages[i].pageOrder != i) {
        batch.update(
          'document_pages',
          {'page_order': i},
          where: 'id = ?',
          whereArgs: [pages[i].id],
        );
      }
    }
    await batch.commit(noResult: true);
  }

  Future<void> recalculateDocumentStats(String documentId) async {
    final db = await database;
    final pages = await getPagesForDocument(documentId);
    final totalSize = pages.fold<int>(0, (sum, p) => sum + p.sizeBytes);
    final cover = pages.isEmpty ? null : pages.first.thumbnailPath;
    final combinedOcr = pages
        .map((p) => p.ocrText.trim())
        .where((t) => t.isNotEmpty)
        .join('\n\n---\n\n');
    await db.update(
      'documents',
      {
        'page_count': pages.length,
        'total_size_bytes': totalSize,
        'cover_thumbnail_path': cover,
        'ocr_text': combinedOcr,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [documentId],
    );
  }

  // ---------------------------------------------------------------------------
  // Signatures
  // ---------------------------------------------------------------------------

  Future<List<SignatureModel>> getSignatures() async {
    final db = await database;
    final rows = await db.query('signatures', orderBy: 'created_at DESC');
    return rows.map(SignatureModel.fromMap).toList();
  }

  Future<void> insertSignature(SignatureModel sig) async {
    final db = await database;
    await db.insert('signatures', sig.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> deleteSignature(String id) async {
    final db = await database;
    await db.delete('signatures', where: 'id = ?', whereArgs: [id]);
  }

  // ---------------------------------------------------------------------------
  // Scan Session Draft Recovery
  // ---------------------------------------------------------------------------

  Future<void> saveScanDraft(ScanSessionDraft draft) async {
    final db = await database;
    await db.insert('scan_sessions', draft.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<ScanSessionDraft?> getLatestScanDraft() async {
    final db = await database;
    final rows = await db.query('scan_sessions', orderBy: 'updated_at DESC', limit: 1);
    if (rows.isEmpty) return null;
    return ScanSessionDraft.fromMap(rows.first);
  }

  Future<void> clearScanDraft(String id) async {
    final db = await database;
    await db.delete('scan_sessions', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> clearAllScanDrafts() async {
    final db = await database;
    await db.delete('scan_sessions');
  }

  // ---------------------------------------------------------------------------
  // Settings
  // ---------------------------------------------------------------------------

  Future<void> setSetting(String key, String value) async {
    final db = await database;
    await db.insert(
      'app_settings',
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<AppSettings> loadSettings() async {
    final db = await database;
    final rows = await db.query('app_settings');
    final map = <String, String>{
      for (final r in rows) r['key'] as String: r['value'] as String,
    };

    return AppSettings(
      themeMode: AppThemeMode.fromName(map['theme_mode']),
      defaultScanQuality: PdfQualityPreset.fromName(map['default_scan_quality']),
      defaultPdfSize: PdfPageSizePreset.fromName(map['default_pdf_size']),
      defaultOcrLanguage: OcrLanguage.fromName(map['default_ocr_language']),
      autoEnhance: (map['auto_enhance'] ?? 'true') == 'true',
      autoCaptureEnabled: (map['auto_capture_enabled'] ?? 'false') == 'true',
      showGridOverlay: (map['show_grid_overlay'] ?? 'true') == 'true',
      autoCropEnabled: (map['auto_crop_enabled'] ?? 'true') == 'true',
      soundOrHaptics: (map['sound_or_haptics'] ?? 'true') == 'true',
      isGridView: (map['is_grid_view'] ?? 'true') == 'true',
      sortBy: DocumentSortBy.fromName(map['sort_by']),
      appLockEnabled: (map['app_lock_enabled'] ?? 'false') == 'true',
      biometricEnabled: (map['biometric_enabled'] ?? 'false') == 'true',
      lastBackupAt: map['last_backup_at'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(int.parse(map['last_backup_at']!)),
    );
  }

  Future<void> saveSettings(AppSettings settings) async {
    final db = await database;
    final batch = db.batch();
    final pairs = <String, String>{
      'theme_mode': settings.themeMode.name,
      'default_scan_quality': settings.defaultScanQuality.name,
      'default_pdf_size': settings.defaultPdfSize.name,
      'default_ocr_language': settings.defaultOcrLanguage.name,
      'auto_enhance': settings.autoEnhance.toString(),
      'auto_capture_enabled': settings.autoCaptureEnabled.toString(),
      'show_grid_overlay': settings.showGridOverlay.toString(),
      'auto_crop_enabled': settings.autoCropEnabled.toString(),
      'sound_or_haptics': settings.soundOrHaptics.toString(),
      'is_grid_view': settings.isGridView.toString(),
      'sort_by': settings.sortBy.name,
      'app_lock_enabled': settings.appLockEnabled.toString(),
      'biometric_enabled': settings.biometricEnabled.toString(),
      if (settings.lastBackupAt != null)
        'last_backup_at': settings.lastBackupAt!.millisecondsSinceEpoch.toString(),
    };
    pairs.forEach((k, v) {
      batch.insert('app_settings', {'key': k, 'value': v},
          conflictAlgorithm: ConflictAlgorithm.replace);
    });
    await batch.commit(noResult: true);
  }

  Future<StorageStats> getStorageCounts() async {
    final db = await database;
    final activeDocs = Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM documents WHERE is_deleted = 0'),
        ) ??
        0;
    final trashedDocs = Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM documents WHERE is_deleted = 1'),
        ) ??
        0;
    final pages = Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM document_pages'),
        ) ??
        0;
    final folders = Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM folders'),
        ) ??
        0;
    return StorageStats(
      documentCount: activeDocs,
      trashedCount: trashedDocs,
      pageCount: pages,
      folderCount: folders,
    );
  }
}
