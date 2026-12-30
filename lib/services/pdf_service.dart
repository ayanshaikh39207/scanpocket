import 'dart:io';
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../core/utils/page_sizes.dart';
import '../models/scan_models.dart';
import 'image_processing_service.dart';
import 'pdf_security_service.dart';

/// Complete open-source PDF engine for ScanPocket (zero watermarks, 100% offline).
class PdfService {
  PdfService({
    ImageProcessingService? imageProcessor,
    PdfSecurityService? securityService,
  })  : _imageProcessor = imageProcessor ?? const ImageProcessingService(),
        _securityService = securityService ?? const PdfSecurityService();

  final ImageProcessingService _imageProcessor;
  final PdfSecurityService _securityService;

  /// Generates a clean, watermark-free PDF from image file paths with full
  /// control over page size, orientation, margins, quality, compression,
  /// optional invisible OCR text layer (searchable PDF), and optional password.
  Future<Uint8List> buildPdfFromImages({
    required List<String> imagePaths,
    required PdfExportOptions options,
    List<String> ocrTexts = const [],
    List<PageAnnotation>? perPageAnnotations,
  }) async {
    if (imagePaths.isEmpty) {
      throw ArgumentError('At least one image is required to build a PDF.');
    }

    final doc = pw.Document(
      title: options.fileName,
      creator: 'ScanPocket',
      producer: 'ScanPocket Offline PDF Engine',
      compress: !options.isEncrypted, // Keeps stream lengths clean for RC4-128 & smaller unencrypted PDFs.
    );

    final effectiveQuality =
        (options.compression.adjustJpegQuality(options.quality.jpegQuality) * 100)
            .round()
            .clamp(20, 96);
    final maxDim = options.compression.adjustMaxDim(options.quality.maxPixelDimension);
    final marginPt = options.marginMm * PdfPageFormat.mm;

    for (var i = 0; i < imagePaths.length; i++) {
      final path = imagePaths[i];
      final jpegBytes = await _imageProcessor.reencodeImage(
        sourcePath: path,
        maxDimension: maxDim,
        jpegQuality: effectiveQuality,
      );
      final decoded = img.decodeJpg(jpegBytes);
      final imgW = decoded?.width ?? 1000;
      final imgH = decoded?.height ?? 1400;

      final isLandscape = switch (options.orientation) {
        PdfPageOrientation.auto => imgW > imgH,
        PdfPageOrientation.landscape => true,
        PdfPageOrientation.portrait => false,
      };

      final format = options.pageSize
          .toPdfPageFormat(
            customWidthMm: options.customWidthMm,
            customHeightMm: options.customHeightMm,
            landscape: isLandscape,
          )
          .copyWith(
            marginLeft: marginPt,
            marginRight: marginPt,
            marginTop: marginPt,
            marginBottom: marginPt,
          );

      final pdfImg = pw.MemoryImage(jpegBytes);
      final pageText = i < ocrTexts.length ? ocrTexts[i].trim() : '';

      doc.addPage(
        pw.Page(
          pageFormat: format,
          margin: pw.EdgeInsets.all(marginPt),
          build: (context) {
            final imgWidget = pw.Center(
              child: pw.Image(pdfImg, fit: pw.BoxFit.contain),
            );
            if (!options.searchableOcr || pageText.isEmpty) {
              return imgWidget;
            }
            // Embed transparent selectable/searchable OCR text layer behind image.
            // Note: Standard PDF Helvetica handles Latin/ASCII cleanly offline;
            // non-Latin Unicode glyphs are sanitized to avoid crash without bundled TTF.
            final safeText = _sanitizeForStandardFont(pageText);
            return pw.Stack(
              fit: pw.StackFit.expand,
              children: [
                if (safeText.isNotEmpty)
                  pw.Positioned.fill(
                    child: pw.Opacity(
                      opacity: 0.01,
                      child: pw.Text(
                        safeText,
                        style: const pw.TextStyle(fontSize: 9, lineSpacing: 2),
                      ),
                    ),
                  ),
                imgWidget,
              ],
            );
          },
        ),
      );
    }

    final rawBytes = Uint8List.fromList(await doc.save());
    if (options.isEncrypted) {
      return _securityService.encryptPdf(
        pdfBytes: rawBytes,
        userPassword: options.userPassword ?? '',
        ownerPassword: options.ownerPassword,
      );
    }
    return rawBytes;
  }

