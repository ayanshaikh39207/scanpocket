import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import '../core/constants/app_constants.dart';
import '../models/scan_models.dart';

class EdgeDetectionResult {
  final List<CornerPoint> corners; // [TL, TR, BR, BL] normalized 0..1
  final double confidence; // 0..1
  final bool foundQuad;

  const EdgeDetectionResult({
    required this.corners,
    required this.confidence,
    required this.foundQuad,
  });
}

class BlurAnalysisResult {
  final double variance;
  final bool isBlurry;

  const BlurAnalysisResult({required this.variance, required this.isBlurry});
}

class ProcessedImageResult {
  final Uint8List imageBytes;
  final Uint8List thumbnailBytes;
  final int width;
  final int height;

  const ProcessedImageResult({
    required this.imageBytes,
    required this.thumbnailBytes,
    required this.width,
    required this.height,
  });
}

/// Real, open-source pure-Dart computer vision & image enhancement engine.
/// Every heavy operation runs off the main UI thread inside [Isolate.run].
class ImageProcessingService {
  const ImageProcessingService();

  // ---------------------------------------------------------------------------
  // Public Async API (runs inside background Isolate)
  // ---------------------------------------------------------------------------

  Future<EdgeDetectionResult> detectDocumentEdgesFromFile(String filePath) async {
    final bytes = await File(filePath).readAsBytes();
    return Isolate.run(() => detectDocumentEdges(bytes));
  }

  Future<EdgeDetectionResult> detectDocumentEdgesAsync(Uint8List bytes) {
    return Isolate.run(() => detectDocumentEdges(bytes));
  }

  Future<BlurAnalysisResult> analyzeBlurFromFile(String filePath) async {
    final bytes = await File(filePath).readAsBytes();
    return Isolate.run(() => analyzeBlur(bytes));
  }

  Future<ProcessedImageResult> processPage({
    required String sourcePath,
    required List<CornerPoint> corners,
    required FilterType filter,
    required ImageAdjustments adjustments,
    required int rotationDegrees,
    int maxDimension = 2000,
    int jpegQuality = 85,
    List<PageAnnotation> annotations = const [],
  }) async {
    final sourceBytes = await File(sourcePath).readAsBytes();
    final sigBytesMap = <String, Uint8List>{};
    for (final a in annotations) {
      if (a.kind == AnnotationKind.signature &&
          a.signaturePath != null &&
          !sigBytesMap.containsKey(a.signaturePath)) {
        final sf = File(a.signaturePath!);
        if (await sf.exists()) {
          sigBytesMap[a.signaturePath!] = await sf.readAsBytes();
        }
      }
    }

    return Isolate.run(
      () => _processPipelineSync(
        sourceBytes: sourceBytes,
        corners: corners,
        filter: filter,
        adjustments: adjustments,
        rotationDegrees: rotationDegrees,
        maxDimension: maxDimension,
        jpegQuality: jpegQuality,
        annotations: annotations,
        signatureBytesMap: sigBytesMap,
      ),
    );
  }

  Future<Uint8List> generateThumbnail(String sourcePath, {int maxWidth = AppConstants.maxThumbWidth}) async {
    final bytes = await File(sourcePath).readAsBytes();
    return Isolate.run(() => _generateThumbnailSync(bytes, maxWidth));
  }

  Future<Uint8List> composeIdCardPage({
    required String frontPath,
    required String backPath,
    int width = 1654,
    int height = 2339,
    int jpegQuality = 88,
  }) async {
    final frontBytes = await File(frontPath).readAsBytes();
    final backBytes = await File(backPath).readAsBytes();
    return Isolate.run(
      () => _composeIdCardSync(frontBytes, backBytes, width, height, jpegQuality),
    );
  }

  Future<Uint8List> reencodeImage({
    required String sourcePath,
    required int maxDimension,
    required int jpegQuality,
    bool asPng = false,
  }) async {
    final bytes = await File(sourcePath).readAsBytes();
    return Isolate.run(() {
      final decoded = img.decodeImage(bytes);
      if (decoded == null) throw const FormatException('Could not decode image file.');
      var work = img.bakeOrientation(decoded);
      if (math.max(work.width, work.height) > maxDimension) {
        work = work.width >= work.height
            ? img.copyResize(work, width: maxDimension, interpolation: img.Interpolation.average)
            : img.copyResize(work, height: maxDimension, interpolation: img.Interpolation.average);
      }
      return Uint8List.fromList(
        asPng ? img.encodePng(work) : img.encodeJpg(work, quality: jpegQuality.clamp(15, 98)),
      );
    });
  }

  // ---------------------------------------------------------------------------
  // Pure Static Algorithms (also directly unit-testable)
  // ---------------------------------------------------------------------------

  /// Automatic document edge detection via Gaussian smoothing, Sobel gradients,
  /// adaptive magnitude thresholding, and extremal quadrilateral estimation.
  static EdgeDetectionResult detectDocumentEdges(Uint8List bytes) {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      return const EdgeDetectionResult(
        corners: CornerPoint.defaultInset,
        confidence: 0.0,
        foundQuad: false,
      );
    }

