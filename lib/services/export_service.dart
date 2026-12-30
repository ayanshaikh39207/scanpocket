import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';
import '../core/utils/formatters.dart';
import '../models/scan_models.dart';
import 'image_processing_service.dart';
import 'pdf_service.dart';
import 'storage_service.dart';

class ExportResult {
  final List<String> savedPaths;
  final String summary;

  const ExportResult({required this.savedPaths, required this.summary});
}

/// Handles exporting documents to PDF, JPG, PNG, and TXT (no watermarks ever),
/// choosing destination folders/filenames, and invoking the native OS share sheet.
class ExportService {
  ExportService({
    StorageService? storageService,
    PdfService? pdfService,
    ImageProcessingService? imageProcessor,
  })  : _storageService = storageService ?? StorageService(),
        _pdfService = pdfService ?? PdfService(),
        _imageProcessor = imageProcessor ?? const ImageProcessingService();

  final StorageService _storageService;
  final PdfService _pdfService;
  final ImageProcessingService _imageProcessor;

  Future<ExportResult> exportDocument({
    required DocumentModel document,
    required List<DocumentPageModel> pages,
    required ExportFormat format,
    required PdfExportOptions pdfOptions,
    bool saveToPickedLocation = false,
    bool shareAfter = false,
  }) async {
    final safeName = Formatters.sanitizeFileName(pdfOptions.fileName);
    final paths = <String>[];

    switch (format) {
      case ExportFormat.pdf:
        final bytes = await _pdfService.buildPdfFromDocumentPages(
          pages: pages,
          options: pdfOptions,
        );
        final fileName = '$safeName.pdf';
        if (saveToPickedLocation) {
          final uri = await FilePicker.saveFile(
            fileName: fileName,
            bytes: bytes,
            mimeType: format.mimeType,
            dialogTitle: 'Save PDF',
          );
          if (uri != null) {
            paths.add(uri.toString());
          }
        }
        if (shareAfter || paths.isEmpty) {
          final localPath = await _storageService.saveExportBytes(bytes, fileName);
          if (!saveToPickedLocation || shareAfter) {
            paths.add(localPath);
          }
        }
        if (shareAfter && paths.isNotEmpty) {
          final shareFile = paths.firstWhere(
            (e) => File(e).existsSync(),
            orElse: () => paths.last,
          );
          await shareFiles([shareFile], subject: safeName);
        }
        return ExportResult(
          savedPaths: paths,
          summary: 'Exported $fileName (${Formatters.fileSize(bytes.length)})',
        );

      case ExportFormat.jpg:
      case ExportFormat.png:
        final asPng = format == ExportFormat.png;
        String? chosenDir;
        if (saveToPickedLocation) {
          chosenDir = await FilePicker.getDirectoryPath(dialogTitle: 'Choose export folder');
        }
        final quality = pdfOptions.compression
            .adjustJpegQuality(pdfOptions.quality.jpegQuality);
        final qualityInt = (quality * 100).round().clamp(20, 96);
        final maxDim = pdfOptions.compression.adjustMaxDim(pdfOptions.quality.maxPixelDimension);

        var totalBytes = 0;
        for (var i = 0; i < pages.length; i++) {
          final page = pages[i];
          final processed = await _imageProcessor.processPage(
            sourcePath: page.processedPath,
            corners: CornerPoint.fullFrame,
            filter: FilterType.original,
            adjustments: const ImageAdjustments(),
            rotationDegrees: 0,
            maxDimension: maxDim,
            jpegQuality: qualityInt,
            annotations: page.annotations,
          );
          final outBytes = asPng
              ? await _imageProcessor.reencodeImage(
                  sourcePath: await _storageService.saveTempBytes(
                    processed.imageBytes,
                    'tmp_export_$i.jpg',
                  ),
                  maxDimension: maxDim,
                  jpegQuality: qualityInt,
                  asPng: true,
                )
              : processed.imageBytes;
          totalBytes += outBytes.length;

          final fileName = pages.length == 1
              ? '$safeName.${format.extension}'
              : '${safeName}_page_${i + 1}.${format.extension}';

          if (chosenDir != null && chosenDir.isNotEmpty) {
            final target = File(p.join(chosenDir, fileName));
            await target.writeAsBytes(outBytes, flush: true);
            paths.add(target.path);
          } else {
            paths.add(await _storageService.saveExportBytes(outBytes, fileName));
          }
        }
        if (shareAfter && paths.isNotEmpty) {
          await shareFiles(paths, subject: safeName);
        }
        return ExportResult(
          savedPaths: paths,
          summary: 'Exported ${paths.length} ${format.label} file(s) (${Formatters.fileSize(totalBytes)})',
        );

      case ExportFormat.txt:
        final textContent = pages
            .map((pg) => pg.ocrText.trim())
            .where((t) => t.isNotEmpty)
            .join('\n\n---\n\n');
        final bytes = Uint8List.fromList(utf8.encode(
          textContent.isEmpty ? document.ocrText : textContent,
        ));
        final fileName = '$safeName.txt';
        if (saveToPickedLocation) {
          final uri = await FilePicker.saveFile(
            fileName: fileName,
            bytes: bytes,
            mimeType: format.mimeType,
            dialogTitle: 'Save Text File',
          );
          if (uri != null) paths.add(uri.toString());
        }
        if (shareAfter || paths.isEmpty) {
          final localPath = await _storageService.saveExportBytes(bytes, fileName);
          if (!saveToPickedLocation || shareAfter) {
            paths.add(localPath);
          }
        }
        if (shareAfter && paths.isNotEmpty) {
          final shareFile = paths.firstWhere(
            (e) => File(e).existsSync(),
            orElse: () => paths.last,
          );
          await shareFiles([shareFile], subject: safeName);
        }
        return ExportResult(
          savedPaths: paths,
          summary: 'Exported $fileName (${Formatters.fileSize(bytes.length)})',
        );
    }
  }

  Future<void> saveBytesAndOptionallyShare({
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
    bool pickLocation = false,
    bool share = false,
  }) async {
    final localPath = await _storageService.saveExportBytes(bytes, fileName);
    if (pickLocation) {
      await FilePicker.saveFile(
        fileName: fileName,
        bytes: bytes,
        mimeType: mimeType,
        dialogTitle: 'Save $fileName',
      );
    }
    if (share) {
      await shareFiles([localPath], subject: fileName);
    }
  }

  Future<void> shareFiles(List<String> filePaths, {String? subject, String? text}) async {
    final xFiles = filePaths.map((path) => XFile(path)).toList();
    await SharePlus.instance.share(
      ShareParams(
        files: xFiles,
        subject: subject,
        text: text,
      ),
    );
  }

  Future<void> shareText(String text, {String? subject}) async {
    await SharePlus.instance.share(
      ShareParams(text: text, subject: subject),
    );
  }
}