  /// Generates a PDF from a list of [DocumentPageModel] objects, honoring
  /// annotations (drawings, highlights, text, signatures, permanent redaction).
  Future<Uint8List> buildPdfFromDocumentPages({
    required List<DocumentPageModel> pages,
    required PdfExportOptions options,
  }) async {
    final doc = pw.Document(
      title: options.fileName,
      creator: 'ScanPocket',
      producer: 'ScanPocket Offline PDF Engine',
      compress: !options.isEncrypted,
    );

    final effectiveQuality =
        (options.compression.adjustJpegQuality(options.quality.jpegQuality) * 100)
            .round()
            .clamp(20, 96);
    final maxDim = options.compression.adjustMaxDim(options.quality.maxPixelDimension);
    final marginPt = options.marginMm * PdfPageFormat.mm;

    for (final page in pages) {
      final result = await _imageProcessor.processPage(
        sourcePath: page.processedPath,
        corners: CornerPoint.fullFrame, // Already perspective-corrected on save.
        filter: FilterType.original, // Already filtered on save.
        adjustments: const ImageAdjustments(),
        rotationDegrees: 0,
        maxDimension: maxDim,
        jpegQuality: effectiveQuality,
        annotations: page.annotations,
      );

      final isLandscape = switch (options.orientation) {
        PdfPageOrientation.auto => result.width > result.height,
        PdfPageOrientation.landscape => true,
        PdfPageOrientation.portrait => false,
      };

      final format = options.pageSize.toPdfPageFormat(
        customWidthMm: options.customWidthMm,
        customHeightMm: options.customHeightMm,
        landscape: isLandscape,
      );

      final pdfImg = pw.MemoryImage(result.imageBytes);
      final pageText = page.ocrText.trim();

      doc.addPage(
        pw.Page(
          pageFormat: format,
          margin: pw.EdgeInsets.all(marginPt),
          build: (context) {
            final imgWidget = pw.Center(
              child: pw.Image(pdfImg, fit: pw.BoxFit.contain),
            );
            if (!options.searchableOcr || pageText.isEmpty) return imgWidget;
            final safeText = _sanitizeForStandardFont(pageText);
            return pw.Stack(
              fit: pw.StackFit.expand,
              children: [
                if (safeText.isNotEmpty)
                  pw.Positioned.fill(
                    child: pw.Opacity(
                      opacity: 0.01,
                      child: pw.Text(
                        safeText,
                        style: const pw.TextStyle(fontSize: 9, lineSpacing: 2),
                      ),
                    ),
                  ),
                imgWidget,
              ],
            );
          },
        ),
      );
    }

    final rawBytes = Uint8List.fromList(await doc.save());
    if (options.isEncrypted) {
      return _securityService.encryptPdf(
        pdfBytes: rawBytes,
        userPassword: options.userPassword ?? '',
        ownerPassword: options.ownerPassword,
      );
    }
    return rawBytes;
  }

  /// Password-protects an existing PDF file buffer using RC4-128.
  /// If the input PDF uses modern compressed object streams unsupported by
  /// classic xref rewriting, it rasterizes and rebuilds cleanly before encrypting.
  Future<Uint8List> protectExistingPdf({
    required Uint8List pdfBytes,
    required String userPassword,
    String? ownerPassword,
    PdfQualityPreset quality = PdfQualityPreset.high,
  }) async {
    try {
      return _securityService.encryptPdf(
        pdfBytes: pdfBytes,
        userPassword: userPassword,
        ownerPassword: ownerPassword,
      );
    } on FormatException {
      // Fallback for PDF 1.5+ ObjStm files: render pages at high DPI and rebuild encrypted.
      return _rebuildPdfViaRaster(
        pdfBytes: pdfBytes,
        dpi: quality.rasterDpi,
        jpegQuality: quality.jpegQualityInt,
        userPassword: userPassword,
        ownerPassword: ownerPassword,
      );
    }
  }

  /// Renders each selected PDF page to PNG bytes via native platform renderer
  /// (Android PdfRenderer / iOS PDFKit).
  Future<List<Uint8List>> renderPdfToImages({
    required Uint8List pdfBytes,
    List<int>? pagesZeroBased,
    double dpi = 150,
    bool asJpg = false,
    int jpegQuality = 88,
  }) async {
    final outputs = <Uint8List>[];
    await for (final raster in Printing.raster(pdfBytes, pages: pagesZeroBased, dpi: dpi)) {
      if (asJpg) {
        final png = await raster.toPng();
        final decoded = img.decodePng(png);
        if (decoded != null) {
          outputs.add(Uint8List.fromList(img.encodeJpg(decoded, quality: jpegQuality)));
        } else {
          outputs.add(png);
        }
      } else {
        outputs.add(await raster.toPng());
      }
    }
    return outputs;
  }

