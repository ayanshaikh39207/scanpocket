import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';
import '../../core/theme/app_colors.dart';
import '../../models/scan_models.dart';
import '../../providers/app_state_provider.dart';
import '../../widgets/loading_overlay.dart';
import '../scanner/crop_adjust_screen.dart';
import '../scanner/enhance_screen.dart';
import 'signature_pad_screen.dart';

enum _EditorTool { highlight, draw, text, redact }

/// Complete document page editor: Highlight, Draw, Text, Handwritten Signature,
/// Manual Redaction (permanent blackout on export), Undo/Redo, Rotate, Resize, Crop, Enhance.
class DocumentEditorScreen extends StatefulWidget {
  const DocumentEditorScreen({super.key, required this.page});
  final DocumentPageModel page;

  @override
  State<DocumentEditorScreen> createState() => _DocumentEditorScreenState();
}

class _DocumentEditorScreenState extends State<DocumentEditorScreen> {
  final Uuid _uuid = const Uuid();
  late DocumentPageModel _page;
  late List<PageAnnotation> _annotations;
  final List<List<PageAnnotation>> _undoStack = [];
  final List<List<PageAnnotation>> _redoStack = [];

  _EditorTool _tool = _EditorTool.draw;
  Color _activeColor = const Color(0xFF2563EB);
  List<CornerPoint> _activeStroke = [];
  Offset? _redactStart;
  Offset? _redactCurr;
  bool _saving = false;
  Size _imgSize = const Size(1000, 1400);

  @override
  void initState() {
    super.initState();
    _page = widget.page;
    _annotations = List<PageAnnotation>.from(widget.page.annotations);
    _resolveSize();
  }

  Future<void> _resolveSize() async {
    final file = File(_page.processedPath);
    if (!await file.exists()) return;
    final bytes = await file.readAsBytes();
    final decoded = await decodeImageFromList(bytes);
    if (mounted) {
      setState(() => _imgSize = Size(decoded.width.toDouble(), decoded.height.toDouble()));
    }
  }

  void _pushUndo() {
    _undoStack.add(List<PageAnnotation>.from(_annotations));
    _redoStack.clear();
  }

  void _undo() {
    if (_undoStack.isEmpty) return;
    _redoStack.add(List<PageAnnotation>.from(_annotations));
    setState(() => _annotations = _undoStack.removeLast());
  }

  void _redo() {
    if (_redoStack.isEmpty) return;
    _undoStack.add(List<PageAnnotation>.from(_annotations));
    setState(() => _annotations = _redoStack.removeLast());
  }

