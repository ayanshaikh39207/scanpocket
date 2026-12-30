import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';
import '../core/theme/app_colors.dart';
import '../core/utils/formatters.dart';
import '../models/scan_models.dart';
import '../services/backup_service.dart';
import '../services/database_service.dart';
import '../services/export_service.dart';
import '../services/image_processing_service.dart';
import '../services/ocr_service.dart';
import '../services/pdf_service.dart';
import '../services/permission_service.dart';
import '../services/security_service.dart';
import '../services/storage_service.dart';

/// Central reactive state controller for ScanPocket.
/// Coordinates SQLite persistence, vault files, background image processing,
/// OCR, PDF tools, backup/restore, scan draft recovery, and optional app lock.
class AppStateProvider extends ChangeNotifier {
  AppStateProvider({
    StorageService? storageService,
    DatabaseService? databaseService,
    ImageProcessingService? imageProcessor,
    OcrService? ocrService,
    SecurityService? securityService,
    PermissionService? permissionService,
  })  : storage = storageService ?? StorageService(),
        db = databaseService ?? DatabaseService(),
        imageProcessor = imageProcessor ?? const ImageProcessingService(),
        security = securityService ?? SecurityService(),
        permissions = permissionService ?? PermissionService() {
    ocr = ocrService ?? OcrService(storageService: storage);
    pdf = PdfService(imageProcessor: imageProcessor);
    exporter = ExportService(
      storageService: storage,
      pdfService: pdf,
      imageProcessor: imageProcessor,
    );
    backup = BackupService(storageService: storage, databaseService: db);
  }

  final StorageService storage;
  final DatabaseService db;
  final ImageProcessingService imageProcessor;
  late final OcrService ocr;
  late final PdfService pdf;
  late final ExportService exporter;
  late final BackupService backup;
  final SecurityService security;
  final PermissionService permissions;

  final Uuid _uuid = const Uuid();

  bool _initialized = false;
  bool get initialized => _initialized;

  bool _isLocked = false;
  bool get isLocked => _isLocked;

  String _searchQuery = '';
  String get searchQuery => _searchQuery;

  List<DocumentModel> _documents = const [];
  List<DocumentModel> get documents => _documents;

  List<DocumentModel> _trashedDocuments = const [];
  List<DocumentModel> get trashedDocuments => _trashedDocuments;

  List<FolderModel> _folders = const [];
  List<FolderModel> get folders => _folders;

  List<SignatureModel> _signatures = const [];
  List<SignatureModel> get signatures => _signatures;

  AppSettings _settings = const AppSettings();
  AppSettings get settings => _settings;

  StorageStats _storageStats = const StorageStats();
  StorageStats get storageStats => _storageStats;

  ScanSessionDraft? _recoverableDraft;
  ScanSessionDraft? get recoverableDraft => _recoverableDraft;

  List<DocumentModel> get favoriteDocuments =>
      _documents.where((d) => d.isFavorite).toList();

  List<DocumentModel> get recentDocuments => _documents.take(8).toList();

  Future<void> init() async {
    if (_initialized) return;
    final dbPath = await storage.getDatabasePath();
    await db.init(dbPath);
    _settings = await db.loadSettings();

    final hasPin = await security.hasPinConfigured();
    _isLocked = _settings.appLockEnabled && hasPin;

    await refreshAll();
    _initialized = true;
    notifyListeners();
  }

  Future<void> refreshAll() async {
    _folders = await db.getFolders();
    _documents = await db.getDocuments(
      query: _searchQuery,
      sortBy: _settings.sortBy,
    );
    _trashedDocuments = await db.getDocuments(
      onlyDeleted: true,
      sortBy: DocumentSortBy.dateDesc,
    );
    _signatures = await db.getSignatures();
    _recoverableDraft = await db.getLatestScanDraft();
    await refreshStorageStats();
    notifyListeners();
  }

  Future<void> refreshStorageStats() async {
    final counts = await db.getStorageCounts();
    final docBytes = await storage.getDocumentsStorageBytes();
    final tempBytes = await storage.getTempStorageBytes();
    _storageStats = StorageStats(
      documentCount: counts.documentCount,
      trashedCount: counts.trashedCount,
      pageCount: counts.pageCount,
      folderCount: counts.folderCount,
      documentsBytes: docBytes,
      tempBytes: tempBytes,
    );
  }

