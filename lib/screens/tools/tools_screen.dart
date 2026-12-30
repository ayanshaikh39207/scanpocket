import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/page_sizes.dart';
import '../../models/scan_models.dart';
import '../../providers/app_state_provider.dart';
import '../../widgets/loading_overlay.dart';
import '../editor/ocr_screen.dart';
import '../editor/signature_pad_screen.dart';
import 'id_card_scanner_screen.dart';

class ToolsScreen extends StatefulWidget {
  const ToolsScreen({super.key});

  @override
  State<ToolsScreen> createState() => _ToolsScreenState();
}

class _ToolsScreenState extends State<ToolsScreen> {
  final ImagePicker _picker = ImagePicker();
  bool _busy = false;
  String _busyMsg = '';

  Future<void> _runBusy(String msg, Future<void> Function() task) async {
    setState(() {
      _busy = true;
      _busyMsg = msg;
    });
    try {
      await task();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<List<PlatformFile>> _pickPdfs({bool multiple = false}) async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['pdf'],
      dialogTitle: multiple ? 'Select PDF files' : 'Select a PDF file',
    );
    return files;
  }

  Future<Uint8List?> _readPlatformFileBytes(PlatformFile f) async {
    return f.readAsBytes();
  }

  Future<void> _imageToPdf() async {
    final images = await _picker.pickMultiImage(imageQuality: 92);
    if (images.isEmpty || !mounted) return;
    final state = context.read<AppStateProvider>();

    final name = await _promptText(
      title: 'Image to PDF',
      label: 'Output PDF name',
      initial: 'Images_${Formatters.fileStamp()}',
    );
    if (name == null || !mounted) return;

    await _runBusy('Converting ${images.length} image(s) to PDF…', () async {
      final bytes = await state.pdf.buildPdfFromImages(
        imagePaths: images.map((e) => e.path).toList(),
        options: PdfExportOptions(
          fileName: name,
          pageSize: state.settings.defaultPdfSize,
          quality: state.settings.defaultScanQuality,
        ),
      );
      await state.exporter.saveBytesAndOptionallyShare(
        bytes: bytes,
        fileName: '${Formatters.sanitizeFileName(name)}.pdf',
        mimeType: 'application/pdf',
        share: true,
      );
      if (mounted) {
        _toast('Created PDF (${Formatters.fileSize(bytes.length)})');
      }
    });
  }

  Future<void> _pdfToImage() async {
    final files = await _pickPdfs();
    if (files.isEmpty || !mounted) return;
    final state = context.read<AppStateProvider>();
    final bytes = await _readPlatformFileBytes(files.first);
    if (bytes == null) return;

    await _runBusy('Rendering PDF pages to JPG images…', () async {
      final imgs = await state.pdf.renderPdfToImages(
        pdfBytes: bytes,
        dpi: state.settings.defaultScanQuality.rasterDpi,
        asJpg: true,
      );
      final saved = <String>[];
      final base = Formatters.sanitizeFileName(
        files.first.name.replaceAll(RegExp(r'\.pdf$', caseSensitive: false), ''),
      );
      for (var i = 0; i < imgs.length; i++) {
        saved.add(await state.storage.saveExportBytes(imgs[i], '${base}_page_${i + 1}.jpg'));
      }
      if (saved.isNotEmpty) {
        await state.exporter.shareFiles(saved, subject: '$base Images');
      }
      if (mounted) _toast('Exported ${saved.length} image(s).');
    });
  }

