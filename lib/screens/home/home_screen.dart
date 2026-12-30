import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../models/scan_models.dart';
import '../../providers/app_state_provider.dart';
import '../../widgets/document_card.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/loading_overlay.dart';
import '../../widgets/pdf_export_sheet.dart';
import '../editor/document_detail_screen.dart';
import '../files/trash_screen.dart';
import '../scanner/scanner_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.onOpenFiles});

  final VoidCallback onOpenFiles;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  final ImagePicker _picker = ImagePicker();
  bool _busy = false;
  String _busyMsg = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _openScanner() async {
    final state = context.read<AppStateProvider>();
    state.haptic();
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const ScannerScreen()),
    );
  }

  Future<void> _importFromGallery() async {
    final state = context.read<AppStateProvider>();
    final perm = await state.permissions.requestGallery();
    if (!mounted) return;
    if (!perm.granted) {
      _showPermissionSnack(perm.message, perm.permanentlyDenied);
      return;
    }

    final files = await _picker.pickMultiImage(imageQuality: 92);
    if (files.isEmpty || !mounted) return;

    setState(() {
      _busy = true;
      _busyMsg = 'Enhancing ${files.length} imported image(s)…';
    });
    try {
      final doc = await state.createDocumentFromImages(
        sourcePaths: files.map((f) => f.path).toList(),
        onProgress: (cur, total) {
          if (mounted) {
            setState(() => _busyMsg = 'Processing page $cur of $total…');
          }
        },
      );
      if (!mounted) return;
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => DocumentDetailScreen(documentId: doc.id)),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Import failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showPermissionSnack(String msg, bool permanentlyDenied) {
    final state = context.read<AppStateProvider>();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        action: permanentlyDenied
            ? SnackBarAction(
                label: 'Settings',
                onPressed: () => state.permissions.openSettings(),
              )
            : null,
      ),
    );
  }

  Future<void> _showDocActions(DocumentModel doc) async {
    final state = context.read<AppStateProvider>();
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(doc.title, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text('${doc.pageCount} pages • ${Formatters.fileSize(doc.totalSizeBytes)}'),
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.open_in_new_rounded),
              title: const Text('Open'),
              onTap: () => Navigator.pop(context, 'open'),
            ),
            ListTile(
              leading: Icon(doc.isFavorite ? Icons.star_rounded : Icons.star_border_rounded),
              title: Text(doc.isFavorite ? 'Remove from Favourites' : 'Add to Favourites'),
              onTap: () => Navigator.pop(context, 'fav'),
            ),
            ListTile(
              leading: const Icon(Icons.drive_file_rename_outline_rounded),
              title: const Text('Rename'),
              onTap: () => Navigator.pop(context, 'rename'),
            ),
            ListTile(
              leading: const Icon(Icons.ios_share_rounded),
              title: const Text('Export / Share'),
              onTap: () => Navigator.pop(context, 'export'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline_rounded, color: AppColors.error),
              title: const Text('Move to Recently Deleted',
                  style: TextStyle(color: AppColors.error)),
              onTap: () => Navigator.pop(context, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;

    switch (action) {
      case 'open':
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => DocumentDetailScreen(documentId: doc.id)),
        );
      case 'fav':
        await state.toggleFavorite(doc);
      case 'rename':
        await _promptRename(doc);
      case 'export':
        await _exportDoc(doc);
      case 'delete':
        await state.softDeleteDocuments([doc.id]);
    }
  }

  Future<void> _promptRename(DocumentModel doc) async {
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
    }
  }

  Future<void> _exportDoc(DocumentModel doc) async {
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
      _busyMsg = 'Exporting ${result.format.label}…';
    });
    try {
      final pages = await state.getPages(doc.id);
      final res = await state.exporter.exportDocument(
        document: doc,
        pages: pages,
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

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppStateProvider>();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final favorites = state.favoriteDocuments;
    final docs = state.documents;
    final folderMap = {for (final f in state.folders) f.id: f.name};

    return Stack(
      children: [
        Scaffold(
          appBar: AppBar(
            title: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [AppColors.primary, AppColors.secondary],
                    ),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.document_scanner_rounded, color: Colors.white, size: 19),
                ),
                const SizedBox(width: 10),
                const Text('ScanPocket'),
              ],
            ),
            actions: [
              IconButton(
                tooltip: 'Import from gallery',
                icon: const Icon(Icons.photo_library_outlined),
                onPressed: _importFromGallery,
              ),
              IconButton(
                tooltip: state.settings.isGridView ? 'List view' : 'Grid view',
                icon: Icon(
                  state.settings.isGridView
                      ? Icons.view_list_rounded
                      : Icons.grid_view_rounded,
                ),
                onPressed: state.toggleViewMode,
              ),
              PopupMenuButton<DocumentSortBy>(
                tooltip: 'Sort documents',
                icon: const Icon(Icons.sort_rounded),
                initialValue: state.settings.sortBy,
                onSelected: state.setSortBy,
                itemBuilder: (_) => DocumentSortBy.values
                    .map((s) => PopupMenuItem(value: s, child: Text(s.label)))
                    .toList(),
              ),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: _openScanner,
            icon: const Icon(Icons.camera_alt_rounded),
            label: const Text('Scan'),
          ),
          body: RefreshIndicator(
            onRefresh: state.refreshAll,
            child: CustomScrollView(
              slivers: [
                // Search bar + offline badge
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                    child: Column(
                      children: [
                        TextField(
                          controller: _searchCtrl,
                          onChanged: state.setSearchQuery,
                          decoration: InputDecoration(
                            hintText: 'Search documents or OCR text…',
                            prefixIcon: const Icon(Icons.search_rounded),
                            suffixIcon: _searchCtrl.text.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(Icons.close_rounded),
                                    onPressed: () {
                                      _searchCtrl.clear();
                                      state.setSearchQuery('');
                                    },
                                  )
                                : null,
                          ),
                        ),
                        const SizedBox(height: 12),
                        // Draft recovery banner if interrupted scan exists
                        if (state.recoverableDraft != null)
                          _DraftRecoveryBanner(
                            count: state.recoverableDraft!.imagePaths.length,
                            onRecover: () async {
                              setState(() {
                                _busy = true;
                                _busyMsg = 'Recovering interrupted scan…';
                              });
                              final doc = await state.recoverDraftIntoDocument();
                              if (!mounted) return;
                              setState(() => _busy = false);
                              if (doc != null) {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => DocumentDetailScreen(documentId: doc.id),
                                  ),
                                );
                              }
                            },
                            onDiscard: () => state.discardScanDraft(state.recoverableDraft!.id),
                          ),
                        _StorageSummaryCard(
                          stats: state.storageStats,
                          onOpenTrash: () => Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => const TrashScreen()),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                // Quick actions strip
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 2, 16, 14),
                    child: Row(
                      children: [
                        Expanded(
                          child: _QuickChipCard(
                            icon: Icons.photo_library_rounded,
                            color: AppColors.secondary,
                            label: 'Import Gallery',
                            onTap: _importFromGallery,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _QuickChipCard(
                            icon: Icons.folder_open_rounded,
                            color: AppColors.primary,
                            label: 'Folders (${state.folders.length})',
                            onTap: widget.onOpenFiles,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _QuickChipCard(
                            icon: Icons.delete_sweep_rounded,
                            color: AppColors.warning,
                            label: 'Trash (${state.trashedDocuments.length})',
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(builder: (_) => const TrashScreen()),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                // Folders strip
                if (state.folders.isNotEmpty) ...[
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
                      child: Row(
                        children: [
                          Text(
                            'Folders',
                            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                          ),
                          const Spacer(),
                          TextButton(
                            onPressed: widget.onOpenFiles,
                            child: const Text('See all'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: SizedBox(
                      height: 66,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        itemCount: state.folders.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 10),
                        itemBuilder: (_, i) {
                          final f = state.folders[i];
                          return InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: widget.onOpenFiles,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                              decoration: BoxDecoration(
                                color: isDark ? AppColors.darkSurface : AppColors.white,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
                                ),
                              ),
                              child: Row(
                                children: [
                                  Icon(Icons.folder_rounded, color: Color(f.colorValue), size: 26),
                                  const SizedBox(width: 9),
                                  Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(f.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                                      Text(
                                        '${f.documentCount} docs',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: isDark
                                              ? AppColors.darkTextSecondary
                                              : AppColors.lightTextSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  const SliverToBoxAdapter(child: SizedBox(height: 14)),
                ],

                // Favorites section
                if (favorites.isNotEmpty) ...[
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                      child: Row(
                        children: [
                          const Icon(Icons.star_rounded, color: Color(0xFFF59E0B), size: 20),
                          const SizedBox(width: 6),
                          Text(
                            'Favourites',
                            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: SizedBox(
                      height: 170,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        itemCount: favorites.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 12),
                        itemBuilder: (_, i) {
                          final doc = favorites[i];
                          return SizedBox(
                            width: 132,
                            child: DocumentCard(
                              document: doc,
                              isGrid: true,
                              onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => DocumentDetailScreen(documentId: doc.id),
                                ),
                              ),
                              onFavoriteToggle: () => state.toggleFavorite(doc),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  const SliverToBoxAdapter(child: SizedBox(height: 14)),
                ],

                // Recent documents header
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                    child: Row(
                      children: [
                        Text(
                          _searchCtrl.text.trim().isEmpty
                              ? 'Recent Documents'
                              : 'Search Results (${docs.length})',
                          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                        const Spacer(),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: AppColors.success.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.offline_pin_rounded,
                                  size: 13, color: AppColors.success),
                              SizedBox(width: 4),
                              Text(
                                'Offline',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.success,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                if (docs.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: EmptyState(
                      icon: Icons.document_scanner_outlined,
                      title: _searchCtrl.text.isNotEmpty
                          ? 'No matching documents'
                          : 'Your pocket scanner is ready',
                      subtitle: _searchCtrl.text.isNotEmpty
                          ? 'Try a different title or OCR keyword.'
                          : 'Scan receipts, notes, books, or ID cards completely offline with zero ads or watermarks.',
                      actionLabel: _searchCtrl.text.isNotEmpty ? null : 'Scan first document',
                      onAction: _searchCtrl.text.isNotEmpty ? null : _openScanner,
                    ),
                  )
                else if (state.settings.isGridView)
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
                    sliver: SliverGrid(
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 2,
                        mainAxisSpacing: 12,
                        crossAxisSpacing: 12,
                        childAspectRatio: 0.78,
                      ),
                      delegate: SliverChildBuilderDelegate(
                        (context, i) {
                          final doc = docs[i];
                          return DocumentCard(
                            document: doc,
                            isGrid: true,
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => DocumentDetailScreen(documentId: doc.id),
                              ),
                            ),
                            onFavoriteToggle: () => state.toggleFavorite(doc),
                            onMoreTap: () => _showDocActions(doc),
                          );
                        },
                        childCount: docs.length,
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
                    sliver: SliverList.separated(
                      itemCount: docs.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (context, i) {
                        final doc = docs[i];
                        return DocumentCard(
                          document: doc,
                          isGrid: false,
                          folderName: folderMap[doc.folderId],
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => DocumentDetailScreen(documentId: doc.id),
                            ),
                          ),
                          onFavoriteToggle: () => state.toggleFavorite(doc),
                          onMoreTap: () => _showDocActions(doc),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
        LoadingOverlay(visible: _busy, message: _busyMsg),
      ],
    );
  }
}

class _StorageSummaryCard extends StatelessWidget {
  const _StorageSummaryCard({required this.stats, required this.onOpenTrash});
  final StorageStats stats;
  final VoidCallback onOpenTrash;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppColors.primary, AppColors.secondary],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Icon(Icons.storage_rounded, color: Colors.white, size: 23),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Local Storage • ${Formatters.fileSize(stats.documentsBytes)}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 14.5,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${stats.documentCount} documents • ${stats.pageCount} pages • Unlimited scans',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.88),
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          if (stats.trashedCount > 0)
            TextButton(
              style: TextButton.styleFrom(foregroundColor: Colors.white),
              onPressed: onOpenTrash,
              child: Text('Trash (${stats.trashedCount})'),
            ),
        ],
      ),
    );
  }
}

class _QuickChipCard extends StatelessWidget {
  const _QuickChipCard({
    required this.icon,
    required this.color,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: isDark ? AppColors.darkSurface : AppColors.white,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: isDark ? AppColors.darkBorder : AppColors.lightBorder),
          ),
          child: Column(
            children: [
              Icon(icon, color: color, size: 22),
              const SizedBox(height: 5),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DraftRecoveryBanner extends StatelessWidget {
  const _DraftRecoveryBanner({
    required this.count,
    required this.onRecover,
    required this.onDiscard,
  });

  final int count;
  final VoidCallback onRecover;
  final VoidCallback onDiscard;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.warning.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.warning.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          const Icon(Icons.restore_rounded, color: AppColors.warning),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Interrupted scan found ($count page${count == 1 ? "" : "s"}). Recover it?',
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          ),
          TextButton(onPressed: onDiscard, child: const Text('Discard')),
          FilledButton(
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            ),
            onPressed: onRecover,
            child: const Text('Recover'),
          ),
        ],
      ),
    );
  }
}
