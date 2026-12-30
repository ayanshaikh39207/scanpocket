import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_colors.dart';
import '../../models/scan_models.dart';
import '../../providers/app_state_provider.dart';
import '../../widgets/loading_overlay.dart';

/// Interactive manual 4-corner perspective adjustment screen backed by the
/// real homography warp inside [ImageProcessingService].
class CropAdjustScreen extends StatefulWidget {
  const CropAdjustScreen({super.key, required this.page});
  final DocumentPageModel page;

  @override
  State<CropAdjustScreen> createState() => _CropAdjustScreenState();
}

class _CropAdjustScreenState extends State<CropAdjustScreen> {
  late List<CornerPoint> _corners;
  late int _rotation;
  int? _activeHandle;
  bool _busy = false;
  Size _imgSize = const Size(1000, 1400);

  @override
  void initState() {
    super.initState();
    _corners = List<CornerPoint>.from(widget.page.cropCorners);
    if (_corners.length != 4) {
      _corners = List<CornerPoint>.from(CornerPoint.fullFrame);
    }
    _rotation = widget.page.rotationDegrees;
    _resolveImageSize();
  }

  Future<void> _resolveImageSize() async {
    final file = File(widget.page.originalPath);
    if (!await file.exists()) return;
    final bytes = await file.readAsBytes();
    final decoded = await decodeImageFromList(bytes);
    if (mounted) {
      setState(() => _imgSize = Size(decoded.width.toDouble(), decoded.height.toDouble()));
    }
  }

  Future<void> _autoDetect() async {
    setState(() => _busy = true);
    try {
      final result = await context
          .read<AppStateProvider>()
          .imageProcessor
          .detectDocumentEdgesFromFile(widget.page.originalPath);
      if (!mounted) return;
      setState(() => _corners = List<CornerPoint>.from(result.corners));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.foundQuad
                ? 'Detected document edges (${(result.confidence * 100).round()}% confidence)'
                : 'No strong boundary found — adjusted to inset frame.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _apply() async {
    setState(() => _busy = true);
    try {
      final updated = await context.read<AppStateProvider>().reprocessPage(
            page: widget.page,
            corners: _corners,
            rotationDegrees: _rotation,
          );
      if (!mounted) return;
      Navigator.pop(context, updated);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to warp perspective: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Rect _fittedRect(Size container) {
    final imgAspect = _imgSize.width / math.max(1.0, _imgSize.height);
    final boxAspect = container.width / math.max(1.0, container.height);
    double w, h;
    if (imgAspect > boxAspect) {
      w = container.width;
      h = w / imgAspect;
    } else {
      h = container.height;
      w = h * imgAspect;
    }
    final left = (container.width - w) / 2;
    final top = (container.height - h) / 2;
    return Rect.fromLTWH(left, top, w, h);
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            foregroundColor: Colors.white,
            title: const Text('Crop & Perspective', style: TextStyle(color: Colors.white)),
            actions: [
              TextButton(
                onPressed: () => setState(() => _corners = List.from(CornerPoint.fullFrame)),
                child: const Text('Full', style: TextStyle(color: Colors.white70)),
              ),
              FilledButton(
                onPressed: _apply,
                child: const Text('Apply'),
              ),
              const SizedBox(width: 10),
            ],
          ),
          body: Column(
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final box = Size(constraints.maxWidth, constraints.maxHeight);
                      final rect = _fittedRect(box);
                      return GestureDetector(
                        onPanStart: (d) {
                          var bestIdx = -1;
                          var bestDist = 44.0;
                          for (var i = 0; i < 4; i++) {
                            final pt = Offset(
                              rect.left + _corners[i].x * rect.width,
                              rect.top + _corners[i].y * rect.height,
                            );
                            final dist = (pt - d.localPosition).distance;
                            if (dist < bestDist) {
                              bestDist = dist;
                              bestIdx = i;
                            }
                          }
                          setState(() => _activeHandle = bestIdx == -1 ? null : bestIdx);
                        },
                        onPanUpdate: (d) {
                          if (_activeHandle == null) return;
                          final nx = ((d.localPosition.dx - rect.left) / rect.width)
                              .clamp(0.0, 1.0);
                          final ny = ((d.localPosition.dy - rect.top) / rect.height)
                              .clamp(0.0, 1.0);
                          setState(() {
                            _corners[_activeHandle!] = CornerPoint(nx, ny);
                          });
                        },
                        onPanEnd: (_) => setState(() => _activeHandle = null),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Positioned.fromRect(
                              rect: rect,
                              child: Image.file(
                                File(widget.page.originalPath),
                                fit: BoxFit.fill,
                              ),
                            ),
                            CustomPaint(
                              painter: _QuadOverlayPainter(
                                rect: rect,
                                corners: _corners,
                                activeIndex: _activeHandle,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                color: const Color(0xFF0F172A),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    TextButton.icon(
                      style: TextButton.styleFrom(foregroundColor: Colors.white),
                      onPressed: _autoDetect,
                      icon: const Icon(Icons.auto_fix_high_rounded),
                      label: const Text('Auto Detect'),
                    ),
                    TextButton.icon(
                      style: TextButton.styleFrom(foregroundColor: Colors.white),
                      onPressed: () => setState(() => _rotation = (_rotation - 90) % 360),
                      icon: const Icon(Icons.rotate_left_rounded),
                      label: const Text('Left 90°'),
                    ),
                    TextButton.icon(
                      style: TextButton.styleFrom(foregroundColor: Colors.white),
                      onPressed: () => setState(() => _rotation = (_rotation + 90) % 360),
                      icon: const Icon(Icons.rotate_right_rounded),
                      label: const Text('Right 90°'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        LoadingOverlay(visible: _busy, message: 'Applying perspective correction…'),
      ],
    );
  }
}

class _QuadOverlayPainter extends CustomPainter {
  _QuadOverlayPainter({
    required this.rect,
    required this.corners,
    this.activeIndex,
  });

  final Rect rect;
  final List<CornerPoint> corners;
  final int? activeIndex;

  @override
  void paint(Canvas canvas, Size size) {
    final pts = corners
        .map((c) => Offset(rect.left + c.x * rect.width, rect.top + c.y * rect.height))
        .toList();

    final path = Path()
      ..moveTo(pts[0].dx, pts[0].dy)
      ..lineTo(pts[1].dx, pts[1].dy)
      ..lineTo(pts[2].dx, pts[2].dy)
      ..lineTo(pts[3].dx, pts[3].dy)
      ..close();

    canvas.drawPath(
      path,
      Paint()
        ..color = AppColors.primary.withValues(alpha: 0.16)
        ..style = PaintingStyle.fill,
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = AppColors.primary
        ..strokeWidth = 2.6
        ..style = PaintingStyle.stroke,
    );

    for (var i = 0; i < 4; i++) {
      final isActive = i == activeIndex;
      canvas.drawCircle(
        pts[i],
        isActive ? 16 : 12,
        Paint()..color = isActive ? AppColors.secondary : AppColors.primary,
      );
      canvas.drawCircle(
        pts[i],
        isActive ? 16 : 12,
        Paint()
          ..color = Colors.white
          ..strokeWidth = 2.5
          ..style = PaintingStyle.stroke,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _QuadOverlayPainter old) => true;
}