  Future<void> _addTextAnnotation(CornerPoint at) async {
    final ctrl = TextEditingController();
    final txt = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Add Text'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLines: 3,
          decoration: const InputDecoration(hintText: 'Enter annotation text…'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(context, ctrl.text),
            child: const Text('Place'),
          ),
        ],
      ),
    );
    if (txt == null || txt.trim().isEmpty) return;
    _pushUndo();
    setState(() {
      _annotations.add(
        PageAnnotation(
          id: _uuid.v4(),
          kind: AnnotationKind.text,
          colorValue: _activeColor.toARGB32(),
          points: [at],
          text: txt.trim(),
        ),
      );
    });
  }

  Future<void> _addSignatureAnnotation() async {
    final sig = await Navigator.push<SignatureModel>(
      context,
      MaterialPageRoute(builder: (_) => const SignaturePadScreen(pickMode: true)),
    );
    if (sig == null || !mounted) return;
    _pushUndo();
    setState(() {
      _annotations.add(
        PageAnnotation(
          id: _uuid.v4(),
          kind: AnnotationKind.signature,
          colorValue: Colors.black.toARGB32(),
          points: const [CornerPoint(0.56, 0.78)],
          signaturePath: sig.imagePath,
          width: 0.34,
          height: 0.14,
        ),
      );
    });
  }

  Future<void> _rotate90() async {
    setState(() => _saving = true);
    try {
      final updated = await context.read<AppStateProvider>().reprocessPage(
            page: _page,
            rotationDegrees: (_page.rotationDegrees + 90) % 360,
          );
      if (mounted) {
        setState(() {
          _page = updated;
          _imgSize = Size(updated.width.toDouble(), updated.height.toDouble());
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _resizeDialog() async {
    final choice = await showModalBottomSheet<int>(
      context: context,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: const Text('Resize Page Resolution', style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text('Current: ${_imgSizeLabel()}'),
            ),
            const Divider(),
            for (final entry in const [
              ('Compact (1024 px max)', 1024),
              ('Balanced (1600 px max)', 1600),
              ('High (2200 px max)', 2200),
              ('Original (3200 px max)', 3200),
            ])
              ListTile(
                leading: const Icon(Icons.photo_size_select_large_rounded),
                title: Text(entry.$1),
                onTap: () => Navigator.pop(context, entry.$2),
              ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    setState(() => _saving = true);
    try {
      final updated = await context.read<AppStateProvider>().reprocessPage(
            page: _page,
            maxDimension: choice,
          );
      if (mounted) {
        setState(() {
          _page = updated;
          _imgSize = Size(updated.width.toDouble(), updated.height.toDouble());
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _imgSizeLabel() => '${_imgSize.width.round()} × ${_imgSize.height.round()} px';

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await context.read<AppStateProvider>().updatePageAnnotations(_page, _annotations);
      if (!mounted) return;
      Navigator.pop(context, true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Rect _fittedRect(Size box) {
    final ia = _imgSize.width / math.max(1.0, _imgSize.height);
    final ba = box.width / math.max(1.0, box.height);
    double w, h;
    if (ia > ba) {
      w = box.width;
      h = w / ia;
    } else {
      h = box.height;
      w = h * ia;
    }
    return Rect.fromLTWH((box.width - w) / 2, (box.height - h) / 2, w, h);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Stack(
      children: [
        Scaffold(
          appBar: AppBar(
            title: const Text('Edit Page'),
            actions: [
              IconButton(
                tooltip: 'Undo',
                icon: const Icon(Icons.undo_rounded),
                onPressed: _undoStack.isEmpty ? null : _undo,
              ),
              IconButton(
                tooltip: 'Redo',
                icon: const Icon(Icons.redo_rounded),
                onPressed: _redoStack.isEmpty ? null : _redo,
              ),
              FilledButton(
                onPressed: _save,
                child: const Text('Save'),
              ),
              const SizedBox(width: 8),
            ],
          ),
          body: Column(
            children: [
              // Quick transform row (Crop, Enhance, Rotate, Resize)
              Container(
                height: 48,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                color: isDark ? AppColors.darkSurface : AppColors.lightSurfaceVariant,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    TextButton.icon(
                      onPressed: () async {
                        final res = await Navigator.push<DocumentPageModel>(
                          context,
                          MaterialPageRoute(builder: (_) => CropAdjustScreen(page: _page)),
                        );
                        if (res != null && mounted) {
                          setState(() {
                            _page = res;
                            _imgSize = Size(res.width.toDouble(), res.height.toDouble());
                          });
                        }
                      },
                      icon: const Icon(Icons.crop_rounded, size: 18),
                      label: const Text('Crop'),
                    ),
                    TextButton.icon(
                      onPressed: () async {
                        final res = await Navigator.push<DocumentPageModel>(
                          context,
                          MaterialPageRoute(builder: (_) => EnhanceScreen(page: _page)),
                        );
                        if (res != null && mounted) {
                          setState(() => _page = res);
                        }
                      },
                      icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
                      label: const Text('Enhance'),
                    ),
                    TextButton.icon(
                      onPressed: _rotate90,
                      icon: const Icon(Icons.rotate_right_rounded, size: 18),
                      label: const Text('Rotate'),
                    ),
                    TextButton.icon(
                      onPressed: _resizeDialog,
                      icon: const Icon(Icons.aspect_ratio_rounded, size: 18),
                      label: const Text('Resize'),
                    ),
                  ],
                ),
              ),

              // Interactive canvas
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final box = Size(constraints.maxWidth, constraints.maxHeight);
                      final rect = _fittedRect(box);
                      CornerPoint toNorm(Offset local) => CornerPoint(
                            ((local.dx - rect.left) / rect.width).clamp(0.0, 1.0),
                            ((local.dy - rect.top) / rect.height).clamp(0.0, 1.0),
                          );

                      return GestureDetector(
                        onTapUp: (d) {
                          if (_tool == _EditorTool.text) {
                            _addTextAnnotation(toNorm(d.localPosition));
                          }
                        },
                        onPanStart: (d) {
                          final norm = toNorm(d.localPosition);
                          if (_tool == _EditorTool.draw || _tool == _EditorTool.highlight) {
                            _pushUndo();
                            _activeStroke = [norm];
                            setState(() {
                              _annotations.add(
                                PageAnnotation(
                                  id: _uuid.v4(),
                                  kind: _tool == _EditorTool.highlight
                                      ? AnnotationKind.highlight
                                      : AnnotationKind.draw,
                                  colorValue: (_tool == _EditorTool.highlight
                                          ? const Color(0xFFFACC15)
                                          : _activeColor)
                                      .toARGB32(),
                                  opacity: _tool == _EditorTool.highlight ? 0.38 : 1.0,
                                  strokeWidth: _tool == _EditorTool.highlight ? 0.025 : 0.008,
                                  points: _activeStroke,
                                ),
                              );
                            });
                          } else if (_tool == _EditorTool.redact) {
                            setState(() {
                              _redactStart = d.localPosition;
                              _redactCurr = d.localPosition;
                            });
                          }
                        },
                        onPanUpdate: (d) {
                          final norm = toNorm(d.localPosition);
                          if (_tool == _EditorTool.draw || _tool == _EditorTool.highlight) {
                            setState(() => _activeStroke.add(norm));
                          } else if (_tool == _EditorTool.redact) {
                            setState(() => _redactCurr = d.localPosition);
                          }
                        },
                        onPanEnd: (_) {
                          if (_tool == _EditorTool.redact &&
                              _redactStart != null &&
                              _redactCurr != null) {
                            final p1 = toNorm(_redactStart!);
                            final p2 = toNorm(_redactCurr!);
                            final w = (p2.x - p1.x).abs();
                            final h = (p2.y - p1.y).abs();
                            if (w > 0.02 && h > 0.015) {
                              _pushUndo();
                              _annotations.add(
                                PageAnnotation(
                                  id: _uuid.v4(),
                                  kind: AnnotationKind.redact,
                                  colorValue: Colors.black.toARGB32(),
                                  points: [
                                    CornerPoint(math.min(p1.x, p2.x), math.min(p1.y, p2.y))
                                  ],
                                  width: w,
                                  height: h,
                                ),
                              );
                            }
                            setState(() {
                              _redactStart = null;
                              _redactCurr = null;
                            });
                          }
                          _activeStroke = [];
                        },
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Positioned.fromRect(
                              rect: rect,
                              child: Container(
                                decoration: BoxDecoration(
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(alpha: 0.16),
                                      blurRadius: 12,
                                    ),
                                  ],
                                ),
                                child: Image.file(
                                  File(_page.processedPath),
                                  fit: BoxFit.fill,
                                ),
                              ),
                            ),
                            // Render signature images
                            ..._annotations
                                .where((a) =>
                                    a.kind == AnnotationKind.signature &&
                                    a.signaturePath != null &&
                                    a.points.isNotEmpty)
                                .map((a) {
                              final p = a.points.first;
                              return Positioned(
                                left: rect.left + p.x * rect.width,
                                top: rect.top + p.y * rect.height,
                                width: a.width * rect.width,
                                height: a.height * rect.height,
                                child: Image.file(
                                  File(a.signaturePath!),
                                  fit: BoxFit.contain,
                                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                                ),
                              );
                            }),
                            IgnorePointer(
                              child: CustomPaint(
                                painter: _AnnotationPainter(
                                  rect: rect,
                                  annotations: _annotations,
                                  redactStart: _redactStart,
                                  redactCurr: _redactCurr,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),

              // Color picker + annotation tools bar
              Container(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
                decoration: BoxDecoration(
                  color: isDark ? AppColors.darkSurface : AppColors.white,
                  border: Border(
                    top: BorderSide(
                      color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
                    ),
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        for (final c in const [
                          Color(0xFF2563EB),
                          Color(0xFFEF4444),
                          Color(0xFF0F172A),
                          Color(0xFF22C55E),
                          Color(0xFFFACC15),
                        ])
                          GestureDetector(
                            onTap: () => setState(() => _activeColor = c),
                            child: Container(
                              margin: const EdgeInsets.symmetric(horizontal: 6),
                              width: 24,
                              height: 24,
                              decoration: BoxDecoration(
                                color: c,
                                shape: BoxShape.circle,
                                border: _activeColor == c
                                    ? Border.all(color: AppColors.primary, width: 2.5)
                                    : Border.all(color: Colors.grey.shade400),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _toolBtn(Icons.highlight_rounded, 'Highlight', _EditorTool.highlight),
                        _toolBtn(Icons.draw_rounded, 'Draw', _EditorTool.draw),
                        _toolBtn(Icons.text_fields_rounded, 'Text', _EditorTool.text),
                        InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: _addSignatureAnnotation,
                          child: const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.history_edu_rounded, size: 22),
                                SizedBox(height: 3),
                                Text('Sign', style: TextStyle(fontSize: 11)),
                              ],
                            ),
                          ),
                        ),
                        _toolBtn(Icons.visibility_off_rounded, 'Redact', _EditorTool.redact),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        LoadingOverlay(visible: _saving, message: 'Applying changes…'),
      ],
    );
  }

  Widget _toolBtn(IconData icon, String label, _EditorTool tool) {
    final active = _tool == tool;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => setState(() => _tool = tool),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: active ? AppColors.primary.withValues(alpha: 0.14) : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 22, color: active ? AppColors.primary : null),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                color: active ? AppColors.primary : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AnnotationPainter extends CustomPainter {
  _AnnotationPainter({
    required this.rect,
    required this.annotations,
    this.redactStart,
    this.redactCurr,
  });

  final Rect rect;
  final List<PageAnnotation> annotations;
  final Offset? redactStart;
  final Offset? redactCurr;

  @override
  void paint(Canvas canvas, Size size) {
    final minDim = math.min(rect.width, rect.height);
    for (final a in annotations) {
      final color = Color(a.colorValue).withValues(alpha: a.opacity);
      switch (a.kind) {
        case AnnotationKind.draw:
        case AnnotationKind.highlight:
          if (a.points.length < 2) continue;
          final path = Path()
            ..moveTo(
              rect.left + a.points.first.x * rect.width,
              rect.top + a.points.first.y * rect.height,
            );
          for (var i = 1; i < a.points.length; i++) {
            path.lineTo(
              rect.left + a.points[i].x * rect.width,
              rect.top + a.points[i].y * rect.height,
            );
          }
          canvas.drawPath(
            path,
            Paint()
              ..color = color
              ..strokeWidth = a.strokeWidth * minDim
              ..strokeCap = StrokeCap.round
              ..strokeJoin = StrokeJoin.round
              ..style = PaintingStyle.stroke,
          );
        case AnnotationKind.redact:
          if (a.points.isEmpty) continue;
          final p = a.points.first;
          canvas.drawRect(
            Rect.fromLTWH(
              rect.left + p.x * rect.width,
              rect.top + p.y * rect.height,
              a.width * rect.width,
              a.height * rect.height,
            ),
            Paint()..color = Colors.black,
          );
        case AnnotationKind.text:
          if (a.points.isEmpty || a.text == null) continue;
          final p = a.points.first;
          final tp = TextPainter(
            text: TextSpan(
              text: a.text!,
              style: TextStyle(
                color: Color(a.colorValue),
                fontSize: a.fontSize * minDim,
                fontWeight: FontWeight.w600,
              ),
            ),
            textDirection: TextDirection.ltr,
          )..layout(maxWidth: rect.width * 0.8);
          tp.paint(
            canvas,
            Offset(
              rect.left + p.x * rect.width,
              rect.top + p.y * rect.height,
            ),
          );
        case AnnotationKind.signature:
          break;
      }
    }

    if (redactStart != null && redactCurr != null) {
      canvas.drawRect(
        Rect.fromPoints(redactStart!, redactCurr!),
        Paint()..color = Colors.black.withValues(alpha: 0.72),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _AnnotationPainter old) => true;
}
