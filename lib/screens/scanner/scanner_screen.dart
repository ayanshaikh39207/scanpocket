import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';
import '../../core/constants/app_constants.dart';
import '../../core/theme/app_colors.dart';
import '../../models/scan_models.dart';
import '../../providers/app_state_provider.dart';
import '../../services/image_processing_service.dart';
import '../../widgets/loading_overlay.dart';
import '../editor/document_detail_screen.dart';

class ScannerScreen extends StatefulWidget {
  const ScannerScreen({
    super.key,
    this.targetDocumentId,
    this.singleCaptureMode = false,
    this.captureLabel,
  });

  /// When set, newly scanned pages are appended directly to this document.
  final String? targetDocumentId;

  /// When true, pops with the captured image path immediately (e.g. ID Card mode).
  final bool singleCaptureMode;
  final String? captureLabel;

  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen> with WidgetsBindingObserver {
  CameraController? _controller;
  List<CameraDescription> _cameras = const [];
  final ImagePicker _picker = ImagePicker();
  final String _draftId = const Uuid().v4();

  bool _initializing = true;
  bool _permissionDenied = false;
  bool _permanentlyDenied = false;
  String? _cameraError;

  FlashMode _flashMode = FlashMode.off;
  double _minZoom = 1.0;
  double _maxZoom = 4.0;
  double _currentZoom = 1.0;
  bool _showGrid = true;
  bool _autoCapture = false;
  bool _capturing = false;
  bool _saving = false;
  String _statusMessage = 'Align document within frame';
  bool _isBlurry = false;
  int _stableFrames = 0;

  bool _analyzingFrame = false;
  DateTime _lastAnalysisAt = DateTime.fromMillisecondsSinceEpoch(0);
  Uint8List? _prevLuma;
  List<CornerPoint>? _liveCorners;

  final List<String> _capturedPaths = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final settings = context.read<AppStateProvider>().settings;
    _showGrid = settings.showGridOverlay;
    _autoCapture = widget.singleCaptureMode ? false : settings.autoCaptureEnabled;
    _initCamera();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopStreamSafely();
    _controller?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      _stopStreamSafely();
      ctrl.dispose();
      _controller = null;
    } else if (state == AppLifecycleState.resumed) {
      _initCamera();
    }
  }

  Future<void> _initCamera() async {
    setState(() {
      _initializing = true;
      _cameraError = null;
      _permissionDenied = false;
    });

    final state = context.read<AppStateProvider>();
    final perm = await state.permissions.requestCamera();
    if (!mounted) return;
    if (!perm.granted) {
      setState(() {
        _initializing = false;
        _permissionDenied = true;
        _permanentlyDenied = perm.permanentlyDenied;
        _cameraError = perm.message;
      });
      return;
    }

    try {
      _cameras = await availableCameras();
      if (_cameras.isEmpty) {
        setState(() {
          _initializing = false;
          _cameraError = 'No camera hardware detected. Import images from Gallery instead.';
        });
        return;
      }

      final backCam = _cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => _cameras.first,
      );

      final ctrl = CameraController(
        backCam,
        ResolutionPreset.high,
        enableAudio: false,
        imageFormatGroup: Platform.isAndroid
            ? ImageFormatGroup.yuv420
            : ImageFormatGroup.bgra8888,
      );
      _controller = ctrl;
      await ctrl.initialize();
      await ctrl.setFlashMode(_flashMode);

      _minZoom = await ctrl.getMinZoomLevel();
      _maxZoom = math.min(6.0, await ctrl.getMaxZoomLevel());
      _currentZoom = _minZoom;

      if (!mounted) return;
      setState(() => _initializing = false);

      if (_autoCapture) {
        _startFrameStream();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _initializing = false;
        _cameraError = 'Could not start camera: $e';
      });
    }
  }

  void _startFrameStream() {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized || ctrl.value.isStreamingImages) {
      return;
    }
    try {
      ctrl.startImageStream(_onCameraFrame);
    } catch (_) {}
  }

  Future<void> _stopStreamSafely() async {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    if (ctrl.value.isStreamingImages) {
      try {
        await ctrl.stopImageStream();
      } catch (_) {}
    }
  }

  /// Lightweight frame sampler computing stability MAD and sharpness directly
  /// on the Y luminance plane (Android YUV420) for real auto-capture gating.
  void _onCameraFrame(CameraImage frame) {
    if (_analyzingFrame || _capturing || !_autoCapture) return;
    final now = DateTime.now();
    if (now.difference(_lastAnalysisAt).inMilliseconds < 420) return;
    _lastAnalysisAt = now;
    _analyzingFrame = true;

    try {
      final plane = frame.planes.first;
      final bytes = plane.bytes;
      final w = frame.width;
      final h = frame.height;
      final rowStride = plane.bytesPerRow;

      // Downsample luminance plane to 64x48 grid for ultra-fast budget-phone analysis.
      const gw = 64;
      const gh = 48;
      final luma = Uint8List(gw * gh);
      double lapSum = 0;
      double lapSumSq = 0;
      var n = 0;

      for (var y = 0; y < gh; y++) {
        final sy = (y * h ~/ gh).clamp(0, h - 1);
        for (var x = 0; x < gw; x++) {
          final sx = (x * w ~/ gw).clamp(0, w - 1);
          final idx = sy * rowStride + sx;
          luma[y * gw + x] = idx < bytes.length ? bytes[idx] : 128;
        }
      }

      for (var y = 1; y < gh - 1; y++) {
        for (var x = 1; x < gw - 1; x++) {
          final lap = luma[(y - 1) * gw + x] +
              luma[(y + 1) * gw + x] +
              luma[y * gw + (x - 1)] +
              luma[y * gw + (x + 1)] -
              4 * luma[y * gw + x];
          lapSum += lap;
          lapSumSq += lap * lap;
          n++;
        }
      }

      final mean = n > 0 ? lapSum / n : 0.0;
      final variance = n > 0 ? (lapSumSq / n) - mean * mean : 0.0;
      final blurry = variance < 75.0;

      double mad = 999.0;
      if (_prevLuma != null) {
        mad = ImageProcessingService.computeFrameStabilityMad(_prevLuma!, luma);
      }
      _prevLuma = luma;

      final isStable = mad < AppConstants.stabilityMadThreshold;
      if (isStable && !blurry) {
        _stableFrames++;
      } else {
        _stableFrames = 0;
      }

      if (mounted) {
        setState(() {
          _isBlurry = blurry;
          if (blurry) {
            _statusMessage = 'Blurry — hold steady & focus';
          } else if (_stableFrames >= AppConstants.stableFramesRequired) {
            _statusMessage = 'Steady! Capturing…';
          } else if (isStable) {
            _statusMessage = 'Hold steady ($_stableFrames/${AppConstants.stableFramesRequired})';
          } else {
            _statusMessage = 'Align document within frame';
          }
        });
      }

      if (_stableFrames >= AppConstants.stableFramesRequired && !blurry) {
        _stableFrames = 0;
        _capturePhoto();
      }
    } catch (_) {
      // Never crash stream on unusual OEM camera strides.
    } finally {
      _analyzingFrame = false;
    }
  }

  Future<void> _capturePhoto() async {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized || _capturing) return;

    final state = context.read<AppStateProvider>();
    setState(() => _capturing = true);
    try {
      await _stopStreamSafely();
      final xFile = await ctrl.takePicture();
      state.hapticMedium();

      // Quick blur check on captured file.
      final blur = await state.imageProcessor.analyzeBlurFromFile(xFile.path);
      if (mounted && blur.isBlurry) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            duration: Duration(seconds: 2),
            content: Text('Image looks slightly soft — you can retake or enhance sharpness.'),
          ),
        );
      }

      if (widget.singleCaptureMode) {
        if (!mounted) return;
        Navigator.pop(context, xFile.path);
        return;
      }

      // Persist draft immediately so an unexpected interruption never loses pages.
      _capturedPaths.add(xFile.path);
      await state.saveScanDraft(
        _draftId,
        List<String>.from(_capturedPaths),
      );

      if (mounted) {
        setState(() {
          _statusMessage = 'Captured page ${_capturedPaths.length}';
          _liveCorners = null;
        });
      }

      if (_autoCapture && mounted) {
        _startFrameStream();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Capture failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _capturing = false);
    }
  }

  Future<void> _importFromGallery() async {
    final state = context.read<AppStateProvider>();
    if (widget.singleCaptureMode) {
      final file = await _picker.pickImage(source: ImageSource.gallery, imageQuality: 92);
      if (file != null && mounted) {
        Navigator.pop(context, file.path);
      }
      return;
    }

    final files = await _picker.pickMultiImage(imageQuality: 92);
    if (files.isEmpty || !mounted) return;
    _capturedPaths.addAll(files.map((f) => f.path));
    await state.saveScanDraft(_draftId, List<String>.from(_capturedPaths));
    setState(() {
      _statusMessage = 'Added ${files.length} image(s) from gallery';
    });
  }

  Future<void> _cycleFlash() async {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    final next = switch (_flashMode) {
      FlashMode.off => FlashMode.torch,
      FlashMode.torch => FlashMode.auto,
      _ => FlashMode.off,
    };
    try {
      await ctrl.setFlashMode(next);
      setState(() => _flashMode = next);
    } catch (_) {}
  }

  Future<void> _toggleAutoCapture() async {
    final next = !_autoCapture;
    setState(() {
      _autoCapture = next;
      _stableFrames = 0;
      _prevLuma = null;
      _statusMessage = next ? 'Auto-capture active — hold steady' : 'Manual capture mode';
    });
    if (next) {
      _startFrameStream();
    } else {
      await _stopStreamSafely();
    }
  }

  Future<void> _finishAndSave() async {
    if (_capturedPaths.isEmpty) return;
    final state = context.read<AppStateProvider>();
    setState(() => _saving = true);
    try {
      await _stopStreamSafely();
      if (widget.targetDocumentId != null) {
        for (final path in _capturedPaths) {
          await state.addPageToDocument(
            documentId: widget.targetDocumentId!,
            sourcePath: path,
          );
        }
        await state.discardScanDraft(_draftId);
        if (!mounted) return;
        Navigator.pop(context, true);
      } else {
        final doc = await state.createDocumentFromImages(
          sourcePaths: List<String>.from(_capturedPaths),
          autoDetectAndCrop: state.settings.autoCropEnabled,
        );
        await state.discardScanDraft(_draftId);
        if (!mounted) return;
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => DocumentDetailScreen(documentId: doc.id)),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save scans: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = _controller;
    final ready = ctrl != null && ctrl.value.isInitialized;

    return Stack(
      children: [
        Scaffold(
          backgroundColor: Colors.black,
          body: SafeArea(
            child: Column(
              children: [
                // Top camera bar
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.close_rounded, color: Colors.white),
                        onPressed: () async {
                          if (_capturedPaths.isNotEmpty) {
                            final leave = await showDialog<bool>(
                              context: context,
                              builder: (_) => AlertDialog(
                                title: const Text('Save draft or discard?'),
                                content: Text(
                                  'You have ${_capturedPaths.length} scanned page(s). '
                                  'Leaving keeps them saved as a recoverable draft on Home.',
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.pop(context, false),
                                    child: const Text('Stay'),
                                  ),
                                  FilledButton(
                                    onPressed: () => Navigator.pop(context, true),
                                    child: const Text('Keep Draft'),
                                  ),
                                ],
                              ),
                            );
                            if (leave != true) return;
                          }
                          if (context.mounted) Navigator.pop(context);
                        },
                      ),
                      Expanded(
                        child: Text(
                          widget.captureLabel ??
                              (_capturedPaths.isEmpty
                                  ? 'Scan Document'
                                  : '${_capturedPaths.length} Page(s) Scanned'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                            fontSize: 16,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Flash',
                        icon: Icon(
                          switch (_flashMode) {
                            FlashMode.torch => Icons.flash_on_rounded,
                            FlashMode.auto => Icons.flash_auto_rounded,
                            _ => Icons.flash_off_rounded,
                          },
                          color: _flashMode == FlashMode.off ? Colors.white : const Color(0xFFFACC15),
                        ),
                        onPressed: ready ? _cycleFlash : null,
                      ),
                      IconButton(
                        tooltip: 'Alignment grid',
                        icon: Icon(
                          Icons.grid_on_rounded,
                          color: _showGrid ? AppColors.primary : Colors.white54,
                        ),
                        onPressed: () => setState(() => _showGrid = !_showGrid),
                      ),
                    ],
                  ),
                ),

                // Camera preview area
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (_initializing)
                        const Center(child: CircularProgressIndicator(color: Colors.white))
                      else if (_cameraError != null)
                        _buildFallbackView()
                      else if (ready)
                        ClipRRect(
                          borderRadius: BorderRadius.circular(18),
                          child: CameraPreview(ctrl),
                        ),

                      if (ready && _showGrid)
                        CustomPaint(
                          painter: _ScannerGuidePainter(corners: _liveCorners),
                        ),

                      // Status badge
                      if (ready)
                        Positioned(
                          top: 14,
                          left: 24,
                          right: 24,
                          child: Center(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                              decoration: BoxDecoration(
                                color: (_isBlurry ? AppColors.warning : Colors.black)
                                    .withValues(alpha: 0.65),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Text(
                                _statusMessage,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ),

                      // Zoom slider
                      if (ready && _maxZoom > _minZoom)
                        Positioned(
                          bottom: 12,
                          left: 36,
                          right: 36,
                          child: Row(
                            children: [
                              Text(
                                '${_currentZoom.toStringAsFixed(1)}×',
                                style: const TextStyle(color: Colors.white, fontSize: 12),
                              ),
                              Expanded(
                                child: Slider(
                                  value: _currentZoom,
                                  min: _minZoom,
                                  max: _maxZoom,
                                  activeColor: AppColors.primary,
                                  inactiveColor: Colors.white30,
                                  onChanged: (v) async {
                                    setState(() => _currentZoom = v);
                                    await ctrl.setZoomLevel(v);
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),

                // Bottom controls
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!widget.singleCaptureMode)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              FilterChip(
                                selected: !_autoCapture,
                                label: const Text('Manual'),
                                onSelected: (_) {
                                  if (_autoCapture) _toggleAutoCapture();
                                },
                              ),
                              const SizedBox(width: 10),
                              FilterChip(
                                selected: _autoCapture,
                                label: const Text('Auto-Capture'),
                                onSelected: (_) {
                                  if (!_autoCapture) _toggleAutoCapture();
                                },
                              ),
                            ],
                          ),
                        ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          // Gallery import button
                          IconButton(
                            onPressed: _importFromGallery,
                            icon: const Icon(Icons.photo_library_rounded,
                                color: Colors.white, size: 28),
                            tooltip: 'Import from Gallery',
                          ),

                          // Shutter button
                          GestureDetector(
                            onTap: (ready && !_capturing) ? _capturePhoto : null,
                            child: Container(
                              width: 74,
                              height: 74,
                              padding: const EdgeInsets.all(4),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(color: Colors.white, width: 4),
                              ),
                              child: Container(
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: _capturing ? AppColors.secondary : AppColors.primary,
                                ),
                                child: _capturing
                                    ? const Center(
                                        child: SizedBox(
                                          width: 24,
                                          height: 24,
                                          child: CircularProgressIndicator(
                                            color: Colors.white,
                                            strokeWidth: 2.5,
                                          ),
                                        ),
                                      )
                                    : const Icon(Icons.camera_alt_rounded,
                                        color: Colors.white, size: 30),
                              ),
                            ),
                          ),

                          // Done / multi-page tray button
                          if (widget.singleCaptureMode)
                            const SizedBox(width: 48)
                          else
                            InkWell(
                              borderRadius: BorderRadius.circular(14),
                              onTap: _capturedPaths.isNotEmpty ? _finishAndSave : null,
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                decoration: BoxDecoration(
                                  color: _capturedPaths.isNotEmpty
                                      ? AppColors.success
                                      : Colors.white24,
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      '${_capturedPaths.length}',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    const Icon(Icons.check_rounded,
                                        color: Colors.white, size: 19),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        LoadingOverlay(
          visible: _saving,
          message: 'Detecting edges & enhancing ${_capturedPaths.length} page(s)…',
        ),
      ],
    );
  }

  Widget _buildFallbackView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.no_photography_outlined, color: Colors.white70, size: 54),
            const SizedBox(height: 16),
            Text(
              _cameraError ?? 'Camera unavailable',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 15),
            ),
            const SizedBox(height: 20),
            Wrap(
              spacing: 12,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: [
                if (_permissionDenied && _permanentlyDenied)
                  FilledButton.icon(
                    onPressed: () =>
                        context.read<AppStateProvider>().permissions.openSettings(),
                    icon: const Icon(Icons.settings_rounded),
                    label: const Text('Open Settings'),
                  )
                else
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(foregroundColor: Colors.white),
                    onPressed: _initCamera,
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('Retry Camera'),
                  ),
                FilledButton.icon(
                  onPressed: _importFromGallery,
                  icon: const Icon(Icons.photo_library_rounded),
                  label: const Text('Import from Gallery'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ScannerGuidePainter extends CustomPainter {
  _ScannerGuidePainter({this.corners});
  final List<CornerPoint>? corners;

  @override
  void paint(Canvas canvas, Size size) {
    // Subtle rule-of-thirds alignment grid.
    final gridPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.22)
      ..strokeWidth = 1;
    canvas.drawLine(Offset(size.width / 3, 0), Offset(size.width / 3, size.height), gridPaint);
    canvas.drawLine(
        Offset(size.width * 2 / 3, 0), Offset(size.width * 2 / 3, size.height), gridPaint);
    canvas.drawLine(Offset(0, size.height / 3), Offset(size.width, size.height / 3), gridPaint);
    canvas.drawLine(
        Offset(0, size.height * 2 / 3), Offset(size.width, size.height * 2 / 3), gridPaint);

    // Corner brackets representing ideal document placement.
    final bracketPaint = Paint()
      ..color = AppColors.primary
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    const padX = 28.0;
    const padY = 48.0;
    const len = 30.0;
    final rect = Rect.fromLTRB(padX, padY, size.width - padX, size.height - padY);

    // TL
    canvas.drawLine(rect.topLeft, rect.topLeft + const Offset(len, 0), bracketPaint);
    canvas.drawLine(rect.topLeft, rect.topLeft + const Offset(0, len), bracketPaint);
    // TR
    canvas.drawLine(rect.topRight, rect.topRight + const Offset(-len, 0), bracketPaint);
    canvas.drawLine(rect.topRight, rect.topRight + const Offset(0, len), bracketPaint);
    // BR
    canvas.drawLine(rect.bottomRight, rect.bottomRight + const Offset(-len, 0), bracketPaint);
    canvas.drawLine(rect.bottomRight, rect.bottomRight + const Offset(0, -len), bracketPaint);
    // BL
    canvas.drawLine(rect.bottomLeft, rect.bottomLeft + const Offset(len, 0), bracketPaint);
    canvas.drawLine(rect.bottomLeft, rect.bottomLeft + const Offset(0, -len), bracketPaint);

    if (corners != null && corners!.length == 4) {
      final path = Path()
        ..moveTo(corners![0].x * size.width, corners![0].y * size.height)
        ..lineTo(corners![1].x * size.width, corners![1].y * size.height)
        ..lineTo(corners![2].x * size.width, corners![2].y * size.height)
        ..lineTo(corners![3].x * size.width, corners![3].y * size.height)
        ..close();
      canvas.drawPath(
        path,
        Paint()
          ..color = AppColors.success.withValues(alpha: 0.16)
          ..style = PaintingStyle.fill,
      );
      canvas.drawPath(
        path,
        Paint()
          ..color = AppColors.success
          ..strokeWidth = 2.5
          ..style = PaintingStyle.stroke,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ScannerGuidePainter oldDelegate) =>
      oldDelegate.corners != corners;
}