  void haptic() {
    if (_settings.soundOrHaptics) {
      HapticFeedback.selectionClick();
    }
  }

  void hapticMedium() {
    if (_settings.soundOrHaptics) {
      HapticFeedback.mediumImpact();
    }
  }

  // ---------------------------------------------------------------------------
  // Lock / Security
  // ---------------------------------------------------------------------------

  void lockApp() {
    if (_settings.appLockEnabled) {
      _isLocked = true;
      notifyListeners();
    }
  }

  void unlockApp() {
    _isLocked = false;
    notifyListeners();
  }

  Future<void> enablePinLock(String pin) async {
    await security.setPin(pin);
    await updateSettings(_settings.copyWith(appLockEnabled: true));
  }

  Future<void> disablePinLock() async {
    await security.clearPin();
    await updateSettings(
      _settings.copyWith(appLockEnabled: false, biometricEnabled: false),
    );
    _isLocked = false;
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Settings / Search / Sorting
  // ---------------------------------------------------------------------------

  Future<void> updateSettings(AppSettings updated) async {
    _settings = updated;
    await db.saveSettings(updated);
    _documents = await db.getDocuments(
      query: _searchQuery,
      sortBy: _settings.sortBy,
    );
    notifyListeners();
  }

  Future<void> setSearchQuery(String query) async {
    _searchQuery = query;
    _documents = await db.getDocuments(
      query: _searchQuery,
      sortBy: _settings.sortBy,
    );
    notifyListeners();
  }

  Future<void> toggleViewMode() async {
    haptic();
    await updateSettings(_settings.copyWith(isGridView: !_settings.isGridView));
  }

  Future<void> setSortBy(DocumentSortBy sort) async {
    haptic();
    await updateSettings(_settings.copyWith(sortBy: sort));
  }

  // ---------------------------------------------------------------------------
  // Folders
  // ---------------------------------------------------------------------------

  Future<FolderModel> createFolder(String name, {int? colorValue}) async {
    final now = DateTime.now();
    final folder = FolderModel(
      id: _uuid.v4(),
      name: name.trim(),
      colorValue: colorValue ??
          AppColors.folderPalette[_folders.length % AppColors.folderPalette.length]
              .toARGB32(),
      createdAt: now,
      updatedAt: now,
    );
    await db.insertFolder(folder);
    await refreshAll();
    return folder;
  }

  Future<void> renameFolder(FolderModel folder, String newName) async {
    await db.updateFolder(
      folder.copyWith(name: newName.trim(), updatedAt: DateTime.now()),
    );
    await refreshAll();
  }

  Future<void> deleteFolder(String folderId) async {
    await db.deleteFolder(folderId);
    await refreshAll();
  }

  // ---------------------------------------------------------------------------
  // Documents & Pages
  // ---------------------------------------------------------------------------

  Future<List<DocumentPageModel>> getPages(String documentId) {
    return db.getPagesForDocument(documentId);
  }

  Future<DocumentModel?> getDocument(String documentId) {
    return db.getDocumentById(documentId);
  }

  /// Creates a new document from raw captured/imported image paths, running
  /// auto edge detection, perspective warp, optional auto-enhancement, and
  /// thumbnail generation in background isolates.
  Future<DocumentModel> createDocumentFromImages({
    required List<String> sourcePaths,
    String? title,
    String? folderId,
    FilterType? initialFilter,
    bool autoDetectAndCrop = true,
    void Function(int current, int total)? onProgress,
  }) async {
    final docId = _uuid.v4();
    final now = DateTime.now();
    final doc = DocumentModel(
      id: docId,
      title: (title == null || title.trim().isEmpty)
          ? 'Scan ${Formatters.fileStamp(now)}'
          : title.trim(),
      folderId: folderId,
      defaultPageSize: _settings.defaultPdfSize,
      createdAt: now,
      updatedAt: now,
    );
    await db.insertDocument(doc);

    final filter = initialFilter ??
        (_settings.autoEnhance ? FilterType.magicColor : FilterType.original);

    final pages = <DocumentPageModel>[];
    for (var i = 0; i < sourcePaths.length; i++) {
      onProgress?.call(i + 1, sourcePaths.length);
      final page = await _buildPageFromSource(
        documentId: docId,
        sourcePath: sourcePaths[i],
        pageOrder: i,
        filter: filter,
        autoDetectAndCrop: autoDetectAndCrop && _settings.autoCropEnabled,
      );
      pages.add(page);
    }

    await db.insertPagesBatch(pages);
    await refreshAll();
    return (await db.getDocumentById(docId)) ?? doc;
  }

  Future<DocumentPageModel> addPageToDocument({
    required String documentId,
    required String sourcePath,
    FilterType? initialFilter,
    bool autoDetectAndCrop = true,
  }) async {
    final existing = await db.getPagesForDocument(documentId);
    final filter = initialFilter ??
        (_settings.autoEnhance ? FilterType.magicColor : FilterType.original);
    final page = await _buildPageFromSource(
      documentId: documentId,
      sourcePath: sourcePath,
      pageOrder: existing.length,
      filter: filter,
      autoDetectAndCrop: autoDetectAndCrop && _settings.autoCropEnabled,
    );
    await db.insertPage(page);
    await refreshAll();
    return page;
  }

  Future<DocumentPageModel> _buildPageFromSource({
    required String documentId,
    required String sourcePath,
    required int pageOrder,
    required FilterType filter,
    required bool autoDetectAndCrop,
  }) async {
    final pageId = _uuid.v4();
    final now = DateTime.now();
    final origPath = await storage.copyIntoOriginals(sourcePath, pageId);

    var corners = CornerPoint.fullFrame;
    if (autoDetectAndCrop) {
      try {
        final detection = await imageProcessor.detectDocumentEdgesFromFile(origPath);
        if (detection.foundQuad && detection.confidence >= 0.55) {
          corners = detection.corners;
        }
      } catch (_) {}
    }

    final processed = await imageProcessor.processPage(
      sourcePath: origPath,
      corners: corners,
      filter: filter,
      adjustments: const ImageAdjustments(),
      rotationDegrees: 0,
      maxDimension: _settings.defaultScanQuality.maxPixelDimension,
      jpegQuality: _settings.defaultScanQuality.jpegQualityInt,
    );

    final processedPath = await storage.saveProcessedBytes(processed.imageBytes, pageId);
    final thumbPath = await storage.saveThumbnailBytes(processed.thumbnailBytes, pageId);

    return DocumentPageModel(
      id: pageId,
      documentId: documentId,
      pageOrder: pageOrder,
      originalPath: origPath,
      processedPath: processedPath,
      thumbnailPath: thumbPath,
      width: processed.width,
      height: processed.height,
      sizeBytes: processed.imageBytes.length,
      rotationDegrees: 0,
      filterType: filter,
      cropCorners: corners,
      createdAt: now,
      updatedAt: now,
    );
  }

  /// Re-renders a page non-destructively from its preserved original file.
  Future<DocumentPageModel> reprocessPage({
    required DocumentPageModel page,
    List<CornerPoint>? corners,
    FilterType? filter,
    ImageAdjustments? adjustments,
    int? rotationDegrees,
    int? maxDimension,
  }) async {
    final nextCorners = corners ?? page.cropCorners;
    final nextFilter = filter ?? page.filterType;
    final nextAdj = adjustments ?? page.adjustments;
    final nextRot = rotationDegrees ?? page.rotationDegrees;

    final result = await imageProcessor.processPage(
      sourcePath: page.originalPath,
      corners: nextCorners,
      filter: nextFilter,
      adjustments: nextAdj,
      rotationDegrees: nextRot,
      maxDimension: maxDimension ?? _settings.defaultScanQuality.maxPixelDimension,
      jpegQuality: _settings.defaultScanQuality.jpegQualityInt,
    );

    final oldProcessed = page.processedPath;
    final newProcessed = await storage.saveProcessedBytes(result.imageBytes, page.id);
    final newThumb = await storage.saveThumbnailBytes(result.thumbnailBytes, page.id);

    if (oldProcessed != newProcessed && oldProcessed != page.originalPath) {
      await storage.deleteFileIfExists(oldProcessed);
    }

    final updated = page.copyWith(
      processedPath: newProcessed,
      thumbnailPath: newThumb,
      width: result.width,
      height: result.height,
      sizeBytes: result.imageBytes.length,
      rotationDegrees: nextRot,
      filterType: nextFilter,
      adjustments: nextAdj,
      cropCorners: nextCorners,
      updatedAt: DateTime.now(),
    );
    await db.updatePage(updated);
    await refreshAll();
    return updated;
  }

  Future<void> updatePageAnnotations(
    DocumentPageModel page,
    List<PageAnnotation> annotations,
  ) async {
    final updated = page.copyWith(
      annotations: annotations,
      updatedAt: DateTime.now(),
    );
    await db.updatePage(updated);
    await refreshAll();
  }

  Future<void> updatePageOcrText(DocumentPageModel page, String text) async {
    final updated = page.copyWith(ocrText: text, updatedAt: DateTime.now());
    await db.updatePage(updated);
    await refreshAll();
  }

  Future<void> duplicatePage(DocumentPageModel source) async {
    final existing = await db.getPagesForDocument(source.documentId);
    final newId = _uuid.v4();
    final now = DateTime.now();
    final origCopy = await storage.copyIntoOriginals(source.originalPath, newId);
    final procBytes = await File(source.processedPath).readAsBytes();
    final thumbBytes = await File(source.thumbnailPath).readAsBytes();
    final procPath = await storage.saveProcessedBytes(procBytes, newId);
    final thumbPath = await storage.saveThumbnailBytes(thumbBytes, newId);

    final copy = DocumentPageModel(
      id: newId,
      documentId: source.documentId,
      pageOrder: source.pageOrder + 1,
      originalPath: origCopy,
      processedPath: procPath,
      thumbnailPath: thumbPath,
      width: source.width,
      height: source.height,
      sizeBytes: source.sizeBytes,
      rotationDegrees: source.rotationDegrees,
      filterType: source.filterType,
      adjustments: source.adjustments,
      cropCorners: source.cropCorners,
      annotations: source.annotations,
      ocrText: source.ocrText,
      createdAt: now,
      updatedAt: now,
    );

    final orderedIds = existing.map((e) => e.id).toList();
    orderedIds.insert((source.pageOrder + 1).clamp(0, orderedIds.length), newId);
    await db.insertPage(copy);
    await db.reorderPages(source.documentId, orderedIds);
    await refreshAll();
  }

  Future<void> deletePage(DocumentPageModel page) async {
    await db.deletePage(page.id, page.documentId);
    await storage.deleteFileIfExists(page.originalPath);
    await storage.deleteFileIfExists(page.processedPath);
    await storage.deleteFileIfExists(page.thumbnailPath);
    await refreshAll();
  }

  Future<void> reorderPages(String documentId, List<String> orderedIds) async {
    await db.reorderPages(documentId, orderedIds);
    await refreshAll();
  }

  Future<void> renameDocument(DocumentModel doc, String newTitle) async {
    await db.updateDocument(
      doc.copyWith(title: newTitle.trim(), updatedAt: DateTime.now()),
    );
    await refreshAll();
  }

  Future<void> toggleFavorite(DocumentModel doc) async {
    haptic();
    await db.toggleFavorite(doc.id, !doc.isFavorite);
    await refreshAll();
  }

  Future<void> moveDocuments(List<String> docIds, String? folderId) async {
    for (final id in docIds) {
      await db.moveDocumentToFolder(id, folderId);
    }
    await refreshAll();
  }

  Future<DocumentModel> copyDocument(DocumentModel source, {String? targetFolderId}) async {
    final pages = await db.getPagesForDocument(source.id);
    final newDocId = _uuid.v4();
    final now = DateTime.now();
    final newDoc = DocumentModel(
      id: newDocId,
      title: '${source.title} (Copy)',
      folderId: targetFolderId ?? source.folderId,
      defaultPageSize: source.defaultPageSize,
      createdAt: now,
      updatedAt: now,
    );
    await db.insertDocument(newDoc);

    final copiedPages = <DocumentPageModel>[];
    for (final pg in pages) {
      final newPageId = _uuid.v4();
      final origPath = await storage.copyIntoOriginals(pg.originalPath, newPageId);
      final procBytes = await File(pg.processedPath).readAsBytes();
      final thumbBytes = await File(pg.thumbnailPath).readAsBytes();
      final procPath = await storage.saveProcessedBytes(procBytes, newPageId);
      final thumbPath = await storage.saveThumbnailBytes(thumbBytes, newPageId);
      copiedPages.add(
        DocumentPageModel(
          id: newPageId,
          documentId: newDocId,
          pageOrder: pg.pageOrder,
          originalPath: origPath,
          processedPath: procPath,
          thumbnailPath: thumbPath,
          width: pg.width,
          height: pg.height,
          sizeBytes: pg.sizeBytes,
          rotationDegrees: pg.rotationDegrees,
          filterType: pg.filterType,
          adjustments: pg.adjustments,
          cropCorners: pg.cropCorners,
          annotations: pg.annotations,
          ocrText: pg.ocrText,
          createdAt: now,
          updatedAt: now,
        ),
      );
    }
    await db.insertPagesBatch(copiedPages);
    await refreshAll();
    return (await db.getDocumentById(newDocId)) ?? newDoc;
  }

  Future<void> softDeleteDocuments(List<String> docIds) async {
    for (final id in docIds) {
      await db.softDeleteDocument(id);
    }
    await refreshAll();
  }

  Future<void> restoreDocument(String docId) async {
    await db.restoreDocument(docId);
    await refreshAll();
  }

  Future<void> deleteDocumentPermanently(String docId) async {
    final pages = await db.getPagesForDocument(docId);
    for (final pg in pages) {
      await storage.deleteFileIfExists(pg.originalPath);
      await storage.deleteFileIfExists(pg.processedPath);
      await storage.deleteFileIfExists(pg.thumbnailPath);
    }
    await db.deleteDocumentPermanently(docId);
    await refreshAll();
  }

  Future<void> emptyTrash() async {
    for (final doc in List<DocumentModel>.from(_trashedDocuments)) {
      await deleteDocumentPermanently(doc.id);
    }
  }

  // ---------------------------------------------------------------------------
  // Signatures
  // ---------------------------------------------------------------------------

  Future<SignatureModel> saveSignature(String name, Uint8List pngBytes) async {
    final id = _uuid.v4();
    final path = await storage.saveSignatureBytes(pngBytes, id);
    final sig = SignatureModel(
      id: id,
      name: name.trim().isEmpty ? 'Signature ${_signatures.length + 1}' : name.trim(),
      imagePath: path,
      createdAt: DateTime.now(),
    );
    await db.insertSignature(sig);
    await refreshAll();
    return sig;
  }

  Future<void> deleteSignature(SignatureModel sig) async {
    await storage.deleteFileIfExists(sig.imagePath);
    await db.deleteSignature(sig.id);
    await refreshAll();
  }

  // ---------------------------------------------------------------------------
  // Scan Session Draft Recovery
  // ---------------------------------------------------------------------------

  Future<void> saveScanDraft(String draftId, List<String> paths, {String? folderId}) async {
    if (paths.isEmpty) {
      await db.clearScanDraft(draftId);
    } else {
      final draft = ScanSessionDraft(
        id: draftId,
        imagePaths: paths,
        folderId: folderId,
        updatedAt: DateTime.now(),
      );
      await db.saveScanDraft(draft);
    }
    _recoverableDraft = await db.getLatestScanDraft();
    notifyListeners();
  }

  Future<void> discardScanDraft(String draftId) async {
    await db.clearScanDraft(draftId);
    _recoverableDraft = null;
    notifyListeners();
  }

  Future<DocumentModel?> recoverDraftIntoDocument() async {
    final draft = _recoverableDraft;
    if (draft == null) return null;
    final validPaths = draft.imagePaths.where((p) => File(p).existsSync()).toList();
    await db.clearScanDraft(draft.id);
    _recoverableDraft = null;
    if (validPaths.isEmpty) {
      notifyListeners();
      return null;
    }
    return createDocumentFromImages(
      sourcePaths: validPaths,
      title: 'Recovered Scan ${Formatters.fileStamp()}',
      folderId: draft.folderId,
    );
  }

  // ---------------------------------------------------------------------------
  // Maintenance & Backup
  // ---------------------------------------------------------------------------

  Future<int> clearTempCache() async {
    final freed = await storage.clearTempFiles();
    await refreshStorageStats();
    notifyListeners();
    return freed;
  }

  Future<String> createBackupZip() async {
    final path = await backup.createBackupFile();
    await updateSettings(_settings.copyWith(lastBackupAt: DateTime.now()));
    return path;
  }

  Future<int> restoreBackupZip(Uint8List bytes) async {
    final count = await backup.restoreFromArchiveBytes(bytes);
    _settings = await db.loadSettings();
    await refreshAll();
    return count;
  }
}
