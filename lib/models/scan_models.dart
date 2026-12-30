import 'dart:convert';
import '../core/utils/page_sizes.dart';

/// Supported document enhancement filters.
enum FilterType {
  original('Original', 'Keep exact captured colors'),
  auto('Auto', 'Smart exposure & balance'),
  magicColor('Magic Color', 'Vivid ink & clean white paper'),
  blackAndWhite('B&W', 'Adaptive threshold crisp print'),
  grayscale('Grayscale', 'Balanced monochrome scan'),
  highContrast('High Contrast', 'Punchy blacks & clean whites'),
  whiteboard('Whiteboard', 'Remove glare & boost markers'),
  textEnhance('Text Enhance', 'Sharp edges for fine text'),
  shadowReduction('No Shadow', 'Even out uneven lighting');

  const FilterType(this.label, this.description);
  final String label;
  final String description;

  static FilterType fromName(String? value) {
    return FilterType.values.firstWhere(
      (e) => e.name == value,
      orElse: () => FilterType.magicColor,
    );
  }
}

enum OcrLanguage {
  english('English', 'eng', 'Printed Latin text — bundled offline ML Kit model'),
  hindi('Hindi', 'hin', 'Printed Devanagari text — bundled offline ML Kit model'),
  gujarati(
    'Gujarati',
    'guj',
    'Requires local guj.traineddata tessdata model or native Tesseract bridge',
  );

  const OcrLanguage(this.label, this.isoCode, this.note);
  final String label;
  final String isoCode;
  final String note;

  static OcrLanguage fromName(String? value) {
    return OcrLanguage.values.firstWhere(
      (e) => e.name == value,
      orElse: () => OcrLanguage.english,
    );
  }
}

enum DocumentSortBy {
  dateDesc('Newest first'),
  dateAsc('Oldest first'),
  nameAsc('Name (A–Z)'),
  nameDesc('Name (Z–A)'),
  sizeDesc('Largest first'),
  sizeAsc('Smallest first');

  const DocumentSortBy(this.label);
  final String label;

  static DocumentSortBy fromName(String? value) {
    return DocumentSortBy.values.firstWhere(
      (e) => e.name == value,
      orElse: () => DocumentSortBy.dateDesc,
    );
  }
}

enum AppThemeMode {
  system('System'),
  light('Light'),
  dark('Dark');

  const AppThemeMode(this.label);
  final String label;

  static AppThemeMode fromName(String? value) {
    return AppThemeMode.values.firstWhere(
      (e) => e.name == value,
      orElse: () => AppThemeMode.system,
    );
  }
}

enum ExportFormat {
  pdf('PDF', 'pdf', 'application/pdf'),
  jpg('JPG', 'jpg', 'image/jpeg'),
  png('PNG', 'png', 'image/png'),
  txt('TXT', 'txt', 'text/plain');

  const ExportFormat(this.label, this.extension, this.mimeType);
  final String label;
  final String extension;
  final String mimeType;
}

/// Normalized 2D coordinate in [0..1] relative to image dimensions.
class CornerPoint {
  final double x;
  final double y;

  const CornerPoint(this.x, this.y);

  CornerPoint clamp() => CornerPoint(x.clamp(0.0, 1.0), y.clamp(0.0, 1.0));

  Map<String, dynamic> toJson() => {'x': x, 'y': y};

  factory CornerPoint.fromJson(Map<String, dynamic> json) => CornerPoint(
        (json['x'] as num).toDouble(),
        (json['y'] as num).toDouble(),
      );

  static const List<CornerPoint> fullFrame = <CornerPoint>[
    CornerPoint(0.0, 0.0),
    CornerPoint(1.0, 0.0),
    CornerPoint(1.0, 1.0),
    CornerPoint(0.0, 1.0),
  ];

  static const List<CornerPoint> defaultInset = <CornerPoint>[
    CornerPoint(0.06, 0.06),
    CornerPoint(0.94, 0.06),
    CornerPoint(0.94, 0.94),
    CornerPoint(0.06, 0.94),
  ];
}

