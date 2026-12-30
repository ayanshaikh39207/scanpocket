import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:scanpocket/models/scan_models.dart';
import 'package:scanpocket/services/image_processing_service.dart';

Uint8List _makeSyntheticDocumentPhoto({int w = 400, int h = 520}) {
  // Dark wooden desk background.
  final canvas = img.Image(width: w, height: h);
  img.fill(canvas, color: img.ColorRgb8(42, 38, 34));

  // White paper sheet inset from edges with dark text lines inside.
  img.fillRect(
    canvas,
    x1: 55,
    y1: 65,
    x2: w - 55,
    y2: h - 65,
    color: img.ColorRgb8(245, 245, 242),
  );
  for (var y = 110; y < h - 100; y += 26) {
    img.fillRect(
      canvas,
      x1: 85,
      y1: y,
      x2: w - 95,
      y2: y + 6,
      color: img.ColorRgb8(30, 35, 45),
    );
  }
  return Uint8List.fromList(img.encodeJpg(canvas, quality: 92));
}

Uint8List _makeSharpCheckerboard({int size = 240}) {
  final image = img.Image(width: size, height: size);
  for (var y = 0; y < size; y++) {
    for (var x = 0; x < size; x++) {
      final dark = ((x ~/ 8) + (y ~/ 8)).isEven;
      final v = dark ? 10 : 245;
      image.setPixelRgba(x, y, v, v, v, 255);
    }
  }
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  group('ImageProcessingService CV engine', () {
    test('detectDocumentEdges finds white document bounds on dark background', () {
      final docBytes = _makeSyntheticDocumentPhoto();
      final result = ImageProcessingService.detectDocumentEdges(docBytes);

      expect(result.foundQuad, isTrue);
      expect(result.confidence, greaterThan(0.5));
      expect(result.corners.length, 4);

      // TL should be near (55/400=0.14, 65/520=0.125)
      expect(result.corners[0].x, inInclusiveRange(0.05, 0.25));
      expect(result.corners[0].y, inInclusiveRange(0.05, 0.25));
      // BR should be near (345/400=0.86, 455/520=0.875)
      expect(result.corners[2].x, inInclusiveRange(0.75, 0.95));
      expect(result.corners[2].y, inInclusiveRange(0.75, 0.95));
    });

    test('analyzeBlur distinguishes sharp image from heavily blurred image', () {
      final sharpBytes = _makeSharpCheckerboard();
      final sharpImg = img.decodePng(sharpBytes)!;
      final blurredImg = img.gaussianBlur(img.Image.from(sharpImg), radius: 8);

      final sharpRes = ImageProcessingService.analyzeBlurFromImage(sharpImg);
      final blurRes = ImageProcessingService.analyzeBlurFromImage(blurredImg);

      expect(sharpRes.variance, greaterThan(blurRes.variance * 5));
      expect(sharpRes.isBlurry, isFalse);
      expect(blurRes.isBlurry, isTrue);
    });

    test('computeFrameStabilityMad returns 0 for identical frames and high for changed frames', () {
      final a = Uint8List.fromList(List.filled(200, 100));
      final b = Uint8List.fromList(List.filled(200, 100));
      final c = Uint8List.fromList(List.filled(200, 180));

      expect(ImageProcessingService.computeFrameStabilityMad(a, b), equals(0.0));
      expect(ImageProcessingService.computeFrameStabilityMad(a, c), equals(80.0));
    });

    test('warpPerspective rectifies an inset quad cleanly', () {
      final bytes = _makeSyntheticDocumentPhoto(w: 300, h: 400);
      final src = img.decodeJpg(bytes)!;
      final warped = ImageProcessingService.warpPerspective(
        src,
        const [
          CornerPoint(0.20, 0.18),
          CornerPoint(0.80, 0.18),
          CornerPoint(0.80, 0.82),
          CornerPoint(0.20, 0.82),
        ],
      );

      expect(warped.width, inInclusiveRange(170, 195));
      expect(warped.height, inInclusiveRange(245, 270));
      // Corners of rectified paper should now be bright paper, not dark desk.
      final tl = warped.getPixel(8, 8);
      expect(tl.r, greaterThan(180));
    });

    test('all 9 filters and manual adjustments execute cleanly without altering input', () {
      final bytes = _makeSyntheticDocumentPhoto(w: 220, h: 280);
      final src = img.decodeJpg(bytes)!;
      final origCenter = src.getPixel(110, 140).r;

      for (final filter in FilterType.values) {
        final out = ImageProcessingService.applyFilterAndAdjustments(
          src,
          filter,
          const ImageAdjustments(
            brightness: 0.1,
            contrast: 0.15,
            saturation: 0.1,
            sharpness: 0.3,
          ),
        );
        expect(out.width, src.width);
        expect(out.height, src.height);
      }

      // Source image must remain completely unmodified.
      expect(src.getPixel(110, 140).r, equals(origCenter));
    });

    test('blackAndWhite adaptive threshold outputs strictly 0 or 255 pixels', () {
      final bytes = _makeSyntheticDocumentPhoto(w: 200, h: 240);
      final src = img.decodeJpg(bytes)!;
      final bw = ImageProcessingService.applyFilterAndAdjustments(
        src,
        FilterType.blackAndWhite,
        const ImageAdjustments(),
      );
      for (var y = 0; y < bw.height; y += 5) {
        for (var x = 0; x < bw.width; x += 5) {
          final px = bw.getPixel(x, y);
          expect(px.r == 0 || px.r == 255, isTrue);
          expect(px.r, equals(px.g));
          expect(px.g, equals(px.b));
        }
      }
    });
  });
}
