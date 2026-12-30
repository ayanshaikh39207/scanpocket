import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:provider/provider.dart';
import '../../core/theme/app_colors.dart';
import '../../models/scan_models.dart';
import '../../providers/app_state_provider.dart';
import '../../services/image_processing_service.dart';
import '../../widgets/loading_overlay.dart';

/// Image Enhancement screen with all 9 filters, live preview thumbnails,
/// manual Brightness/Contrast/Saturation/Sharpness sliders, and non-destructive
/// undo to original image.
class EnhanceScreen extends StatefulWidget {
  const EnhanceScreen({super.key, required this.page});
  final DocumentPageModel page;

  @override
  State<EnhanceScreen> createState() => _EnhanceScreenState();
}

class _EnhanceScreenState extends State<EnhanceScreen> {
  late FilterType _filter;
  late ImageAdjustments _adjustments;
  bool _compareOriginal = false;
  bool _saving = false;
  bool _renderingPreview = false;
  Uint8List? _previewBytes;
  Uint8List? _originalPreviewBytes;
  img.Image? _smallSource;

  @override
  void initState() {
    super.initState();
    _filter = widget.page.filterType;
    _adjustments = widget.page.adjustments;
    _preparePreviewSource();
  }

  Future<void> _preparePreviewSource() async {
    final file = File(widget.page.originalPath);
    if (!await file.exists()) return;
    final raw = await file.readAsBytes();
    final decoded = img.decodeImage(raw);
    if (decoded == null) return;
    var work = img.bakeOrientation(decoded);
    work = ImageProcessingService.warpPerspective(work, widget.page.cropCorners);
    final rot = ((widget.page.rotationDegrees % 360) + 360) % 360;
    if (rot != 0) work = img.copyRotate(work, angle: rot);
    if (work.width > 900 || work.height > 900) {
      work = work.width >= work.height
          ? img.copyResize(work, width: 900, interpolation: img.Interpolation.average)
          : img.copyResize(work, height: 900, interpolation: img.Interpolation.average);
    }
    _smallSource = work;
    _originalPreviewBytes = Uint8List.fromList(img.encodeJpg(work, quality: 78));
    await _updateLivePreview();
  }

  Future<void> _updateLivePreview() async {
    final src = _smallSource;
    if (src == null) return;
    setState(() => _renderingPreview = true);
    final filtered = ImageProcessingService.applyFilterAndAdjustments(
      src,
      _filter,
      _adjustments,
    );
    final bytes = Uint8List.fromList(img.encodeJpg(filtered, quality: 82));
    if (mounted) {
      setState(() {
        _previewBytes = bytes;
        _renderingPreview = false;
      });
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final updated = await context.read<AppStateProvider>().reprocessPage(
            page: widget.page,
            filter: _filter,
            adjustments: _adjustments,
          );
      if (!mounted) return;
      Navigator.pop(context, updated);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Enhancement failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _resetAll() {
    setState(() {
      _filter = FilterType.original;
      _adjustments = const ImageAdjustments();
    });
    _updateLivePreview();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final displayBytes = _compareOriginal ? _originalPreviewBytes : _previewBytes;

    return Stack(
      children: [
        Scaffold(
          appBar: AppBar(
            title: const Text('Enhance Document'),
            actions: [
              TextButton(
                onPressed: _resetAll,
                child: const Text('Original'),
              ),
              FilledButton(
                onPressed: _save,
                child: const Text('Apply'),
              ),
              const SizedBox(width: 10),
            ],
          ),
          body: Column(
            children: [
              // Main preview with hold-to-compare original
              Expanded(
                child: GestureDetector(
                  onLongPressStart: (_) => setState(() => _compareOriginal = true),
                  onLongPressEnd: (_) => setState(() => _compareOriginal = false),
                  child: Container(
                    width: double.infinity,
                    margin: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: isDark ? AppColors.darkSurface : const Color(0xFFE2E8F0),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        if (displayBytes != null)
                          ClipRRect(
                            borderRadius: BorderRadius.circular(16),
                            child: Image.memory(displayBytes, fit: BoxFit.contain),
                          )
                        else
                          const CircularProgressIndicator(),
                        if (_renderingPreview)
                          const Positioned(
                            top: 10,
                            right: 10,
                            child: SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          ),
                        Positioned(
                          bottom: 10,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.6),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              _compareOriginal
                                  ? 'Viewing Original'
                                  : '${_filter.label} • Hold to compare original',
                              style: const TextStyle(color: Colors.white, fontSize: 11.5),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // 9 filter chips carousel
              SizedBox(
                height: 66,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: FilterType.values.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, i) {
                    final f = FilterType.values[i];
                    final sel = f == _filter;
                    return InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () {
                        setState(() => _filter = f);
                        _updateLivePreview();
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 140),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        decoration: BoxDecoration(
                          color: sel
                              ? AppColors.primary
                              : (isDark ? AppColors.darkSurface : AppColors.white),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: sel
                                ? AppColors.primary
                                : (isDark ? AppColors.darkBorder : AppColors.lightBorder),
                          ),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              f.label,
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 12.5,
                                color: sel ? Colors.white : null,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              f == FilterType.original ? 'Undo' : 'Filter',
                              style: TextStyle(
                                fontSize: 10.5,
                                color: sel
                                    ? Colors.white70
                                    : (isDark
                                        ? AppColors.darkTextMuted
                                        : AppColors.lightTextMuted),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),

              // Manual adjustment sliders
              Container(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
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
                    _sliderRow(
                      label: 'Brightness',
                      value: _adjustments.brightness,
                      min: -0.6,
                      max: 0.6,
                      onChanged: (v) => setState(
                        () => _adjustments = _adjustments.copyWith(brightness: v),
                      ),
                    ),
                    _sliderRow(
                      label: 'Contrast',
                      value: _adjustments.contrast,
                      min: -0.6,
                      max: 0.8,
                      onChanged: (v) => setState(
                        () => _adjustments = _adjustments.copyWith(contrast: v),
                      ),
                    ),
                    _sliderRow(
                      label: 'Saturation',
                      value: _adjustments.saturation,
                      min: -1.0,
                      max: 1.0,
                      onChanged: (v) => setState(
                        () => _adjustments = _adjustments.copyWith(saturation: v),
                      ),
                    ),
                    _sliderRow(
                      label: 'Sharpness',
                      value: _adjustments.sharpness,
                      min: 0.0,
                      max: 1.0,
                      onChanged: (v) => setState(
                        () => _adjustments = _adjustments.copyWith(sharpness: v),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        LoadingOverlay(visible: _saving, message: 'Saving full-resolution enhancement…'),
      ],
    );
  }

  Widget _sliderRow({
    required String label,
    required double value,
    required double min,
    required double max,
    required ValueChanged<double> onChanged,
  }) {
    return SizedBox(
      height: 34,
      child: Row(
        children: [
          SizedBox(
            width: 78,
            child: Text(label, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500)),
          ),
          Expanded(
            child: Slider(
              value: value,
              min: min,
              max: max,
              onChanged: onChanged,
              onChangeEnd: (_) => _updateLivePreview(),
            ),
          ),
          SizedBox(
            width: 38,
            child: Text(
              '${(value * 100).round()}',
              textAlign: TextAlign.end,
              style: const TextStyle(fontSize: 11.5),
            ),
          ),
        ],
      ),
    );
  }
}
