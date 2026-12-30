import 'dart:io';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import '../models/scan_models.dart';
import 'storage_service.dart';

class OcrResult {
  final String text;
  final OcrLanguage language;
  final int blockCount;
  final String engineName;
  final String? warning;
  final bool available;

  const OcrResult({
    required this.text,
    required this.language,
    this.blockCount = 0,
    required this.engineName,
    this.warning,
    this.available = true,
  });
}

/// On-device offline OCR service with zero paid APIs.
///
/// • English (Latin) & Hindi (Devanagari): real on-device ML Kit recognition.
/// • Gujarati: checks local `tessdata/guj.traineddata` model and invokes optional
///   native Tesseract channel (`com.scanpocket/tesseract_ocr`). If neither the
///   model nor native bridge is installed in this build, it returns a clear,
///   honest explanation rather than simulated output.
class OcrService {
  OcrService({StorageService? storageService})
      : _storageService = storageService ?? StorageService();

  static const MethodChannel _tesseractChannel =
      MethodChannel('com.scanpocket/tesseract_ocr');

  final StorageService _storageService;

  Future<OcrResult> recognizeImage({
    required String imagePath,
    required OcrLanguage language,
  }) async {
    final file = File(imagePath);
    if (!await file.exists()) {
      return OcrResult(
        text: '',
        language: language,
        engineName: 'Unavailable',
        available: false,
        warning: 'Image file could not be found on device.',
      );
    }

    if (language == OcrLanguage.gujarati) {
      return _recognizeWithTesseractBridge(imagePath, language);
    }

    if (!Platform.isAndroid && !Platform.isIOS) {
      return OcrResult(
        text: '',
        language: language,
        engineName: 'On-device ML Kit (Mobile only)',
        available: false,
        warning: 'Offline OCR runs on Android and iOS devices.',
      );
    }

    final script = language == OcrLanguage.hindi
        ? TextRecognitionScript.devanagiri
        : TextRecognitionScript.latin;

    TextRecognizer? recognizer;
    try {
      recognizer = TextRecognizer(script: script);
      final inputImage = InputImage.fromFilePath(imagePath);
      final recognized = await recognizer.processImage(inputImage);
      return OcrResult(
        text: recognized.text.trim(),
        language: language,
        blockCount: recognized.blocks.length,
        engineName: language == OcrLanguage.hindi
            ? 'On-device ML Kit (Devanagari)'
            : 'On-device ML Kit (Latin)',
        warning: 'Works best on printed text. Cursive handwriting or very low-contrast scans may contain recognition errors.',
      );
    } on PlatformException catch (e) {
      return OcrResult(
        text: '',
        language: language,
        engineName: 'On-device ML Kit',
        available: false,
        warning: 'OCR engine error: ${e.message ?? e.code}. Ensure the on-device language model is available.',
      );
    } catch (e) {
      return OcrResult(
        text: '',
        language: language,
        engineName: 'On-device ML Kit',
        available: false,
        warning: 'Unable to process image offline: $e',
      );
    } finally {
      await recognizer?.close();
    }
  }

  Future<OcrResult> _recognizeWithTesseractBridge(
    String imagePath,
    OcrLanguage language,
  ) async {
    final hasModel = await _storageService.hasTessdataModel(language.isoCode);
    final tessPath = await _storageService.tessdataPath();

    if (!hasModel) {
      return OcrResult(
        text: '',
        language: language,
        engineName: 'Tesseract OCR (Offline model missing)',
        available: false,
        warning:
            'Gujarati offline OCR requires the open-source Tesseract model file '
            '"${language.isoCode}.traineddata" inside "$tessPath" plus the optional '
            'native Tesseract engine binding. Printed English and Hindi work out of '
            'the box via bundled on-device ML Kit models.',
      );
    }

    try {
      final result = await _tesseractChannel.invokeMethod<String>('recognizeText', {
        'imagePath': imagePath,
        'language': language.isoCode,
        'tessdataPath': tessPath,
      });
      return OcrResult(
        text: (result ?? '').trim(),
        language: language,
        engineName: 'Tesseract OCR (${language.isoCode})',
        warning:
            'Works best on clearly printed Gujarati text. Handwritten scripts may reduce accuracy.',
      );
    } on MissingPluginException {
      return OcrResult(
        text: '',
        language: language,
        engineName: 'Tesseract OCR (Native bridge not bundled)',
        available: false,
        warning:
            'Model file "${language.isoCode}.traineddata" was detected, but the '
            'optional native Tesseract Android/iOS library is not linked in this build '
            '(excluded to keep APK lightweight and NDK-free). See README for enabling '
            'the Tesseract Gujarati module.',
      );
    } catch (e) {
      return OcrResult(
        text: '',
        language: language,
        engineName: 'Tesseract OCR',
        available: false,
        warning: 'Gujarati OCR failed: $e',
      );
    }
  }

  Future<OcrResult> recognizeMultipleImages({
    required List<String> imagePaths,
    required OcrLanguage language,
    void Function(int current, int total)? onProgress,
  }) async {
    final buffer = StringBuffer();
    var totalBlocks = 0;
    String engine = '';
    String? warning;
    var anyAvailable = false;

    for (var i = 0; i < imagePaths.length; i++) {
      onProgress?.call(i + 1, imagePaths.length);
      final res = await recognizeImage(imagePath: imagePaths[i], language: language);
      engine = res.engineName;
      warning ??= res.warning;
      if (res.available) anyAvailable = true;
      if (!res.available && i == 0) {
        return res;
      }
      if (res.text.isNotEmpty) {
        if (buffer.isNotEmpty) {
          buffer.writeln('\n--- Page ${i + 1} ---\n');
        }
        buffer.write(res.text);
      }
      totalBlocks += res.blockCount;
    }

    return OcrResult(
      text: buffer.toString().trim(),
      language: language,
      blockCount: totalBlocks,
      engineName: engine,
      warning: warning,
      available: anyAvailable,
    );
  }
}