/// Non-destructive manual image adjustment parameters.
class ImageAdjustments {
  final double brightness; // -1.0 to 1.0
  final double contrast; // -1.0 to 1.0
  final double saturation; // -1.0 to 1.0
  final double sharpness; // 0.0 to 1.0

  const ImageAdjustments({
    this.brightness = 0.0,
    this.contrast = 0.0,
    this.saturation = 0.0,
    this.sharpness = 0.0,
  });

  bool get isNeutral =>
      brightness.abs() < 0.005 &&
      contrast.abs() < 0.005 &&
      saturation.abs() < 0.005 &&
      sharpness.abs() < 0.005;

  ImageAdjustments copyWith({
    double? brightness,
    double? contrast,
    double? saturation,
    double? sharpness,
  }) =>
      ImageAdjustments(
        brightness: brightness ?? this.brightness,
        contrast: contrast ?? this.contrast,
        saturation: saturation ?? this.saturation,
        sharpness: sharpness ?? this.sharpness,
      );

  Map<String, dynamic> toJson() => {
        'brightness': brightness,
        'contrast': contrast,
        'saturation': saturation,
        'sharpness': sharpness,
      };

  factory ImageAdjustments.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const ImageAdjustments();
    return ImageAdjustments(
      brightness: (json['brightness'] as num?)?.toDouble() ?? 0.0,
      contrast: (json['contrast'] as num?)?.toDouble() ?? 0.0,
      saturation: (json['saturation'] as num?)?.toDouble() ?? 0.0,
      sharpness: (json['sharpness'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

enum AnnotationKind { highlight, draw, text, signature, redact }

/// Vector annotation overlaid onto a document page (normalized 0..1 coordinates).
class PageAnnotation {
  final String id;
  final AnnotationKind kind;
  final int colorValue;
  final double strokeWidth;
  final double opacity;
  final List<CornerPoint> points;
  final String? text;
  final String? signaturePath;
  final double fontSize;
  final double width;
  final double height;

  const PageAnnotation({
    required this.id,
    required this.kind,
    required this.colorValue,
    this.strokeWidth = 0.008,
    this.opacity = 1.0,
    this.points = const [],
    this.text,
    this.signaturePath,
    this.fontSize = 0.036,
    this.width = 0.28,
    this.height = 0.12,
  });

  PageAnnotation copyWith({
    List<CornerPoint>? points,
    String? text,
    double? width,
    double? height,
    double? fontSize,
    int? colorValue,
    double? strokeWidth,
    double? opacity,
  }) =>
      PageAnnotation(
        id: id,
        kind: kind,
        colorValue: colorValue ?? this.colorValue,
        strokeWidth: strokeWidth ?? this.strokeWidth,
        opacity: opacity ?? this.opacity,
        points: points ?? this.points,
        text: text ?? this.text,
        signaturePath: signaturePath,
        fontSize: fontSize ?? this.fontSize,
        width: width ?? this.width,
        height: height ?? this.height,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind.name,
        'colorValue': colorValue,
        'strokeWidth': strokeWidth,
        'opacity': opacity,
        'points': points.map((p) => p.toJson()).toList(),
        'text': text,
        'signaturePath': signaturePath,
        'fontSize': fontSize,
        'width': width,
        'height': height,
      };

  factory PageAnnotation.fromJson(Map<String, dynamic> json) => PageAnnotation(
        id: json['id'] as String,
        kind: AnnotationKind.values.firstWhere(
          (e) => e.name == json['kind'],
          orElse: () => AnnotationKind.draw,
        ),
        colorValue: (json['colorValue'] as num).toInt(),
        strokeWidth: (json['strokeWidth'] as num?)?.toDouble() ?? 0.008,
        opacity: (json['opacity'] as num?)?.toDouble() ?? 1.0,
        points: (json['points'] as List<dynamic>? ?? [])
            .map((p) => CornerPoint.fromJson(p as Map<String, dynamic>))
            .toList(),
        text: json['text'] as String?,
        signaturePath: json['signaturePath'] as String?,
        fontSize: (json['fontSize'] as num?)?.toDouble() ?? 0.036,
        width: (json['width'] as num?)?.toDouble() ?? 0.28,
        height: (json['height'] as num?)?.toDouble() ?? 0.12,
      );
}

class FolderModel {
  final String id;
  final String name;
  final int colorValue;
  final int documentCount;
  final DateTime createdAt;
  final DateTime updatedAt;

  const FolderModel({
    required this.id,
    required this.name,
    required this.colorValue,
    this.documentCount = 0,
    required this.createdAt,
    required this.updatedAt,
  });

  FolderModel copyWith({
    String? name,
    int? colorValue,
    int? documentCount,
    DateTime? updatedAt,
  }) =>
      FolderModel(
        id: id,
        name: name ?? this.name,
        colorValue: colorValue ?? this.colorValue,
        documentCount: documentCount ?? this.documentCount,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'color_value': colorValue,
        'created_at': createdAt.millisecondsSinceEpoch,
        'updated_at': updatedAt.millisecondsSinceEpoch,
      };

  factory FolderModel.fromMap(Map<String, dynamic> map, {int documentCount = 0}) =>
      FolderModel(
        id: map['id'] as String,
        name: map['name'] as String,
        colorValue: (map['color_value'] as num).toInt(),
        documentCount: documentCount,
        createdAt: DateTime.fromMillisecondsSinceEpoch((map['created_at'] as num).toInt()),
        updatedAt: DateTime.fromMillisecondsSinceEpoch((map['updated_at'] as num).toInt()),
      );
}

class DocumentPageModel {
  final String id;
  final String documentId;
  final int pageOrder;
  final String originalPath;
  final String processedPath;
  final String thumbnailPath;
  final int width;
  final int height;
  final int sizeBytes;
  final int rotationDegrees;
  final FilterType filterType;
  final ImageAdjustments adjustments;
  final List<CornerPoint> cropCorners;
  final List<PageAnnotation> annotations;
  final String ocrText;
  final DateTime createdAt;
  final DateTime updatedAt;

  const DocumentPageModel({
    required this.id,
    required this.documentId,
    required this.pageOrder,
    required this.originalPath,
    required this.processedPath,
    required this.thumbnailPath,
    this.width = 0,
    this.height = 0,
    this.sizeBytes = 0,
    this.rotationDegrees = 0,
    this.filterType = FilterType.original,
    this.adjustments = const ImageAdjustments(),
    this.cropCorners = CornerPoint.fullFrame,
    this.annotations = const [],
    this.ocrText = '',
    required this.createdAt,
    required this.updatedAt,
  });

  DocumentPageModel copyWith({
    String? documentId,
    int? pageOrder,
    String? originalPath,
    String? processedPath,
    String? thumbnailPath,
    int? width,
    int? height,
    int? sizeBytes,
    int? rotationDegrees,
    FilterType? filterType,
    ImageAdjustments? adjustments,
    List<CornerPoint>? cropCorners,
    List<PageAnnotation>? annotations,
    String? ocrText,
    DateTime? updatedAt,
  }) =>
      DocumentPageModel(
        id: id,
        documentId: documentId ?? this.documentId,
        pageOrder: pageOrder ?? this.pageOrder,
        originalPath: originalPath ?? this.originalPath,
        processedPath: processedPath ?? this.processedPath,
        thumbnailPath: thumbnailPath ?? this.thumbnailPath,
        width: width ?? this.width,
        height: height ?? this.height,
        sizeBytes: sizeBytes ?? this.sizeBytes,
        rotationDegrees: rotationDegrees ?? this.rotationDegrees,
        filterType: filterType ?? this.filterType,
        adjustments: adjustments ?? this.adjustments,
        cropCorners: cropCorners ?? this.cropCorners,
        annotations: annotations ?? this.annotations,
        ocrText: ocrText ?? this.ocrText,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'document_id': documentId,
        'page_order': pageOrder,
        'original_path': originalPath,
        'processed_path': processedPath,
        'thumbnail_path': thumbnailPath,
        'width': width,
        'height': height,
        'size_bytes': sizeBytes,
        'rotation_degrees': rotationDegrees,
        'filter_type': filterType.name,
        'adjustments_json': jsonEncode(adjustments.toJson()),
        'crop_corners_json': jsonEncode(cropCorners.map((c) => c.toJson()).toList()),
        'annotations_json': jsonEncode(annotations.map((a) => a.toJson()).toList()),
        'ocr_text': ocrText,
        'created_at': createdAt.millisecondsSinceEpoch,
        'updated_at': updatedAt.millisecondsSinceEpoch,
      };

  factory DocumentPageModel.fromMap(Map<String, dynamic> map) {
    final adjStr = map['adjustments_json'] as String?;
    final cropStr = map['crop_corners_json'] as String?;
    final annStr = map['annotations_json'] as String?;
    return DocumentPageModel(
      id: map['id'] as String,
      documentId: map['document_id'] as String,
      pageOrder: (map['page_order'] as num).toInt(),
      originalPath: map['original_path'] as String,
      processedPath: map['processed_path'] as String,
      thumbnailPath: map['thumbnail_path'] as String,
      width: (map['width'] as num?)?.toInt() ?? 0,
      height: (map['height'] as num?)?.toInt() ?? 0,
      sizeBytes: (map['size_bytes'] as num?)?.toInt() ?? 0,
      rotationDegrees: (map['rotation_degrees'] as num?)?.toInt() ?? 0,
      filterType: FilterType.fromName(map['filter_type'] as String?),
      adjustments: adjStr == null || adjStr.isEmpty
          ? const ImageAdjustments()
          : ImageAdjustments.fromJson(jsonDecode(adjStr) as Map<String, dynamic>),
      cropCorners: cropStr == null || cropStr.isEmpty
          ? CornerPoint.fullFrame
          : (jsonDecode(cropStr) as List<dynamic>)
              .map((c) => CornerPoint.fromJson(c as Map<String, dynamic>))
              .toList(),
      annotations: annStr == null || annStr.isEmpty
          ? const []
          : (jsonDecode(annStr) as List<dynamic>)
              .map((a) => PageAnnotation.fromJson(a as Map<String, dynamic>))
              .toList(),
      ocrText: (map['ocr_text'] as String?) ?? '',
      createdAt: DateTime.fromMillisecondsSinceEpoch((map['created_at'] as num).toInt()),
      updatedAt: DateTime.fromMillisecondsSinceEpoch((map['updated_at'] as num).toInt()),
    );
  }
}

class DocumentModel {
  final String id;
  final String title;
  final String? folderId;
  final bool isFavorite;
  final bool isDeleted;
  final DateTime? deletedAt;
  final int pageCount;
  final int totalSizeBytes;
  final String? coverThumbnailPath;
  final String ocrText;
  final PdfPageSizePreset defaultPageSize;
  final DateTime createdAt;
  final DateTime updatedAt;

  const DocumentModel({
    required this.id,
    required this.title,
    this.folderId,
    this.isFavorite = false,
    this.isDeleted = false,
    this.deletedAt,
    this.pageCount = 0,
    this.totalSizeBytes = 0,
    this.coverThumbnailPath,
    this.ocrText = '',
    this.defaultPageSize = PdfPageSizePreset.a4,
    required this.createdAt,
    required this.updatedAt,
  });

  DocumentModel copyWith({
    String? title,
    String? folderId,
    bool clearFolder = false,
    bool? isFavorite,
    bool? isDeleted,
    DateTime? deletedAt,
    bool clearDeletedAt = false,
    int? pageCount,
    int? totalSizeBytes,
    String? coverThumbnailPath,
    String? ocrText,
    PdfPageSizePreset? defaultPageSize,
    DateTime? updatedAt,
  }) =>
      DocumentModel(
        id: id,
        title: title ?? this.title,
        folderId: clearFolder ? null : (folderId ?? this.folderId),
        isFavorite: isFavorite ?? this.isFavorite,
        isDeleted: isDeleted ?? this.isDeleted,
        deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
        pageCount: pageCount ?? this.pageCount,
        totalSizeBytes: totalSizeBytes ?? this.totalSizeBytes,
        coverThumbnailPath: coverThumbnailPath ?? this.coverThumbnailPath,
        ocrText: ocrText ?? this.ocrText,
        defaultPageSize: defaultPageSize ?? this.defaultPageSize,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'title': title,
        'folder_id': folderId,
        'is_favorite': isFavorite ? 1 : 0,
        'is_deleted': isDeleted ? 1 : 0,
        'deleted_at': deletedAt?.millisecondsSinceEpoch,
        'page_count': pageCount,
        'total_size_bytes': totalSizeBytes,
        'cover_thumbnail_path': coverThumbnailPath,
        'ocr_text': ocrText,
        'default_page_size': defaultPageSize.name,
        'created_at': createdAt.millisecondsSinceEpoch,
        'updated_at': updatedAt.millisecondsSinceEpoch,
      };

  factory DocumentModel.fromMap(Map<String, dynamic> map) => DocumentModel(
        id: map['id'] as String,
        title: map['title'] as String,
        folderId: map['folder_id'] as String?,
        isFavorite: (map['is_favorite'] as num?)?.toInt() == 1,
        isDeleted: (map['is_deleted'] as num?)?.toInt() == 1,
        deletedAt: map['deleted_at'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch((map['deleted_at'] as num).toInt()),
        pageCount: (map['page_count'] as num?)?.toInt() ?? 0,
        totalSizeBytes: (map['total_size_bytes'] as num?)?.toInt() ?? 0,
        coverThumbnailPath: map['cover_thumbnail_path'] as String?,
        ocrText: (map['ocr_text'] as String?) ?? '',
        defaultPageSize: PdfPageSizePreset.fromName(map['default_page_size'] as String?),
        createdAt: DateTime.fromMillisecondsSinceEpoch((map['created_at'] as num).toInt()),
        updatedAt: DateTime.fromMillisecondsSinceEpoch((map['updated_at'] as num).toInt()),
      );
}

class SignatureModel {
  final String id;
  final String name;
  final String imagePath;
  final DateTime createdAt;

  const SignatureModel({
    required this.id,
    required this.name,
    required this.imagePath,
    required this.createdAt,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'image_path': imagePath,
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  factory SignatureModel.fromMap(Map<String, dynamic> map) => SignatureModel(
        id: map['id'] as String,
        name: map['name'] as String,
        imagePath: map['image_path'] as String,
        createdAt: DateTime.fromMillisecondsSinceEpoch((map['created_at'] as num).toInt()),
      );
}

/// Persisted draft for automatic recovery of interrupted multi-page scans.
class ScanSessionDraft {
  final String id;
  final List<String> imagePaths;
  final String? folderId;
  final DateTime updatedAt;

  const ScanSessionDraft({
    required this.id,
    required this.imagePaths,
    this.folderId,
    required this.updatedAt,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'image_paths_json': jsonEncode(imagePaths),
        'folder_id': folderId,
        'updated_at': updatedAt.millisecondsSinceEpoch,
      };

  factory ScanSessionDraft.fromMap(Map<String, dynamic> map) => ScanSessionDraft(
        id: map['id'] as String,
        imagePaths: (jsonDecode(map['image_paths_json'] as String) as List<dynamic>)
            .map((e) => e as String)
            .toList(),
        folderId: map['folder_id'] as String?,
        updatedAt: DateTime.fromMillisecondsSinceEpoch((map['updated_at'] as num).toInt()),
      );
}

class PdfExportOptions {
  final String fileName;
  final PdfPageSizePreset pageSize;
  final double? customWidthMm;
  final double? customHeightMm;
  final PdfPageOrientation orientation;
  final double marginMm;
  final PdfQualityPreset quality;
  final PdfCompressionLevel compression;
  final bool searchableOcr;
  final String? userPassword;
  final String? ownerPassword;

  const PdfExportOptions({
    required this.fileName,
    this.pageSize = PdfPageSizePreset.a4,
    this.customWidthMm,
    this.customHeightMm,
    this.orientation = PdfPageOrientation.auto,
    this.marginMm = 8.0,
    this.quality = PdfQualityPreset.high,
    this.compression = PdfCompressionLevel.balanced,
    this.searchableOcr = false,
    this.userPassword,
    this.ownerPassword,
  });

  bool get isEncrypted =>
      (userPassword != null && userPassword!.isNotEmpty) ||
      (ownerPassword != null && ownerPassword!.isNotEmpty);
}

class StorageStats {
  final int documentCount;
  final int trashedCount;
  final int pageCount;
  final int folderCount;
  final int documentsBytes;
  final int tempBytes;

  const StorageStats({
    this.documentCount = 0,
    this.trashedCount = 0,
    this.pageCount = 0,
    this.folderCount = 0,
    this.documentsBytes = 0,
    this.tempBytes = 0,
  });

  int get totalBytes => documentsBytes + tempBytes;
}

class AppSettings {
  final AppThemeMode themeMode;
  final PdfQualityPreset defaultScanQuality;
  final PdfPageSizePreset defaultPdfSize;
  final OcrLanguage defaultOcrLanguage;
  final bool autoEnhance;
  final bool autoCaptureEnabled;
  final bool showGridOverlay;
  final bool autoCropEnabled;
  final bool soundOrHaptics;
  final bool isGridView;
  final DocumentSortBy sortBy;
  final bool appLockEnabled;
  final bool biometricEnabled;
  final DateTime? lastBackupAt;

  const AppSettings({
    this.themeMode = AppThemeMode.system,
    this.defaultScanQuality = PdfQualityPreset.high,
    this.defaultPdfSize = PdfPageSizePreset.a4,
    this.defaultOcrLanguage = OcrLanguage.english,
    this.autoEnhance = true,
    this.autoCaptureEnabled = false,
    this.showGridOverlay = true,
    this.autoCropEnabled = true,
    this.soundOrHaptics = true,
    this.isGridView = true,
    this.sortBy = DocumentSortBy.dateDesc,
    this.appLockEnabled = false,
    this.biometricEnabled = false,
    this.lastBackupAt,
  });

  AppSettings copyWith({
    AppThemeMode? themeMode,
    PdfQualityPreset? defaultScanQuality,
    PdfPageSizePreset? defaultPdfSize,
    OcrLanguage? defaultOcrLanguage,
    bool? autoEnhance,
    bool? autoCaptureEnabled,
    bool? showGridOverlay,
    bool? autoCropEnabled,
    bool? soundOrHaptics,
    bool? isGridView,
    DocumentSortBy? sortBy,
    bool? appLockEnabled,
    bool? biometricEnabled,
    DateTime? lastBackupAt,
  }) =>
      AppSettings(
        themeMode: themeMode ?? this.themeMode,
        defaultScanQuality: defaultScanQuality ?? this.defaultScanQuality,
        defaultPdfSize: defaultPdfSize ?? this.defaultPdfSize,
        defaultOcrLanguage: defaultOcrLanguage ?? this.defaultOcrLanguage,
        autoEnhance: autoEnhance ?? this.autoEnhance,
        autoCaptureEnabled: autoCaptureEnabled ?? this.autoCaptureEnabled,
        showGridOverlay: showGridOverlay ?? this.showGridOverlay,
        autoCropEnabled: autoCropEnabled ?? this.autoCropEnabled,
        soundOrHaptics: soundOrHaptics ?? this.soundOrHaptics,
        isGridView: isGridView ?? this.isGridView,
        sortBy: sortBy ?? this.sortBy,
        appLockEnabled: appLockEnabled ?? this.appLockEnabled,
        biometricEnabled: biometricEnabled ?? this.biometricEnabled,
        lastBackupAt: lastBackupAt ?? this.lastBackupAt,
      );
}
