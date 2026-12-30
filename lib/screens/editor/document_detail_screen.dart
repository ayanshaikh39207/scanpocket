import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../models/scan_models.dart';
import '../../providers/app_state_provider.dart';
import '../../widgets/loading_overlay.dart';
import '../../widgets/pdf_export_sheet.dart';
import '../scanner/crop_adjust_screen.dart';
import '../scanner/enhance_screen.dart';
import '../scanner/scanner_screen.dart';
import 'document_editor_screen.dart';
import 'ocr_screen.dart';

class DocumentDetailScreen extends StatefulWidget {
  const DocumentDetailScreen({super.key, required this.documentId});
  final String documentId;

  @override
  State<DocumentDetailScreen> createState() => _DocumentDetailScreenState();
}

class _DocumentDetailScreenState extends State<DocumentDetailScreen> {
  final PageController _pageCtrl = PageController();
  final ImagePicker _picker = ImagePicker();
  DocumentModel? _doc;
  List<DocumentPageModel> _pages = const [];
  int _currentIndex = 0;
  bool _loading = true;
  bool _busy = false;
  String _busyMsg = '';

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _pageCtrl.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final state = context.read<AppStateProvider>();
    final doc = await state.getDocument(widget.documentId);
    final pages = await state.getPages(widget.documentId);
    if (!mounted) return;
    setState(() {
      _doc = doc;
      _pages = pages;
      _currentIndex = pages.isEmpty ? 0 : _currentIndex.clamp(0, pages.length - 1);
      _loading = false;
    });
  }

  DocumentPageModel? get _currentPage =>
      _pages.isEmpty ? null : _pages[_currentIndex.clamp(0, _pages.length - 1)];

  Future<void> _addPageFromCamera() async {
    final added = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => ScannerScreen(targetDocumentId: widget.documentId),
      ),
    );
    if (added == true) {
      await _reload();
    }
  }

  Future<void> _addPageFromGallery() async {
    final files = await _picker.pickMultiImage(imageQuality: 92);
    if (files.isEmpty || !mounted) return;
    final state = context.read<AppStateProvider>();
    setState(() {
      _busy = true;
      _busyMsg = 'Adding ${files.length} page(s)…';
    });
    try {
      for (final f in files) {
        await state.addPageToDocument(
          documentId: widget.documentId,
          sourcePath: f.path,
        );
      }
      await _reload();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportDocument() async {
    final doc = _doc;
    if (doc == null || _pages.isEmpty) return;
    final state = context.read<AppStateProvider>();
    final result = await PdfExportSheet.show(
      context,
      defaultFileName: doc.title,
      defaultPageSize: doc.defaultPageSize,
      defaultQuality: state.settings.defaultScanQuality,
      hasOcrText: doc.ocrText.trim().isNotEmpty,
    );
    if (result == null || !mounted) return;

    setState(() {
      _busy = true;
      _busyMsg = 'Building ${result.format.label}…';
    });
    try {
      final res = await state.exporter.exportDocument(
        document: doc,
        pages: _pages,
        format: result.format,
        pdfOptions: result.pdfOptions,
        saveToPickedLocation: result.pickDestination,
        shareAfter: result.shareImmediately,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(res.summary)));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Export failed: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reorderPagesSheet() async {
    final editable = List<DocumentPageModel>.from(_pages);
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.68,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Reorder / Manage Pages',
                          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                        ),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('Save Order'),
                      ),
                    ],
                  ),
                ),
                const Divider(),
                Expanded(
                  child: ReorderableListView.builder(
                    itemCount: editable.length,
                    onReorder: (oldIdx, newIdx) {
                      setLocal(() {
                        if (newIdx > oldIdx) newIdx--;
                        final item = editable.removeAt(oldIdx);
                        editable.insert(newIdx, item);
                      });
                    },
                    itemBuilder: (_, i) {
                      final pg = editable[i];
                      return ListTile(
                        key: ValueKey(pg.id),
                        leading: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.drag_handle_rounded),
                            const SizedBox(width: 8),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: Image.file(
                                File(pg.thumbnailPath),
                                width: 38,
                                height: 50,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) => const Icon(Icons.image_outlined),
                              ),
                            ),
                          ],
                        ),
                        title: Text('Page ${i + 1}'),
                        subtitle: Text('${pg.width}×${pg.height} • ${Formatters.fileSize(pg.sizeBytes)}'),
                        trailing: Text(pg.filterType.label),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (saved == true && mounted) {
      await context.read<AppStateProvider>().reorderPages(
            widget.documentId,
            editable.map((e) => e.id).toList(),
          );
      await _reload();
    }
  }

  Future<void> _renameDoc() async {
    final doc = _doc;
    if (doc == null) return;
    final ctrl = TextEditingController(text: doc.title);
    final res = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Rename Document'),
        content: TextField(controller: ctrl, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(context, ctrl.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (res != null && res.trim().isNotEmpty && mounted) {
      await context.read<AppStateProvider>().renameDocument(doc, res);
      await _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppStateProvider>();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final doc = _doc;
    final curr = _currentPage;

    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (doc == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('Document not found.')),
      );
    }

    return Stack(
      children: [
        Scaffold(
          appBar: AppBar(
            title: GestureDetector(
              onTap: _renameDoc,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(doc.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                  Text(
                    '${_pages.length} page(s) • ${Formatters.fileSize(doc.totalSizeBytes)}',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w400,
                      color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary,
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              IconButton(
                tooltip: 'Favourite',
                icon: Icon(
                  doc.isFavorite ? Icons.star_rounded : Icons.star_border_rounded,
                  color: doc.isFavorite ? const Color(0xFFF59E0B) : null,
                ),
                onPressed: () async {
                  await state.toggleFavorite(doc);
                  await _reload();
                },
              ),
              IconButton(
                tooltip: 'Export / Share',
                icon: const Icon(Icons.ios_share_rounded),
                onPressed: _exportDocument,
              ),
              PopupMenuButton<String>(
                onSelected: (v) async {
                  if (v == 'rename') await _renameDoc();
                  if (v == 'add_cam') await _addPageFromCamera();
                  if (v == 'add_gal') await _addPageFromGallery();
                  if (v == 'reorder') await _reorderPagesSheet();
                  if (v == 'dup' && curr != null) {
                    await state.duplicatePage(curr);
                    await _reload();
                  }
                  if (v == 'del_page' && curr != null) {
                    await state.deletePage(curr);
                    await _reload();
                  }
                  if (v == 'del_doc') {
                    await state.softDeleteDocuments([doc.id]);
                    if (context.mounted) Navigator.pop(context);
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'rename', child: Text('Rename document')),
                  PopupMenuItem(value: 'add_cam', child: Text('Add page (Camera)')),
                  PopupMenuItem(value: 'add_gal', child: Text('Add page (Gallery)')),
                  PopupMenuItem(value: 'reorder', child: Text('Reorder pages (drag & drop)')),
                  PopupMenuItem(value: 'dup', child: Text('Duplicate current page')),
                  PopupMenuItem(value: 'del_page', child: Text('Delete current page')),
                  PopupMenuItem(
                    value: 'del_doc',
                    child: Text('Move document to Trash', style: TextStyle(color: AppColors.error)),
                  ),
                ],
              ),
            ],
          ),
          body: Column(
            children: [
              // Main page viewer
              Expanded(
                child: _pages.isEmpty
                    ? Center(
                        child: FilledButton.icon(
                          onPressed: _addPageFromCamera,
                          icon: const Icon(Icons.add_a_photo_rounded),
                          label: const Text('Add First Page'),
                        ),
                      )
                    : PageView.builder(
                        controller: _pageCtrl,
                        itemCount: _pages.length,
                        onPageChanged: (i) => setState(() => _currentIndex = i),
                        itemBuilder: (_, i) {
                          final pg = _pages[i];
                          return InteractiveViewer(
                            minScale: 1.0,
                            maxScale: 4.0,
                            child: Center(
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(14),
                                  child: Image.file(
                                    File(pg.processedPath),
                                    fit: BoxFit.contain,
                                    key: ValueKey(pg.processedPath),
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              ),

              // Thumbnail strip
              if (_pages.length > 1)
                SizedBox(
                  height: 76,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                    itemCount: _pages.length + 1,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (_, i) {
                      if (i == _pages.length) {
                        return InkWell(
                          onTap: _addPageFromCamera,
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            width: 48,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: AppColors.primary.withValues(alpha: 0.5),
                              ),
                            ),
                            child: const Icon(Icons.add_rounded, color: AppColors.primary),
                          ),
                        );
                      }
                      final pg = _pages[i];
                      final active = i == _currentIndex;
                      return GestureDetector(
                        onTap: () {
                          _pageCtrl.animateToPage(
                            i,
                            duration: const Duration(milliseconds: 220),
                            curve: Curves.easeOut,
                          );
                        },
                        child: Container(
                          width: 48,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: active ? AppColors.primary : Colors.transparent,
                              width: 2.5,
                            ),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: Image.file(
                              File(pg.thumbnailPath),
                              fit: BoxFit.cover,
                              cacheWidth: 160,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),

              // Action bar
              Container(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 16),
                decoration: BoxDecoration(
                  color: isDark ? AppColors.darkSurface : AppColors.white,
                  border: Border(
                    top: BorderSide(
                      color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
                    ),
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _actionBtn(Icons.crop_rounded, 'Crop', curr == null ? null : () async {
                      final res = await Navigator.push<DocumentPageModel>(
                        context,
                        MaterialPageRoute(builder: (_) => CropAdjustScreen(page: curr)),
                      );
                      if (res != null) await _reload();
                    }),
                    _actionBtn(Icons.auto_fix_high_rounded, 'Enhance', curr == null ? null : () async {
                      final res = await Navigator.push<DocumentPageModel>(
                        context,
                        MaterialPageRoute(builder: (_) => EnhanceScreen(page: curr)),
                      );
                      if (res != null) await _reload();
                    }),
                    _actionBtn(Icons.edit_rounded, 'Annotate', curr == null ? null : () async {
                      final res = await Navigator.push<bool>(
                        context,
                        MaterialPageRoute(builder: (_) => DocumentEditorScreen(page: curr)),
                      );
                      if (res == true) await _reload();
                    }),
                    _actionBtn(Icons.text_snippet_rounded, 'OCR', curr == null ? null : () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => OcrScreen(
                            page: curr,
                            document: doc,
                            pages: _pages,
                          ),
                        ),
                      );
                      await _reload();
                    }),
                    _actionBtn(Icons.picture_as_pdf_rounded, 'PDF', _exportDocument),
                  ],
                ),
              ),
            ],
          ),
        ),
        LoadingOverlay(visible: _busy, message: _busyMsg),
      ],
    );
  }

  Widget _actionBtn(IconData icon, String label, VoidCallback? onTap) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 22, color: onTap == null ? Colors.grey : AppColors.primary),
            const SizedBox(height: 3),
            Text(label, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }
}
