import 'package:pdf/pdf.dart';

/// Standard and custom PDF page sizes supported by ScanPocket.
enum PdfPageSizePreset {
  a4('A4', 210, 297),
  a3('A3', 297, 420),
  a5('A5', 148, 210),
  letter('Letter', 215.9, 279.4),
  legal('Legal', 215.9, 355.6),
  custom('Custom', 210, 297);

  const PdfPageSizePreset(this.label, this.widthMm, this.heightMm);

  final String label;
  final double widthMm;
  final double heightMm;

  static PdfPageSizePreset fromName(String? value) {
    return PdfPageSizePreset.values.firstWhere(
      (e) => e.name == value,
      orElse: () => PdfPageSizePreset.a4,
    );
  }

  PdfPageFormat toPdfPageFormat({
    double? customWidthMm,
    double? customHeightMm,
    bool landscape = false,
  }) {
    final wMm = this == custom ? (customWidthMm ?? widthMm) : widthMm;
    final hMm = this == custom ? (customHeightMm ?? heightMm) : heightMm;
    final base = PdfPageFormat(
      wMm * PdfPageFormat.mm,
      hMm * PdfPageFormat.mm,
    );
    return landscape ? base.landscape : base;
  }
}

enum PdfPageOrientation {
  auto('Auto'),
  portrait('Portrait'),
  landscape('Landscape');

  const PdfPageOrientation(this.label);
  final String label;
}

enum PdfQualityPreset {
  low('Low', 0.45, 900, 100),
  medium('Medium', 0.68, 1400, 150),
  high('High', 0.85, 2000, 200),
  original('Original', 0.94, 3200, 260);

  const PdfQualityPreset(
    this.label,
    this.jpegQuality,
    this.maxPixelDimension,
    this.rasterDpi,
  );

  final String label;
  final double jpegQuality;
  final int maxPixelDimension;
  final double rasterDpi;

  int get jpegQualityInt => (jpegQuality * 100).round().clamp(15, 98);

  static PdfQualityPreset fromName(String? value) {
    return PdfQualityPreset.values.firstWhere(
      (e) => e.name == value,
      orElse: () => PdfQualityPreset.high,
    );
  }
}

enum PdfCompressionLevel {
  none('None', 0),
  balanced('Balanced', 1),
  strong('Strong', 2),
  maximum('Maximum', 3);

  const PdfCompressionLevel(this.label, this.level);
  final String label;
  final int level;

  double adjustJpegQuality(double baseQuality) {
    return switch (this) {
      none => baseQuality,
      balanced => (baseQuality * 0.85).clamp(0.35, 0.92),
      strong => (baseQuality * 0.65).clamp(0.28, 0.78),
      maximum => (baseQuality * 0.45).clamp(0.20, 0.58),
    };
  }

  int adjustMaxDim(int baseDim) {
    return switch (this) {
      none => baseDim,
      balanced => (baseDim * 0.85).round().clamp(900, 3200),
      strong => (baseDim * 0.68).round().clamp(720, 2000),
      maximum => (baseDim * 0.50).round().clamp(600, 1400),
    };
  }
}
