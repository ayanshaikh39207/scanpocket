import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/page_sizes.dart';
import '../../models/scan_models.dart';
import '../../providers/app_state_provider.dart';
import '../../widgets/loading_overlay.dart';
import '../editor/document_detail_screen.dart';
import '../scanner/scanner_screen.dart';

/// Combines front and back sides of an ID card onto a single A4/Letter/A5 page
/// with standard ISO/IEC 7810 ID-1 proportions and subtle cut guides.
class IdCardScannerScreen extends StatefulWidget {
  const IdCardScannerScreen({super.key});

  @override
  State<IdCardScannerScreen> createState() => _IdCardScannerScreenState();
}

class _IdCardScannerScreenState extends State<IdCardScannerScreen> {
  final ImagePicker _picker = ImagePicker();
  String? _frontPath;
  String? _backPath;
  PdfPageSizePreset _pageSize = PdfPageSizePreset.a4;
  bool _busy = false;

  Future<void> _captureSide({required bool isFront}) async {
    final path = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => ScannerScreen(
          singleCaptureMode: true,
          captureLabel: isFront ? 'Scan ID Front Side' : 'Scan ID Back Side',
        ),
      ),
    );
    if (path != null && mounted) {
      setState(() {
        if (isFront) {
          _frontPath = path;
        } else {
          _backPath = path;
        }
      });
    }
  }

  Future<void> _pickSide({required bool isFront}) async {
    final file = await _picker.pickImage(source: ImageSource.gallery, imageQuality: 92);
    if (file != null && mounted) {
      setState(() {
        if (isFront) {
          _frontPath = file.path;
        } else {
          _backPath = file.path;
        }
      });
    }
  }

  Future<void> _generate() async {
    if (_frontPath == null || _backPath == null) return;
    final state = context.read<AppStateProvider>();
    setState(() => _busy = true);
    try {
      // Auto-enhance both sides cleanly before compositing onto one page.
      final composedBytes = await state.imageProcessor.composeIdCardPage(
        frontPath: _frontPath!,
        backPath: _backPath!,
      );
      final composedPath = await state.storage.saveTempBytes(
        composedBytes,
        'id_card_${Formatters.fileStamp()}.jpg',
      );
      final doc = await state.createDocumentFromImages(
        sourcePaths: [composedPath],
        title: 'ID Card ${Formatters.fileStamp()}',
        initialFilter: FilterType.original,
        autoDetectAndCrop: false,
      );
      final pdfBytes = await state.pdf.buildIdCardPdf(
        frontPath: _frontPath!,
        backPath: _backPath!,
        title: doc.title,
        pageSize: _pageSize,
      );
      await state.storage.saveExportBytes(pdfBytes, '${Formatters.sanitizeFileName(doc.title)}.pdf');
      if (!mounted) return;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => DocumentDetailScreen(documentId: doc.id)),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to compose ID card: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ready = _frontPath != null && _backPath != null;
    return Stack(
      children: [
        Scaffold(
          appBar: AppBar(title: const Text('Scan ID Card')),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text(
                'Capture or import both sides of your ID card. ScanPocket aligns them on one printable page using standard ID-1 dimensions.',
                style: TextStyle(fontSize: 13.5),
              ),
              const SizedBox(height: 16),
              _sideCard(
                label: 'Front Side',
                path: _frontPath,
                onCamera: () => _captureSide(isFront: true),
                onGallery: () => _pickSide(isFront: true),
              ),
              const SizedBox(height: 14),
              _sideCard(
                label: 'Back Side',
                path: _backPath,
                onCamera: () => _captureSide(isFront: false),
                onGallery: () => _pickSide(isFront: false),
              ),
              const SizedBox(height: 18),
              DropdownButtonFormField<PdfPageSizePreset>(
                initialValue: _pageSize,
                decoration: const InputDecoration(labelText: 'Output Page Size'),
                items: const [
                  PdfPageSizePreset.a4,
                  PdfPageSizePreset.letter,
                  PdfPageSizePreset.a5,
                ]
                    .map((p) => DropdownMenuItem(value: p, child: Text(p.label)))
                    .toList(),
                onChanged: (v) {
                  if (v != null) setState(() => _pageSize = v);
                },
              ),
              const SizedBox(height: 22),
              FilledButton.icon(
                onPressed: ready ? _generate : null,
                icon: const Icon(Icons.badge_rounded),
                label: const Text('Combine onto Single Page'),
              ),
            ],
          ),
        ),
        LoadingOverlay(visible: _busy, message: 'Compositing ID card page…'),
      ],
    );
  }

  Widget _sideCard({
    required String label,
    required String? path,
    required VoidCallback onCamera,
    required VoidCallback onGallery,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  path != null ? Icons.check_circle_rounded : Icons.credit_card_rounded,
                  color: path != null ? AppColors.success : AppColors.primary,
                ),
                const SizedBox(width: 8),
                Text(label, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              height: 140,
              decoration: BoxDecoration(
                color: isDark ? AppColors.darkSurfaceVariant : AppColors.lightSurfaceVariant,
                borderRadius: BorderRadius.circular(12),
              ),
              child: path == null
                  ? const Center(
                      child: Icon(Icons.add_a_photo_outlined, size: 34, color: AppColors.primary),
                    )
                  : ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.file(File(path), fit: BoxFit.contain),
                    ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: onGallery,
                    icon: const Icon(Icons.photo_library_outlined, size: 18),
                    label: const Text('Gallery'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: onCamera,
                    icon: const Icon(Icons.camera_alt_outlined, size: 18),
                    label: const Text('Scan'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
