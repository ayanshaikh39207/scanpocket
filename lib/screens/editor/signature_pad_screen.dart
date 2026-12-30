import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_colors.dart';
import '../../providers/app_state_provider.dart';

/// Smooth handwritten signature drawing pad & saved signature library.
class SignaturePadScreen extends StatefulWidget {
  const SignaturePadScreen({super.key, this.pickMode = true});

  final bool pickMode;

  @override
  State<SignaturePadScreen> createState() => _SignaturePadScreenState();
}

class _SignaturePadScreenState extends State<SignaturePadScreen> {
  final List<List<Offset>> _strokes = [];
  List<Offset> _currentStroke = [];
  Color _strokeColor = const Color(0xFF0F172A);
  final double _strokeWidth = 3.5;
  final TextEditingController _nameCtrl = TextEditingController(text: 'My Signature');

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<Uint8List?> _renderPng(Size size) async {
    if (_strokes.isEmpty) return null;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final paint = Paint()
      ..color = _strokeColor
      ..strokeWidth = _strokeWidth * 1.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    for (final stroke in _strokes) {
      if (stroke.length < 2) continue;
      final path = Path()..moveTo(stroke.first.dx, stroke.first.dy);
      for (var i = 1; i < stroke.length; i++) {
        path.lineTo(stroke[i].dx, stroke[i].dy);
      }
      canvas.drawPath(path, paint);
    }

    final picture = recorder.endRecording();
    final image = await picture.toImage(size.width.round(), size.height.round());
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    return byteData?.buffer.asUint8List();
  }

  Future<void> _saveAndReturn(Size canvasSize) async {
    final bytes = await _renderPng(canvasSize);
    if (bytes == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Draw your signature first.')),
        );
      }
      return;
    }
    if (!mounted) return;
    final sig = await context.read<AppStateProvider>().saveSignature(_nameCtrl.text, bytes);
    if (!mounted) return;
    Navigator.pop(context, sig);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppStateProvider>();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    Size latestSize = const Size(600, 260);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Signatures'),
        actions: [
          IconButton(
            tooltip: 'Undo stroke',
            icon: const Icon(Icons.undo_rounded),
            onPressed: _strokes.isEmpty
                ? null
                : () => setState(() => _strokes.removeLast()),
          ),
          IconButton(
            tooltip: 'Clear pad',
            icon: const Icon(Icons.delete_sweep_outlined),
            onPressed: _strokes.isEmpty
                ? null
                : () => setState(() => _strokes.clear()),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _nameCtrl,
            decoration: const InputDecoration(
              labelText: 'Signature name',
              prefixIcon: Icon(Icons.draw_rounded),
            ),
          ),
          const SizedBox(height: 12),
          // Drawing pad
          Container(
            height: 220,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
                width: 1.5,
              ),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                latestSize = Size(constraints.maxWidth, constraints.maxHeight);
                return GestureDetector(
                  onPanStart: (d) {
                    setState(() {
                      _currentStroke = [d.localPosition];
                      _strokes.add(_currentStroke);
                    });
                  },
                  onPanUpdate: (d) {
                    final clamped = Offset(
                      d.localPosition.dx.clamp(0, constraints.maxWidth),
                      d.localPosition.dy.clamp(0, constraints.maxHeight),
                    );
                    setState(() => _currentStroke.add(clamped));
                  },
                  onPanEnd: (_) => _currentStroke = [],
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(17),
                    child: CustomPaint(
                      size: Size.infinite,
                      painter: _SigPainter(
                        strokes: _strokes,
                        color: _strokeColor,
                        strokeWidth: _strokeWidth,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Text('Ink:', style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(width: 8),
              for (final c in const [
                Color(0xFF0F172A),
                Color(0xFF1D4ED8),
                Color(0xFFDC2626),
              ])
                GestureDetector(
                  onTap: () => setState(() => _strokeColor = c),
                  child: Container(
                    margin: const EdgeInsets.only(right: 10),
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: c,
                      shape: BoxShape.circle,
                      border: _strokeColor == c
                          ? Border.all(color: AppColors.primary, width: 3)
                          : null,
                    ),
                  ),
                ),
              const Spacer(),
              FilledButton.icon(
                onPressed: () => _saveAndReturn(latestSize),
                icon: const Icon(Icons.check_rounded, size: 19),
                label: Text(widget.pickMode ? 'Save & Use' : 'Save'),
              ),
            ],
          ),
          const SizedBox(height: 24),
          if (state.signatures.isNotEmpty) ...[
            Text(
              'Saved Signatures',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: 10),
            ...state.signatures.map((sig) {
              return Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: ListTile(
                  leading: Container(
                    width: 80,
                    height: 44,
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Image.file(
                      File(sig.imagePath),
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => const Icon(Icons.draw_outlined),
                    ),
                  ),
                  title: Text(sig.name),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.pickMode)
                        TextButton(
                          onPressed: () => Navigator.pop(context, sig),
                          child: const Text('Use'),
                        ),
                      IconButton(
                        icon: const Icon(Icons.delete_outline_rounded, color: AppColors.error),
                        onPressed: () => state.deleteSignature(sig),
                      ),
                    ],
                  ),
                  onTap: widget.pickMode ? () => Navigator.pop(context, sig) : null,
                ),
              );
            }),
          ],
        ],
      ),
    );
  }
}

class _SigPainter extends CustomPainter {
  _SigPainter({
    required this.strokes,
    required this.color,
    required this.strokeWidth,
  });

  final List<List<Offset>> strokes;
  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    // Baseline guide
    canvas.drawLine(
      Offset(20, size.height * 0.78),
      Offset(size.width - 20, size.height * 0.78),
      Paint()
        ..color = Colors.grey.withValues(alpha: 0.35)
        ..strokeWidth = 1,
    );

    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    for (final stroke in strokes) {
      if (stroke.length < 2) continue;
      final path = Path()..moveTo(stroke.first.dx, stroke.first.dy);
      for (var i = 1; i < stroke.length; i++) {
        path.lineTo(stroke[i].dx, stroke[i].dy);
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _SigPainter old) => true;
}