    final oriented = img.bakeOrientation(decoded);
    const maxDim = AppConstants.analysisDimension;
    final small = oriented.width >= oriented.height
        ? img.copyResize(oriented, width: maxDim, interpolation: img.Interpolation.average)
        : img.copyResize(oriented, height: maxDim, interpolation: img.Interpolation.average);

    final w = small.width;
    final h = small.height;
    final gray = Float32List(w * h);

    // 1. Luminance grayscale.
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final px = small.getPixel(x, y);
        gray[y * w + x] = 0.299 * px.r + 0.587 * px.g + 0.114 * px.b;
      }
    }

    // 2. Separable 3x3 box/Gaussian blur to reduce paper grain noise.
    final smooth = Float32List(w * h);
    for (var y = 1; y < h - 1; y++) {
      for (var x = 1; x < w - 1; x++) {
        final sum =
            gray[(y - 1) * w + (x - 1)] +
            2 * gray[(y - 1) * w + x] +
            gray[(y - 1) * w + (x + 1)] +
            2 * gray[y * w + (x - 1)] +
            4 * gray[y * w + x] +
            2 * gray[y * w + (x + 1)] +
            gray[(y + 1) * w + (x - 1)] +
            2 * gray[(y + 1) * w + x] +
            gray[(y + 1) * w + (x + 1)];
        smooth[y * w + x] = sum / 16.0;
      }
    }

    // 3. Sobel gradient magnitude.
    final mag = Float32List(w * h);
    double sumMag = 0;
    double maxMag = 0;
    var count = 0;
    for (var y = 2; y < h - 2; y++) {
      for (var x = 2; x < w - 2; x++) {
        final gx = -smooth[(y - 1) * w + (x - 1)] +
            smooth[(y - 1) * w + (x + 1)] -
            2 * smooth[y * w + (x - 1)] +
            2 * smooth[y * w + (x + 1)] -
            smooth[(y + 1) * w + (x - 1)] +
            smooth[(y + 1) * w + (x + 1)];
        final gy = -smooth[(y - 1) * w + (x - 1)] -
            2 * smooth[(y - 1) * w + x] -
            smooth[(y - 1) * w + (x + 1)] +
            smooth[(y + 1) * w + (x - 1)] +
            2 * smooth[(y + 1) * w + x] +
            smooth[(y + 1) * w + (x + 1)];
        final m = math.sqrt(gx * gx + gy * gy);
        mag[y * w + x] = m;
        sumMag += m;
        if (m > maxMag) maxMag = m;
        count++;
      }
    }

    if (count == 0 || maxMag < 25) {
      return const EdgeDetectionResult(
        corners: CornerPoint.defaultInset,
        confidence: 0.0,
        foundQuad: false,
      );
    }

    final meanMag = sumMag / count;
    final threshold = math.max(meanMag * 2.1, maxMag * 0.24);

    // 4. Find outer bright-region / strong-edge points via directional ray scans.
    // We also support dark-on-light and light-on-dark by tracking strongest outer edges.
    final edgePts = <_Pt>[];
    for (var y = 3; y < h - 3; y++) {
      for (var x = 3; x < w - 3; x++) {
        if (mag[y * w + x] >= threshold) {
          edgePts.add(_Pt(x.toDouble(), y.toDouble()));
        }
      }
    }

    if (edgePts.length < 40) {
      return const EdgeDetectionResult(
        corners: CornerPoint.defaultInset,
        confidence: 0.15,
        foundQuad: false,
      );
    }

    // 5. Find bounding bright/paper mask by comparing against border background median.
    // Fallback robustly to extremal sum/diff corners of strong edge points.
    final borderSamples = <double>[];
    for (var x = 0; x < w; x += 2) {
      borderSamples.add(smooth[x]);
      borderSamples.add(smooth[(h - 1) * w + x]);
    }
    for (var y = 0; y < h; y += 2) {
      borderSamples.add(smooth[y * w]);
      borderSamples.add(smooth[y * w + (w - 1)]);
    }
    borderSamples.sort();
    final bgLum = borderSamples[borderSamples.length ~/ 2];

    final fgPts = <_Pt>[];
    final diffThreshold = 34.0;
    for (var y = 2; y < h - 2; y++) {
      for (var x = 2; x < w - 2; x++) {
        final l = smooth[y * w + x];
        final isBrightDoc = l - bgLum > diffThreshold;
        final isDarkDoc = bgLum - l > diffThreshold + 12;
        if (isBrightDoc || isDarkDoc) {
          fgPts.add(_Pt(x.toDouble(), y.toDouble()));
        }
      }
    }

    final candidates = (fgPts.length > (w * h * 0.08) && fgPts.length < (w * h * 0.92))
        ? fgPts
        : edgePts;

    // Extremal corner candidates:
    // TL minimizes (x + y), BR maximizes (x + y)
    // TR maximizes (x - y), BL minimizes (x - y)
    var tl = candidates.first;
    var tr = candidates.first;
    var br = candidates.first;
    var bl = candidates.first;

    var minSum = double.infinity;
    var maxSum = -double.infinity;
    var maxDiff = -double.infinity;
    var minDiff = double.infinity;

    for (final pt in candidates) {
      final sum = pt.x + pt.y;
      final diff = pt.x - pt.y;
      if (sum < minSum) {
        minSum = sum;
        tl = pt;
      }
      if (sum > maxSum) {
        maxSum = sum;
        br = pt;
      }
      if (diff > maxDiff) {
        maxDiff = diff;
        tr = pt;
      }
      if (diff < minDiff) {
        minDiff = diff;
        bl = pt;
      }
    }

    final normCorners = <CornerPoint>[
      CornerPoint(tl.x / (w - 1), tl.y / (h - 1)).clamp(),
      CornerPoint(tr.x / (w - 1), tr.y / (h - 1)).clamp(),
      CornerPoint(br.x / (w - 1), br.y / (h - 1)).clamp(),
      CornerPoint(bl.x / (w - 1), bl.y / (h - 1)).clamp(),
    ];

    final areaFrac = _quadArea(normCorners);
    final isPlausible = areaFrac >= 0.10 && areaFrac <= 0.98;
    if (!isPlausible) {
      return const EdgeDetectionResult(
        corners: CornerPoint.defaultInset,
        confidence: 0.25,
        foundQuad: false,
      );
    }

    final confidence = (areaFrac > 0.2 && candidates == fgPts ? 0.88 : 0.66)
        .clamp(0.0, 0.98)
        .toDouble();

    return EdgeDetectionResult(
      corners: normCorners,
      confidence: confidence,
      foundQuad: true,
    );
  }

  /// Real Laplacian variance sharpness score for blur detection.
  static BlurAnalysisResult analyzeBlur(Uint8List bytes) {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      return const BlurAnalysisResult(variance: 0, isBlurry: true);
    }
    final small = decoded.width >= decoded.height
        ? img.copyResize(decoded, width: 320, interpolation: img.Interpolation.average)
        : img.copyResize(decoded, height: 320, interpolation: img.Interpolation.average);
    return analyzeBlurFromImage(small);
  }

  static BlurAnalysisResult analyzeBlurFromImage(img.Image image) {
    final w = image.width;
    final h = image.height;
    final gray = Float32List(w * h);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final px = image.getPixel(x, y);
        gray[y * w + x] = 0.299 * px.r + 0.587 * px.g + 0.114 * px.b;
      }
    }

    double sum = 0;
    double sumSq = 0;
    var n = 0;
    for (var y = 1; y < h - 1; y++) {
      for (var x = 1; x < w - 1; x++) {
        final lap = gray[(y - 1) * w + x] +
            gray[(y + 1) * w + x] +
            gray[y * w + (x - 1)] +
            gray[y * w + (x + 1)] -
            4 * gray[y * w + x];
        sum += lap;
        sumSq += lap * lap;
        n++;
      }
    }
    if (n == 0) return const BlurAnalysisResult(variance: 0, isBlurry: true);
    final mean = sum / n;
    final variance = (sumSq / n) - (mean * mean);
    return BlurAnalysisResult(
      variance: variance,
      isBlurry: variance < AppConstants.blurThreshold,
    );
  }

  /// Computes normalized Mean Absolute Difference (MAD) between two downsampled
  /// grayscale luminance arrays for auto-capture camera stability detection.
  static double computeFrameStabilityMad(Uint8List prevLuma, Uint8List currLuma) {
    final len = math.min(prevLuma.length, currLuma.length);
    if (len == 0) return 999.0;
    var sum = 0;
    for (var i = 0; i < len; i++) {
      sum += (prevLuma[i] - currLuma[i]).abs();
    }
    return sum / len;
  }

  /// True 4-point projective homography perspective warp using bilinear interpolation.
  static img.Image warpPerspective(img.Image src, List<CornerPoint> corners) {
    if (corners.length != 4) return src;
    final sw = src.width.toDouble();
    final sh = src.height.toDouble();

    final pTL = _Pt(corners[0].x * (sw - 1), corners[0].y * (sh - 1));
    final pTR = _Pt(corners[1].x * (sw - 1), corners[1].y * (sh - 1));
    final pBR = _Pt(corners[2].x * (sw - 1), corners[2].y * (sh - 1));
    final pBL = _Pt(corners[3].x * (sw - 1), corners[3].y * (sh - 1));

    // Skip warp if already essentially full frame.
    if (_isNearFullFrame(corners)) {
      return src;
    }

    final topW = _dist(pTL, pTR);
    final botW = _dist(pBL, pBR);
    final leftH = _dist(pTL, pBL);
    final rightH = _dist(pTR, pBR);

    final outW = math.max(120, math.max(topW, botW).round());
    final outH = math.max(120, math.max(leftH, rightH).round());

    // Map destination rectangle -> source quad (inverse mapping prevents holes).
    final dstPts = <_Pt>[
      const _Pt(0, 0),
      _Pt((outW - 1).toDouble(), 0),
      _Pt((outW - 1).toDouble(), (outH - 1).toDouble()),
      _Pt(0, (outH - 1).toDouble()),
    ];
    final srcPts = <_Pt>[pTL, pTR, pBR, pBL];

    final hMat = _solveHomography(dstPts, srcPts);
    if (hMat == null) return src;

    final out = img.Image(width: outW, height: outH);
    for (var y = 0; y < outH; y++) {
      for (var x = 0; x < outW; x++) {
        final denom = hMat[6] * x + hMat[7] * y + hMat[8];
        if (denom.abs() < 1e-8) continue;
        final sx = (hMat[0] * x + hMat[1] * y + hMat[2]) / denom;
        final sy = (hMat[3] * x + hMat[4] * y + hMat[5]) / denom;
        final px = _sampleBilinear(src, sx, sy);
        out.setPixelRgba(x, y, px.$1, px.$2, px.$3, 255);
      }
    }
    return out;
  }

  /// Apply any of the 9 ScanPocket enhancement filters plus manual adjustments.
  static img.Image applyFilterAndAdjustments(
    img.Image input,
    FilterType filter,
    ImageAdjustments adjustments,
  ) {
    var work = img.Image.from(input);

    switch (filter) {
      case FilterType.original:
        break;
      case FilterType.grayscale:
        _applyGrayscale(work);
      case FilterType.magicColor:
        _applyShadowRemoval(work, strength: 0.72);
        _applyContrastStretch(work, lowPct: 0.015, highPct: 0.985);
        _applySaturationBoost(work, 1.18);
        _applyUnsharpMask(work, amount: 0.45);
      case FilterType.blackAndWhite:
        _applyAdaptiveThreshold(work, windowFraction: 0.075, bias: 13.0);
      case FilterType.highContrast:
        _applyContrastStretch(work, lowPct: 0.03, highPct: 0.96);
        _applyGammaSCurve(work, strength: 1.45);
      case FilterType.whiteboard:
        _applyShadowRemoval(work, strength: 0.92);
        _applyContrastStretch(work, lowPct: 0.01, highPct: 0.94);
        _applySaturationBoost(work, 1.28);
        _applyBrightness(work, 0.08);
      case FilterType.textEnhance:
        _applyShadowRemoval(work, strength: 0.88);
        _applyContrastStretch(work, lowPct: 0.02, highPct: 0.95);
        _applyUnsharpMask(work, amount: 0.85);
      case FilterType.auto:
        final stats = _computeStats(work);
        _applyShadowRemoval(work, strength: stats.variance > 1800 ? 0.5 : 0.78);
        _applyContrastStretch(work, lowPct: 0.015, highPct: 0.985);
        if (stats.meanSat > 0.14) {
          _applySaturationBoost(work, 1.12);
        }
        _applyUnsharpMask(work, amount: 0.38);
      case FilterType.shadowReduction:
        _applyShadowRemoval(work, strength: 0.95);
        _applyContrastStretch(work, lowPct: 0.01, highPct: 0.99);
    }

    if (!adjustments.isNeutral) {
      if (adjustments.brightness.abs() >= 0.005) {
        _applyBrightness(work, adjustments.brightness);
      }
      if (adjustments.contrast.abs() >= 0.005) {
        _applyContrastFactor(work, 1.0 + adjustments.contrast * 0.9);
      }
      if (adjustments.saturation.abs() >= 0.005) {
        _applySaturationBoost(work, (1.0 + adjustments.saturation).clamp(0.0, 2.2));
      }
      if (adjustments.sharpness >= 0.005) {
        _applyUnsharpMask(work, amount: adjustments.sharpness * 1.15);
      }
    }

    return work;
  }

  // ---------------------------------------------------------------------------
  // Internal Pipeline & Filter Math
  // ---------------------------------------------------------------------------

  static ProcessedImageResult _processPipelineSync({
    required Uint8List sourceBytes,
    required List<CornerPoint> corners,
    required FilterType filter,
    required ImageAdjustments adjustments,
    required int rotationDegrees,
    required int maxDimension,
    required int jpegQuality,
    required List<PageAnnotation> annotations,
    required Map<String, Uint8List> signatureBytesMap,
  }) {
    final decoded = img.decodeImage(sourceBytes);
    if (decoded == null) {
      throw const FormatException('Unable to decode image file.');
    }

    var work = img.bakeOrientation(decoded);

    // Pre-limit extreme camera frames (e.g. 50MP) before warp to keep RAM low.
    final preMax = math.max(maxDimension, 2200);
    if (math.max(work.width, work.height) > preMax) {
      work = work.width >= work.height
          ? img.copyResize(work, width: preMax, interpolation: img.Interpolation.average)
          : img.copyResize(work, height: preMax, interpolation: img.Interpolation.average);
    }

    // 1. Perspective correction.
    work = warpPerspective(work, corners);

    // 2. Rotation.
    final rot = ((rotationDegrees % 360) + 360) % 360;
    if (rot != 0) {
      work = img.copyRotate(work, angle: rot);
    }

    // 3. Resize to requested output dimension.
    if (math.max(work.width, work.height) > maxDimension) {
      work = work.width >= work.height
          ? img.copyResize(work, width: maxDimension, interpolation: img.Interpolation.average)
          : img.copyResize(work, height: maxDimension, interpolation: img.Interpolation.average);
    }

    // 4. Filter + manual adjustments.
    work = applyFilterAndAdjustments(work, filter, adjustments);

    // 5. Flatten annotations (including permanent pixel-level redaction).
    if (annotations.isNotEmpty) {
      _burnAnnotations(work, annotations, signatureBytesMap);
    }

    final encoded = Uint8List.fromList(
      img.encodeJpg(work, quality: jpegQuality.clamp(20, 96)),
    );
    final thumbImg = work.width > AppConstants.maxThumbWidth
        ? img.copyResize(
            work,
            width: AppConstants.maxThumbWidth,
            interpolation: img.Interpolation.average,
          )
        : work;
    final thumbBytes = Uint8List.fromList(img.encodeJpg(thumbImg, quality: 72));

    return ProcessedImageResult(
      imageBytes: encoded,
      thumbnailBytes: thumbBytes,
      width: work.width,
      height: work.height,
    );
  }

  static Uint8List _generateThumbnailSync(Uint8List bytes, int maxWidth) {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return bytes;
    var work = img.bakeOrientation(decoded);
    if (work.width > maxWidth) {
      work = img.copyResize(work, width: maxWidth, interpolation: img.Interpolation.average);
    }
    return Uint8List.fromList(img.encodeJpg(work, quality: 72));
  }

  static Uint8List _composeIdCardSync(
    Uint8List frontBytes,
    Uint8List backBytes,
    int pageW,
    int pageH,
    int jpegQuality,
  ) {
    final canvas = img.Image(width: pageW, height: pageH);
    img.fill(canvas, color: img.ColorRgb8(255, 255, 255));

    final frontRaw = img.decodeImage(frontBytes);
    final backRaw = img.decodeImage(backBytes);
    if (frontRaw == null || backRaw == null) {
      throw const FormatException('Could not decode one or both ID card images.');
    }

    final front = img.bakeOrientation(frontRaw);
    final back = img.bakeOrientation(backRaw);

    final slotW = (pageW * 0.72).round();
    final slotH = (slotW * 53.98 / 85.6).round(); // ISO/IEC 7810 ID-1 ratio!
    final leftX = (pageW - slotW) ~/ 2;
    final topY1 = (pageH * 0.14).round();
    final topY2 = (pageH * 0.54).round();

    void drawCard(img.Image card, int x, int y) {
      final scale = math.min(slotW / card.width, slotH / card.height);
      final dw = math.max(1, (card.width * scale).round());
      final dh = math.max(1, (card.height * scale).round());
      final resized = img.copyResize(card, width: dw, height: dh, interpolation: img.Interpolation.average);
      final ox = x + (slotW - dw) ~/ 2;
      final oy = y + (slotH - dh) ~/ 2;
      // Subtle guide rectangle around ID-1 card bounds.
      img.drawRect(
        canvas,
        x1: x - 4,
        y1: y - 4,
        x2: x + slotW + 4,
        y2: y + slotH + 4,
        color: img.ColorRgb8(203, 213, 225),
        thickness: 2,
      );
      img.compositeImage(canvas, resized, dstX: ox, dstY: oy);
    }

    drawCard(front, leftX, topY1);
    drawCard(back, leftX, topY2);

    return Uint8List.fromList(img.encodeJpg(canvas, quality: jpegQuality));
  }

  static void _burnAnnotations(
    img.Image image,
    List<PageAnnotation> annotations,
    Map<String, Uint8List> sigBytesMap,
  ) {
    final w = image.width.toDouble();
    final h = image.height.toDouble();
    final minDim = math.min(w, h);

    for (final a in annotations) {
      final r = (a.colorValue >> 16) & 0xFF;
      final g = (a.colorValue >> 8) & 0xFF;
      final b = a.colorValue & 0xFF;
      final stroke = math.max(1, (a.strokeWidth * minDim).round());

      switch (a.kind) {
        case AnnotationKind.redact:
          if (a.points.isNotEmpty) {
            final p = a.points.first;
            final x1 = (p.x * w).round().clamp(0, image.width - 1);
            final y1 = (p.y * h).round().clamp(0, image.height - 1);
            final x2 = ((p.x + a.width) * w).round().clamp(0, image.width - 1);
            final y2 = ((p.y + a.height) * h).round().clamp(0, image.height - 1);
            img.fillRect(
              image,
              x1: math.min(x1, x2),
              y1: math.min(y1, y2),
              x2: math.max(x1, x2),
              y2: math.max(y1, y2),
              color: img.ColorRgb8(0, 0, 0),
            );
          }
        case AnnotationKind.draw:
          for (var i = 0; i < a.points.length - 1; i++) {
            final p1 = a.points[i];
            final p2 = a.points[i + 1];
            img.drawLine(
              image,
              x1: (p1.x * w).round(),
              y1: (p1.y * h).round(),
              x2: (p2.x * w).round(),
              y2: (p2.y * h).round(),
              color: img.ColorRgba8(r, g, b, (a.opacity * 255).round().clamp(1, 255)),
              thickness: stroke,
            );
          }
        case AnnotationKind.highlight:
          if (a.points.length >= 2) {
            final alpha = (a.opacity.clamp(0.15, 0.5) * 255).round();
            for (var i = 0; i < a.points.length - 1; i++) {
              final p1 = a.points[i];
              final p2 = a.points[i + 1];
              img.drawLine(
                image,
                x1: (p1.x * w).round(),
                y1: (p1.y * h).round(),
                x2: (p2.x * w).round(),
                y2: (p2.y * h).round(),
                color: img.ColorRgba8(r, g, b, alpha),
                thickness: math.max(stroke * 4, 14),
              );
            }
          }
        case AnnotationKind.text:
          if (a.text != null && a.text!.isNotEmpty && a.points.isNotEmpty) {
            final p = a.points.first;
            img.drawString(
              image,
              a.text!,
              font: img.arial24,
              x: (p.x * w).round().clamp(0, image.width - 10),
              y: (p.y * h).round().clamp(0, image.height - 10),
              color: img.ColorRgb8(r, g, b),
            );
          }
        case AnnotationKind.signature:
          if (a.signaturePath != null && a.points.isNotEmpty) {
            final raw = sigBytesMap[a.signaturePath!];
            if (raw != null) {
              final sigImg = img.decodeImage(raw);
              if (sigImg != null) {
                final p = a.points.first;
                final dw = math.max(24, (a.width * w).round());
                final dh = math.max(16, (a.height * h).round());
                final resized = img.copyResize(sigImg, width: dw, height: dh);
                img.compositeImage(
                  image,
                  resized,
                  dstX: (p.x * w).round().clamp(0, math.max(0, image.width - dw)),
                  dstY: (p.y * h).round().clamp(0, math.max(0, image.height - dh)),
                );
              }
            }
          }
      }
    }
  }

  static void _applyGrayscale(img.Image image) {
    for (final px in image) {
      final y = (0.299 * px.r + 0.587 * px.g + 0.114 * px.b).round().clamp(0, 255);
      px
        ..r = y
        ..g = y
        ..b = y;
    }
  }

  /// Bradley-Roth integral-image adaptive thresholding for crisp B&W scans even under shadows.
  static void _applyAdaptiveThreshold(
    img.Image image, {
    double windowFraction = 0.08,
    double bias = 12.0,
  }) {
    final w = image.width;
    final h = image.height;
    final integral = Int64List((w + 1) * (h + 1));
    final gray = Uint8List(w * h);

    for (var y = 0; y < h; y++) {
      var rowSum = 0;
      for (var x = 0; x < w; x++) {
        final px = image.getPixel(x, y);
        final g = (0.299 * px.r + 0.587 * px.g + 0.114 * px.b).round().clamp(0, 255);
        gray[y * w + x] = g;
        rowSum += g;
        integral[(y + 1) * (w + 1) + (x + 1)] = integral[y * (w + 1) + (x + 1)] + rowSum;
      }
    }

    final radius = math.max(8, (math.min(w, h) * windowFraction).round() ~/ 2);
    final factor = (100.0 - bias) / 100.0;

    for (var y = 0; y < h; y++) {
      final y0 = math.max(0, y - radius);
      final y1 = math.min(h - 1, y + radius);
      for (var x = 0; x < w; x++) {
        final x0 = math.max(0, x - radius);
        final x1 = math.min(w - 1, x + radius);
        final area = (x1 - x0 + 1) * (y1 - y0 + 1);
        final sum = integral[(y1 + 1) * (w + 1) + (x1 + 1)] -
            integral[y0 * (w + 1) + (x1 + 1)] -
            integral[(y1 + 1) * (w + 1) + x0] +
            integral[y0 * (w + 1) + x0];
        final v = gray[y * w + x] < (sum / area) * factor ? 0 : 255;
        image.setPixelRgba(x, y, v, v, v, 255);
      }
    }
  }

  /// Fast flat-field illumination division using a downsampled box blur background estimate.
  static void _applyShadowRemoval(img.Image image, {required double strength}) {
    final w = image.width;
    final h = image.height;
    final bgScaleW = math.max(16, math.min(64, w ~/ 16));
    final bgScaleH = math.max(16, math.min(64, h ~/ 16));
    final small = img.copyResize(
      image,
      width: bgScaleW,
      height: bgScaleH,
      interpolation: img.Interpolation.average,
    );

    // Light local dilation / max filter to capture paper color ignoring thin ink strokes.
    final dil = img.Image(width: bgScaleW, height: bgScaleH);
    for (var y = 0; y < bgScaleH; y++) {
      for (var x = 0; x < bgScaleW; x++) {
        num maxR = 0, maxG = 0, maxB = 0;
        for (var dy = -2; dy <= 2; dy++) {
          final yy = (y + dy).clamp(0, bgScaleH - 1);
          for (var dx = -2; dx <= 2; dx++) {
            final xx = (x + dx).clamp(0, bgScaleW - 1);
            final p = small.getPixel(xx, yy);
            if (p.r > maxR) maxR = p.r;
            if (p.g > maxG) maxG = p.g;
            if (p.b > maxB) maxB = p.b;
          }
        }
        dil.setPixelRgba(x, y, maxR.toInt(), maxG.toInt(), maxB.toInt(), 255);
      }
    }

    final smoothed = img.gaussianBlur(dil, radius: 2);
    final bg = img.copyResize(
      smoothed,
      width: w,
      height: h,
      interpolation: img.Interpolation.linear,
    );

    final invStrength = 1.0 - strength;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final px = image.getPixel(x, y);
        final bp = bg.getPixel(x, y);
        final nr = (px.r * 246.0 / math.max(30.0, bp.r.toDouble())).clamp(0.0, 255.0);
        final ng = (px.g * 246.0 / math.max(30.0, bp.g.toDouble())).clamp(0.0, 255.0);
        final nb = (px.b * 246.0 / math.max(30.0, bp.b.toDouble())).clamp(0.0, 255.0);
        px
          ..r = (px.r * invStrength + nr * strength).round().clamp(0, 255)
          ..g = (px.g * invStrength + ng * strength).round().clamp(0, 255)
          ..b = (px.b * invStrength + nb * strength).round().clamp(0, 255);
      }
    }
  }

  static void _applyContrastStretch(
    img.Image image, {
    double lowPct = 0.02,
    double highPct = 0.98,
  }) {
    final hist = Int32List(256);
    var total = 0;
    for (final px in image) {
      final y = (0.299 * px.r + 0.587 * px.g + 0.114 * px.b).round().clamp(0, 255);
      hist[y]++;
      total++;
    }
    if (total == 0) return;

    final lowTarget = (total * lowPct).round();
    final highTarget = (total * highPct).round();
    var cum = 0;
    var low = 0;
    var high = 255;
    for (var i = 0; i < 256; i++) {
      cum += hist[i];
      if (cum >= lowTarget) {
        low = i;
        break;
      }
    }
    cum = 0;
    for (var i = 0; i < 256; i++) {
      cum += hist[i];
      if (cum >= highTarget) {
        high = i;
        break;
      }
    }
    if (high <= low + 10) return;

    final scale = 255.0 / (high - low);
    for (final px in image) {
      px
        ..r = ((px.r - low) * scale).round().clamp(0, 255)
        ..g = ((px.g - low) * scale).round().clamp(0, 255)
        ..b = ((px.b - low) * scale).round().clamp(0, 255);
    }
  }

  static void _applyGammaSCurve(img.Image image, {double strength = 1.4}) {
    final lut = Uint8List(256);
    for (var i = 0; i < 256; i++) {
      final x = i / 255.0;
      final s = x < 0.5
          ? 0.5 * math.pow(2 * x, strength)
          : 1.0 - 0.5 * math.pow(2 * (1 - x), strength);
      lut[i] = (s * 255.0).round().clamp(0, 255);
    }
    for (final px in image) {
      px
        ..r = lut[px.r.toInt().clamp(0, 255)]
        ..g = lut[px.g.toInt().clamp(0, 255)]
        ..b = lut[px.b.toInt().clamp(0, 255)];
    }
  }

  static void _applyBrightness(img.Image image, double brightness) {
    final delta = brightness * 95.0;
    for (final px in image) {
      px
        ..r = (px.r + delta).round().clamp(0, 255)
        ..g = (px.g + delta).round().clamp(0, 255)
        ..b = (px.b + delta).round().clamp(0, 255);
    }
  }

  static void _applyContrastFactor(img.Image image, double factor) {
    for (final px in image) {
      px
        ..r = ((px.r - 128) * factor + 128).round().clamp(0, 255)
        ..g = ((px.g - 128) * factor + 128).round().clamp(0, 255)
        ..b = ((px.b - 128) * factor + 128).round().clamp(0, 255);
    }
  }

  static void _applySaturationBoost(img.Image image, double factor) {
    for (final px in image) {
      final lum = 0.299 * px.r + 0.587 * px.g + 0.114 * px.b;
      px
        ..r = (lum + (px.r - lum) * factor).round().clamp(0, 255)
        ..g = (lum + (px.g - lum) * factor).round().clamp(0, 255)
        ..b = (lum + (px.b - lum) * factor).round().clamp(0, 255);
    }
  }

  static void _applyUnsharpMask(img.Image image, {double amount = 0.5}) {
    final blurred = img.gaussianBlur(img.Image.from(image), radius: 1);
    final w = image.width;
    final h = image.height;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final px = image.getPixel(x, y);
        final bp = blurred.getPixel(x, y);
        px
          ..r = (px.r + (px.r - bp.r) * amount).round().clamp(0, 255)
          ..g = (px.g + (px.g - bp.g) * amount).round().clamp(0, 255)
          ..b = (px.b + (px.b - bp.b) * amount).round().clamp(0, 255);
      }
    }
  }

  static _ImgStats _computeStats(img.Image image) {
    double sumL = 0, sumLSq = 0, sumSat = 0;
    var n = 0;
    for (var y = 0; y < image.height; y += 2) {
      for (var x = 0; x < image.width; x += 2) {
        final px = image.getPixel(x, y);
        final l = 0.299 * px.r + 0.587 * px.g + 0.114 * px.b;
        sumL += l;
        sumLSq += l * l;
        final maxC = math.max(px.r, math.max(px.g, px.b)).toDouble();
        final minC = math.min(px.r, math.min(px.g, px.b)).toDouble();
        sumSat += maxC > 0 ? (maxC - minC) / maxC : 0;
        n++;
      }
    }
    if (n == 0) return const _ImgStats(variance: 0, meanSat: 0);
    final meanL = sumL / n;
    return _ImgStats(
      variance: (sumLSq / n) - meanL * meanL,
      meanSat: sumSat / n,
    );
  }

  // ---------------------------------------------------------------------------
  // Geometry & Homography Solver
  // ---------------------------------------------------------------------------

  static bool _isNearFullFrame(List<CornerPoint> c) {
    const eps = 0.012;
    return c[0].x <= eps &&
        c[0].y <= eps &&
        c[1].x >= 1 - eps &&
        c[1].y <= eps &&
        c[2].x >= 1 - eps &&
        c[2].y >= 1 - eps &&
        c[3].x <= eps &&
        c[3].y >= 1 - eps;
  }

  static double _dist(_Pt a, _Pt b) => math.sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y));

  static double _quadArea(List<CornerPoint> pts) {
    if (pts.length != 4) return 0;
    double sum = 0;
    for (var i = 0; i < 4; i++) {
      final a = pts[i];
      final b = pts[(i + 1) % 4];
      sum += a.x * b.y - b.x * a.y;
    }
    return sum.abs() * 0.5;
  }

  /// Solves 8x8 linear system for projective homography matrix H (with h8 = 1).
  static List<double>? _solveHomography(List<_Pt> src, List<_Pt> dst) {
    final a = List.generate(8, (_) => List<double>.filled(9, 0.0));
    for (var i = 0; i < 4; i++) {
      final sx = src[i].x;
      final sy = src[i].y;
      final dx = dst[i].x;
      final dy = dst[i].y;

      a[2 * i][0] = sx;
      a[2 * i][1] = sy;
      a[2 * i][2] = 1;
      a[2 * i][6] = -dx * sx;
      a[2 * i][7] = -dx * sy;
      a[2 * i][8] = dx;

      a[2 * i + 1][3] = sx;
      a[2 * i + 1][4] = sy;
      a[2 * i + 1][5] = 1;
      a[2 * i + 1][6] = -dy * sx;
      a[2 * i + 1][7] = -dy * sy;
      a[2 * i + 1][8] = dy;
    }

    // Gaussian elimination with partial pivoting.
    for (var col = 0; col < 8; col++) {
      var pivot = col;
      for (var row = col + 1; row < 8; row++) {
        if (a[row][col].abs() > a[pivot][col].abs()) pivot = row;
      }
      if (a[pivot][col].abs() < 1e-10) return null;
      if (pivot != col) {
        final tmp = a[col];
        a[col] = a[pivot];
        a[pivot] = tmp;
      }
      final div = a[col][col];
      for (var j = col; j <= 8; j++) {
        a[col][j] /= div;
      }
      for (var row = 0; row < 8; row++) {
        if (row == col) continue;
        final factor = a[row][col];
        for (var j = col; j <= 8; j++) {
          a[row][j] -= factor * a[col][j];
        }
      }
    }

    return <double>[
      a[0][8],
      a[1][8],
      a[2][8],
      a[3][8],
      a[4][8],
      a[5][8],
      a[6][8],
      a[7][8],
      1.0,
    ];
  }

  static (int, int, int) _sampleBilinear(img.Image src, double x, double y) {
    final cx = x.clamp(0.0, (src.width - 1).toDouble());
    final cy = y.clamp(0.0, (src.height - 1).toDouble());
    final x0 = cx.floor();
    final y0 = cy.floor();
    final x1 = math.min(x0 + 1, src.width - 1);
    final y1 = math.min(y0 + 1, src.height - 1);
    final fx = cx - x0;
    final fy = cy - y0;

    final p00 = src.getPixel(x0, y0);
    final p10 = src.getPixel(x1, y0);
    final p01 = src.getPixel(x0, y1);
    final p11 = src.getPixel(x1, y1);

    int interp(num c00, num c10, num c01, num c11) {
      final top = c00 + (c10 - c00) * fx;
      final bot = c01 + (c11 - c01) * fx;
      return (top + (bot - top) * fy).round().clamp(0, 255);
    }

    return (
      interp(p00.r, p10.r, p01.r, p11.r),
      interp(p00.g, p10.g, p01.g, p11.g),
      interp(p00.b, p10.b, p01.b, p11.b),
    );
  }
}

class _Pt {
  final double x;
  final double y;
  const _Pt(this.x, this.y);
}

class _ImgStats {
  final double variance;
  final double meanSat;
  const _ImgStats({required this.variance, required this.meanSat});
}