  Future<void> _mergePdf() async {
    final files = await _pickPdfs(multiple: true);
    if (files.length < 2) {
      _toast('Select at least 2 PDF files to merge.');
      return;
    }
    if (!mounted) return;
    final state = context.read<AppStateProvider>();
    final name = await _promptText(
      title: 'Merge ${files.length} PDFs',
      label: 'Merged filename',
      initial: 'Merged_${Formatters.fileStamp()}',
    );
    if (name == null || !mounted) return;

    await _runBusy('Merging ${files.length} PDFs…', () async {
      final buffers = <Uint8List>[];
      for (final f in files) {
        final b = await _readPlatformFileBytes(f);
        if (b != null) buffers.add(b);
      }
      final merged = await state.pdf.mergePdfs(
        pdfBuffers: buffers,
        title: name,
        quality: state.settings.defaultScanQuality,
      );
      await state.exporter.saveBytesAndOptionallyShare(
        bytes: merged,
        fileName: '${Formatters.sanitizeFileName(name)}.pdf',
        mimeType: 'application/pdf',
        share: true,
      );
      if (mounted) _toast('Merged PDF ready (${Formatters.fileSize(merged.length)}).');
    });
  }

  Future<void> _splitPdf() async {
    final files = await _pickPdfs();
    if (files.isEmpty || !mounted) return;
    final state = context.read<AppStateProvider>();
    final bytes = await _readPlatformFileBytes(files.first);
    if (bytes == null) return;

    var count = 0;
    await _runBusy('Reading PDF pages…', () async {
      count = await state.pdf.countPdfPages(bytes);
    });
    if (!mounted || count == 0) return;

    final range = await _promptText(
      title: 'Split PDF ($count pages)',
      label: 'Pages to keep (e.g. 1,3-4)',
      initial: '1',
    );
    if (range == null || !mounted) return;
    final selected = _parsePageRanges(range, count);
    if (selected.isEmpty) {
      _toast('No valid page numbers entered.');
      return;
    }

    await _runBusy('Splitting selected pages…', () async {
      final split = await state.pdf.splitPdf(
        pdfBytes: bytes,
        oneBasedPages: selected,
        title: 'Split_${Formatters.fileStamp()}',
        quality: state.settings.defaultScanQuality,
      );
      await state.exporter.saveBytesAndOptionallyShare(
        bytes: split,
        fileName: 'Split_${Formatters.fileStamp()}.pdf',
        mimeType: 'application/pdf',
        share: true,
      );
      if (mounted) _toast('Split ${selected.length} page(s) (${Formatters.fileSize(split.length)}).');
    });
  }