  /// Merges multiple PDF files into one PDF document.
  Future<Uint8List> mergePdfs({
    required List<Uint8List> pdfBuffers,
    required String title,
    PdfQualityPreset quality = PdfQualityPreset.high,
  }) async {
    if (pdfBuffers.isEmpty) {
      throw ArgumentError('Select at least one PDF file to merge.');
    }
    final doc = pw.Document(title: title, creator: 'ScanPocket');
    for (final buf in pdfBuffers) {
      await for (final raster in Printing.raster(buf, dpi: quality.rasterDpi)) {
        final png = await raster.toPng();
        final decoded = img.decodePng(png);
        final bytes = decoded != null
            ? Uint8List.fromList(img.encodeJpg(decoded, quality: quality.jpegQualityInt))
            : png;
        final wPt = raster.width / quality.rasterDpi * PdfPageFormat.inch;
        final hPt = raster.height / quality.rasterDpi * PdfPageFormat.inch;
        final pageImg = pw.MemoryImage(bytes);
        doc.addPage(
          pw.Page(
            pageFormat: PdfPageFormat(wPt, hPt),
            margin: pw.EdgeInsets.zero,
            build: (_) => pw.Image(pageImg, fit: pw.BoxFit.fill),
          ),
        );
      }
    }
    return Uint8List.fromList(await doc.save());
  }

  /// Splits selected 1-based page numbers from a PDF into a new PDF.
  Future<Uint8List> splitPdf({
    required Uint8List pdfBytes,
    required List<int> oneBasedPages,
    required String title,
    PdfQualityPreset quality = PdfQualityPreset.high,
  }) async {
    final zeroBased = oneBasedPages.map((p) => p - 1).where((p) => p >= 0).toList();
    if (zeroBased.isEmpty) {
      throw ArgumentError('Select at least one valid page number.');
    }
    return organizePdf(
      pdfBytes: pdfBytes,
      orderedZeroBasedPages: zeroBased,
      title: title,
      quality: quality,
    );
  }