  Future<void> _compressPdf() async {
    final files = await _pickPdfs();
    if (files.isEmpty || !mounted) return;
    final state = context.read<AppStateProvider>();
    final bytes = await _readPlatformFileBytes(files.first);
    if (bytes == null) return;

    final level = await showModalBottomSheet<PdfCompressionLevel>(
      context: context,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: const Text('Select Compression Level',
                  style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text('Original size: ${Formatters.fileSize(bytes.length)}'),
            ),
            const Divider(),
            ...PdfCompressionLevel.values.where((l) => l != PdfCompressionLevel.none).map(
                  (l) => ListTile(
                    leading: const Icon(Icons.compress_rounded),
                    title: Text(l.label),
                    onTap: () => Navigator.pop(context, l),
                  ),
                ),
          ],
        ),
      ),
    );
    if (level == null || !mounted) return;

    await _runBusy('Compressing PDF (${level.label})…', () async {
      final compressed = await state.pdf.compressPdf(
        pdfBytes: bytes,
        level: level,
        title: 'Compressed_${Formatters.fileStamp()}',
      );
      await state.exporter.saveBytesAndOptionallyShare(
        bytes: compressed,
        fileName: 'Compressed_${Formatters.fileStamp()}.pdf',
        mimeType: 'application/pdf',
        share: true,
      );
      if (mounted) {
        _toast(
          'Compressed ${Formatters.fileSize(bytes.length)} → ${Formatters.fileSize(compressed.length)}',
        );
      }
    });
  }

  Future<void> _organizePdf() async {
    final files = await _pickPdfs();
    if (files.isEmpty || !mounted) return;
    final state = context.read<AppStateProvider>();
    final bytes = await _readPlatformFileBytes(files.first);
    if (bytes == null) return;

    var count = 0;
    await _runBusy('Inspecting PDF…', () async {
      count = await state.pdf.countPdfPages(bytes);
    });
    if (!mounted || count == 0) return;

    final order = List<int>.generate(count, (i) => i);
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.65,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text('Organize PDF Pages',
                            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                      ),
                      FilledButton(
                        onPressed: order.isEmpty ? null : () => Navigator.pop(ctx, true),
                        child: const Text('Export'),
                      ),
                    ],
                  ),
                ),
                const Divider(),
                Expanded(
                  child: ReorderableListView.builder(
                    itemCount: order.length,
                    onReorder: (oldI, newI) {
                      setLocal(() {
                        if (newI > oldI) newI--;
                        final item = order.removeAt(oldI);
                        order.insert(newI, item);
                      });
                    },
                    itemBuilder: (_, i) => ListTile(
                      key: ValueKey('pdf_p_${order[i]}_$i'),
                      leading: const Icon(Icons.drag_handle_rounded),
                      title: Text('Original Page ${order[i] + 1}'),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline_rounded, color: AppColors.error),
                        onPressed: () => setLocal(() => order.removeAt(i)),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (confirmed != true || order.isEmpty || !mounted) return;

    await _runBusy('Rebuilding organized PDF…', () async {
      final out = await state.pdf.organizePdf(
        pdfBytes: bytes,
        orderedZeroBasedPages: order,
        title: 'Organized_${Formatters.fileStamp()}',
        quality: state.settings.defaultScanQuality,
      );
      await state.exporter.saveBytesAndOptionallyShare(
        bytes: out,
        fileName: 'Organized_${Formatters.fileStamp()}.pdf',
        mimeType: 'application/pdf',
        share: true,
      );
      if (mounted) _toast('Exported organized PDF (${order.length} pages).');
    });
  }

  Future<void> _protectPdf() async {
    final files = await _pickPdfs();
    if (files.isEmpty || !mounted) return;
    final state = context.read<AppStateProvider>();
    final bytes = await _readPlatformFileBytes(files.first);
    if (bytes == null) return;

    final pw = await _promptText(
      title: 'Protect PDF (RC4-128)',
      label: 'Set PDF open password',
      initial: '',
      obscure: true,
    );
    if (pw == null || pw.isEmpty || !mounted) return;

    await _runBusy('Encrypting PDF locally…', () async {
      final encrypted = await state.pdf.protectExistingPdf(
        pdfBytes: bytes,
        userPassword: pw,
        ownerPassword: pw,
      );
      await state.exporter.saveBytesAndOptionallyShare(
        bytes: encrypted,
        fileName: 'Protected_${Formatters.fileStamp()}.pdf',
        mimeType: 'application/pdf',
        share: true,
      );
      if (mounted) _toast('Password-protected PDF saved & ready to share.');
    });
  }

  Future<void> _signPdf() async {
    final files = await _pickPdfs();
    if (files.isEmpty || !mounted) return;
    final bytes = await _readPlatformFileBytes(files.first);
    if (bytes == null || !mounted) return;

    final sig = await Navigator.push<SignatureModel>(
      context,
      MaterialPageRoute(builder: (_) => const SignaturePadScreen(pickMode: true)),
    );
    if (sig == null || !mounted) return;
    final state = context.read<AppStateProvider>();

    await _runBusy('Applying signature to PDF…', () async {
      final sigBytes = await File(sig.imagePath).readAsBytes();
      final signed = await state.pdf.signPdf(
        pdfBytes: bytes,
        signaturePngBytes: sigBytes,
        targetPageZeroBased: 0,
        title: 'Signed_${Formatters.fileStamp()}',
      );
      await state.exporter.saveBytesAndOptionallyShare(
        bytes: signed,
        fileName: 'Signed_${Formatters.fileStamp()}.pdf',
        mimeType: 'application/pdf',
        share: true,
      );
      if (mounted) _toast('Signed PDF created.');
    });
  }

  Future<void> _extractTextTool() async {
    final image = await _picker.pickImage(source: ImageSource.gallery, imageQuality: 92);
    if (image == null || !mounted) return;
    final state = context.read<AppStateProvider>();
    await _runBusy('Preparing image for offline OCR…', () async {
      final doc = await state.createDocumentFromImages(
        sourcePaths: [image.path],
        title: 'OCR ${Formatters.fileStamp()}',
      );
      final pages = await state.getPages(doc.id);
      if (!mounted) return;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => OcrScreen(document: doc, pages: pages),
        ),
      );
    });
  }

  List<int> _parsePageRanges(String input, int maxPage) {
    final result = <int>{};
    for (final part in input.split(',')) {
      final trimmed = part.trim();
      if (trimmed.contains('-')) {
        final bounds = trimmed.split('-');
        final a = int.tryParse(bounds.first.trim());
        final b = int.tryParse(bounds.last.trim());
        if (a != null && b != null) {
          for (var i = a; i <= b; i++) {
            if (i >= 1 && i <= maxPage) result.add(i);
          }
        }
      } else {
        final n = int.tryParse(trimmed);
        if (n != null && n >= 1 && n <= maxPage) result.add(n);
      }
    }
    return result.toList()..sort();
  }

  Future<String?> _promptText({
    required String title,
    required String label,
    required String initial,
    bool obscure = false,
  }) {
    final ctrl = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          obscureText: obscure,
          decoration: InputDecoration(labelText: label),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(context, ctrl.text.trim()),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final tools = <_ToolItem>[
      _ToolItem('Image to PDF', 'Multiple images → PDF', Icons.photo_library_rounded, AppColors.primary, _imageToPdf),
      _ToolItem('PDF to Image', 'Export pages as JPG', Icons.collections_rounded, AppColors.secondary, _pdfToImage),
      _ToolItem('Merge PDF', 'Combine multiple PDFs', Icons.call_merge_rounded, const Color(0xFF0EA5E9), _mergePdf),
      _ToolItem('Split PDF', 'Extract page ranges', Icons.call_split_rounded, const Color(0xFF8B5CF6), _splitPdf),
      _ToolItem('Compress PDF', 'Reduce file size', Icons.compress_rounded, AppColors.success, _compressPdf),
      _ToolItem('Organize PDF', 'Reorder or delete pages', Icons.reorder_rounded, const Color(0xFFF59E0B), _organizePdf),
      _ToolItem('Protect PDF', 'RC4-128 password lock', Icons.lock_rounded, AppColors.error, _protectPdf),
      _ToolItem('Sign PDF', 'Add handwritten sign', Icons.draw_rounded, const Color(0xFFEC4899), _signPdf),
      _ToolItem('Extract Text', 'Offline OCR (EN/HI/GU)', Icons.text_snippet_rounded, const Color(0xFF06B6D4), _extractTextTool),
      _ToolItem(
        'Scan ID Card',
        'Front & back on 1 page',
        Icons.badge_rounded,
        const Color(0xFF14B8A6),
        () => Navigator.push(context, MaterialPageRoute(builder: (_) => const IdCardScannerScreen())),
      ),
      _ToolItem(
        'Signatures',
        'Manage saved signatures',
        Icons.history_edu_rounded,
        const Color(0xFF64748B),
        () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SignaturePadScreen(pickMode: false))),
      ),
    ];

    return Stack(
      children: [
        Scaffold(
          appBar: AppBar(title: const Text('PDF & Scan Tools')),
          body: GridView.builder(
            padding: const EdgeInsets.all(16),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              childAspectRatio: 1.24,
            ),
            itemCount: tools.length,
            itemBuilder: (_, i) {
              final t = tools[i];
              return Card(
                child: InkWell(
                  borderRadius: BorderRadius.circular(18),
                  onTap: () {
                    context.read<AppStateProvider>().haptic();
                    t.onTap();
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            color: t.color.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(13),
                          ),
                          child: Icon(t.icon, color: t.color, size: 22),
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(t.title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
                            const SizedBox(height: 2),
                            Text(
                              t.subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 11.5, color: Colors.grey),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        LoadingOverlay(visible: _busy, message: _busyMsg),
      ],
    );
  }
}

class _ToolItem {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  const _ToolItem(this.title, this.subtitle, this.icon, this.color, this.onTap);
}