  /// Reorders and/or deletes pages in a PDF according to [orderedZeroBasedPages].
  Future<Uint8List> organizePdf({
    required Uint8List pdfBytes,
    required List<int> orderedZeroBasedPages,
    required String title,
    PdfQualityPreset quality = PdfQualityPreset.high,
  }) async {
    if (orderedZeroBasedPages.isEmpty) {
      throw ArgumentError('At least one page must remain.');
    }
    final allImages = <int, (Uint8List, double, double)>{};
    var idx = 0;
    await for (final raster in Printing.raster(pdfBytes, dpi: quality.rasterDpi)) {
      if (orderedZeroBasedPages.contains(idx)) {
        final png = await raster.toPng();
        final decoded = img.decodePng(png);
        final bytes = decoded != null
            ? Uint8List.fromList(img.encodeJpg(decoded, quality: quality.jpegQualityInt))
            : png;
        allImages[idx] = (
          bytes,
          raster.width / quality.rasterDpi * PdfPageFormat.inch,
          raster.height / quality.rasterDpi * PdfPageFormat.inch,
        );
      }
      idx++;
    }

    final doc = pw.Document(title: title, creator: 'ScanPocket');
    for (final pageIndex in orderedZeroBasedPages) {
      final entry = allImages[pageIndex];
      if (entry == null) continue;
      final memImg = pw.MemoryImage(entry.$1);
      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat(entry.$2, entry.$3),
          margin: pw.EdgeInsets.zero,
          build: (_) => pw.Image(memImg, fit: pw.BoxFit.fill),
        ),
      );
    }
    return Uint8List.fromList(await doc.save());
  }

  /// Compresses an existing PDF according to the selected [PdfCompressionLevel].
  Future<Uint8List> compressPdf({
    required Uint8List pdfBytes,
    required PdfCompressionLevel level,
    required String title,
  }) async {
    final (dpi, quality) = switch (level) {
      PdfCompressionLevel.none => (180.0, 90),
      PdfCompressionLevel.balanced => (140.0, 72),
      PdfCompressionLevel.strong => (110.0, 54),
      PdfCompressionLevel.maximum => (85.0, 38),
    };
    return _rebuildPdfViaRaster(
      pdfBytes: pdfBytes,
      dpi: dpi,
      jpegQuality: quality,
      title: title,
    );
  }

  /// Adds a handwritten signature image to a specified page (0-based) of an existing PDF.
  Future<Uint8List> signPdf({
    required Uint8List pdfBytes,
    required Uint8List signaturePngBytes,
    required int targetPageZeroBased,
    double normX = 0.62,
    double normY = 0.80,
    double normWidth = 0.28,
    String title = 'Signed_Document',
    PdfQualityPreset quality = PdfQualityPreset.high,
  }) async {
    final sigImg = pw.MemoryImage(signaturePngBytes);
    final doc = pw.Document(title: title, creator: 'ScanPocket');
    var idx = 0;
    await for (final raster in Printing.raster(pdfBytes, dpi: quality.rasterDpi)) {
      final png = await raster.toPng();
      final decoded = img.decodePng(png);
      final bytes = decoded != null
          ? Uint8List.fromList(img.encodeJpg(decoded, quality: quality.jpegQualityInt))
          : png;
      final wPt = raster.width / quality.rasterDpi * PdfPageFormat.inch;
      final hPt = raster.height / quality.rasterDpi * PdfPageFormat.inch;
      final memImg = pw.MemoryImage(bytes);

      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat(wPt, hPt),
          margin: pw.EdgeInsets.zero,
          build: (_) => pw.Stack(
            children: [
              pw.Positioned.fill(child: pw.Image(memImg, fit: pw.BoxFit.fill)),
              if (idx == targetPageZeroBased)
                pw.Positioned(
                  left: normX * wPt,
                  top: normY * hPt,
                  child: pw.SizedBox(
                    width: normWidth * wPt,
                    child: pw.Image(sigImg, fit: pw.BoxFit.contain),
                  ),
                ),
            ],
          ),
        ),
      );
      idx++;
    }
    return Uint8List.fromList(await doc.save());
  }

  /// Counts total pages in a PDF using the native renderer.
  Future<int> countPdfPages(Uint8List pdfBytes) async {
    var count = 0;
    await for (final _ in Printing.raster(pdfBytes, dpi: 24)) {
      count++;
    }
    return count;
  }

  /// Builds a single A4 PDF containing front and back images of an ID card.
  Future<Uint8List> buildIdCardPdf({
    required String frontPath,
    required String backPath,
    required String title,
    PdfPageSizePreset pageSize = PdfPageSizePreset.a4,
  }) async {
    final composed = await _imageProcessor.composeIdCardPage(
      frontPath: frontPath,
      backPath: backPath,
    );
    final doc = pw.Document(title: title, creator: 'ScanPocket');
    final memImg = pw.MemoryImage(composed);
    doc.addPage(
      pw.Page(
        pageFormat: pageSize.toPdfPageFormat(),
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Center(child: pw.Image(memImg, fit: pw.BoxFit.contain)),
      ),
    );
    return Uint8List.fromList(await doc.save());
  }

  Future<Uint8List> _rebuildPdfViaRaster({
    required Uint8List pdfBytes,
    required double dpi,
    required int jpegQuality,
    String title = 'ScanPocket_Document',
    String? userPassword,
    String? ownerPassword,
  }) async {
    final encrypted = (userPassword != null && userPassword.isNotEmpty) ||
        (ownerPassword != null && ownerPassword.isNotEmpty);
    final doc = pw.Document(
      title: title,
      creator: 'ScanPocket',
      compress: !encrypted,
    );
    await for (final raster in Printing.raster(pdfBytes, dpi: dpi)) {
      final png = await raster.toPng();
      final decoded = img.decodePng(png);
      final bytes = decoded != null
          ? Uint8List.fromList(img.encodeJpg(decoded, quality: jpegQuality))
          : png;
      final wPt = raster.width / dpi * PdfPageFormat.inch;
      final hPt = raster.height / dpi * PdfPageFormat.inch;
      final memImg = pw.MemoryImage(bytes);
      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat(wPt, hPt),
          margin: pw.EdgeInsets.zero,
          build: (_) => pw.Image(memImg, fit: pw.BoxFit.fill),
        ),
      );
    }
    final raw = Uint8List.fromList(await doc.save());
    if (encrypted) {
      return _securityService.encryptPdf(
        pdfBytes: raw,
        userPassword: userPassword ?? '',
        ownerPassword: ownerPassword,
      );
    }
    return raw;
  }

  /// Standard built-in PDF Helvetica supports Latin-1 code points.
  /// Keep ASCII/Latin-1 printable characters cleanly so invisible OCR layer never throws.
  String _sanitizeForStandardFont(String text) {
    final buf = StringBuffer();
    for (final rune in text.runes) {
      if (rune == 10 || rune == 13 || rune == 9 || (rune >= 32 && rune <= 255)) {
        buf.writeCharCode(rune);
      } else {
        buf.write(' ');
      }
    }
    return buf.toString();
  }

  /// Convenience helper to write raw bytes into a file and return it.
  Future<File> writePdfFile(String path, Uint8List bytes) async {
    final file = File(path);
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }
}
