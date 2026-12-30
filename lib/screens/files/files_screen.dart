import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_colors.dart';
import '../../models/scan_models.dart';
import '../../providers/app_state_provider.dart';
import '../../widgets/document_card.dart';
import '../../widgets/empty_state.dart';
import '../editor/document_detail_screen.dart';
import 'trash_screen.dart';

class FilesScreen extends StatefulWidget {
  const FilesScreen({super.key});

  @override
  State<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends State<FilesScreen> {
  String? _selectedFolderId;
  bool _onlyFavorites = false;
  final Set<String> _selectedDocIds = {};
  final TextEditingController _searchCtrl = TextEditingController();

  bool get _selectionMode => _selectedDocIds.isNotEmpty;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _createFolderDialog() async {
    final ctrl = TextEditingController();
    var chosenColor = AppColors.folderPalette.first.toARGB32();
    final created = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('New Folder'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: ctrl,
                autofocus: true,
                decoration: const InputDecoration(hintText: 'e.g. Receipts, IDs, Study'),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: AppColors.folderPalette.map((c) {
                  final val = c.toARGB32();
                  final isSel = chosenColor == val;
                  return InkWell(
                    onTap: () => setLocal(() => chosenColor = val),
                    child: Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: c,
                        shape: BoxShape.circle,
                        border: isSel ? Border.all(color: Colors.black, width: 2.5) : null,
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Create'),
            ),
          ],
        ),
      ),
    );
    if (created == true && ctrl.text.trim().isNotEmpty && mounted) {
      await context.read<AppStateProvider>().createFolder(ctrl.text, colorValue: chosenColor);
    }
  }

  Future<void> _moveSelectedDialog() async {
    final state = context.read<AppStateProvider>();
    final target = await showModalBottomSheet<String?>(
      context: context,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text('Move to Folder', style: TextStyle(fontWeight: FontWeight.w700)),
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.folder_off_outlined),
              title: const Text('No Folder (Root)'),
              onTap: () => Navigator.pop(context, ''),
            ),
            ...state.folders.map(
              (f) => ListTile(
                leading: Icon(Icons.folder_rounded, color: Color(f.colorValue)),
                title: Text(f.name),
                onTap: () => Navigator.pop(context, f.id),
              ),
            ),
          ],
        ),
      ),
    );
    if (target == null || !mounted) return;
    await state.moveDocuments(
      _selectedDocIds.toList(),
      target.isEmpty ? null : target,
    );
    setState(() => _selectedDocIds.clear());
  }

  Future<void> _copySelected() async {
    final state = context.read<AppStateProvider>();
    final docs = state.documents.where((d) => _selectedDocIds.contains(d.id)).toList();
    for (final doc in docs) {
      await state.copyDocument(doc);
    }
    if (!mounted) return;
    setState(() => _selectedDocIds.clear());
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Copied ${docs.length} document(s).')),
    );
  }

  Future<void> _deleteSelected() async {
    final state = context.read<AppStateProvider>();
    final count = _selectedDocIds.length;
    await state.softDeleteDocuments(_selectedDocIds.toList());
    if (!mounted) return;
    setState(() => _selectedDocIds.clear());
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Moved $count document(s) to Recently Deleted.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppStateProvider>();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final folderMap = {for (final f in state.folders) f.id: f.name};

    final filtered = state.documents.where((d) {
      if (_selectedFolderId != null && d.folderId != _selectedFolderId) return false;
      if (_onlyFavorites && !d.isFavorite) return false;
      return true;
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: _selectionMode
            ? Text('${_selectedDocIds.length} selected')
            : const Text('Files'),
        leading: _selectionMode
            ? IconButton(
                icon: const Icon(Icons.close_rounded),
                onPressed: () => setState(() => _selectedDocIds.clear()),
              )
            : null,
        actions: _selectionMode
            ? [
                IconButton(
                  tooltip: 'Move to folder',
                  icon: const Icon(Icons.drive_file_move_outlined),
                  onPressed: _moveSelectedDialog,
                ),
                IconButton(
                  tooltip: 'Copy',
                  icon: const Icon(Icons.copy_rounded),
                  onPressed: _copySelected,
                ),
                IconButton(
                  tooltip: 'Delete',
                  icon: const Icon(Icons.delete_outline_rounded, color: AppColors.error),
                  onPressed: _deleteSelected,
                ),
              ]
            : [
                IconButton(
                  tooltip: 'New folder',
                  icon: const Icon(Icons.create_new_folder_outlined),
                  onPressed: _createFolderDialog,
                ),
                IconButton(
                  tooltip: 'Recently deleted',
                  icon: const Icon(Icons.delete_outline_rounded),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const TrashScreen()),
                  ),
                ),
                PopupMenuButton<DocumentSortBy>(
                  icon: const Icon(Icons.sort_rounded),
                  initialValue: state.settings.sortBy,
                  onSelected: state.setSortBy,
                  itemBuilder: (_) => DocumentSortBy.values
                      .map((s) => PopupMenuItem(value: s, child: Text(s.label)))
                      .toList(),
                ),
              ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: TextField(
              controller: _searchCtrl,
              onChanged: state.setSearchQuery,
              decoration: InputDecoration(
                hintText: 'Filter by title or extracted text…',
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
          ),
          // Filter chips for All / Favorites / Folders
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: FilterChip(
                    label: const Text('All'),
                    selected: _selectedFolderId == null && !_onlyFavorites,
                    onSelected: (_) => setState(() {
                      _selectedFolderId = null;
                      _onlyFavorites = false;
                    }),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: FilterChip(
                    avatar: const Icon(Icons.star_rounded, size: 16, color: Color(0xFFF59E0B)),
                    label: const Text('Favourites'),
                    selected: _onlyFavorites,
                    onSelected: (v) => setState(() => _onlyFavorites = v),
                  ),
                ),
                ...state.folders.map((f) {
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: GestureDetector(
                      onLongPress: () => _folderActions(f),
                      child: FilterChip(
                        avatar: Icon(Icons.folder_rounded, size: 16, color: Color(f.colorValue)),
                        label: Text('${f.name} (${f.documentCount})'),
                        selected: _selectedFolderId == f.id,
                        onSelected: (v) => setState(() {
                          _selectedFolderId = v ? f.id : null;
                        }),
                      ),
                    ),
                  );
                }),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: filtered.isEmpty
                ? EmptyState(
                    icon: Icons.folder_open_rounded,
                    title: 'No documents here',
                    subtitle: _selectedFolderId != null
                        ? 'Long-press any document to move it into this folder.'
                        : 'Scan a document or create folders to stay organized.',
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (_, i) {
                      final doc = filtered[i];
                      final isSel = _selectedDocIds.contains(doc.id);
                      return DocumentCard(
                        document: doc,
                        isGrid: false,
                        folderName: folderMap[doc.folderId],
                        selected: isSel,
                        selectionMode: _selectionMode,
                        onTap: () {
                          if (_selectionMode) {
                            setState(() {
                              if (isSel) {
                                _selectedDocIds.remove(doc.id);
                              } else {
                                _selectedDocIds.add(doc.id);
                              }
                            });
                          } else {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => DocumentDetailScreen(documentId: doc.id),
                              ),
                            );
                          }
                        },
                        onLongPress: () {
                          state.haptic();
                          setState(() {
                            if (isSel) {
                              _selectedDocIds.remove(doc.id);
                            } else {
                              _selectedDocIds.add(doc.id);
                            }
                          });
                        },
                        onFavoriteToggle: () => state.toggleFavorite(doc),
                      );
                    },
                  ),
          ),
          if (state.folders.isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              alignment: Alignment.centerLeft,
              child: Text(
                'Tip: Long-press a folder chip to rename/delete, or a document to multi-select.',
                style: TextStyle(
                  fontSize: 11.5,
                  color: isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _folderActions(FolderModel folder) async {
    final state = context.read<AppStateProvider>();
    final res = await showModalBottomSheet<String>(
      context: context,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.folder_rounded, color: Color(folder.colorValue)),
              title: Text(folder.name, style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Rename folder'),
              onTap: () => Navigator.pop(context, 'rename'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline_rounded, color: AppColors.error),
              title: const Text('Delete folder (keeps documents)',
                  style: TextStyle(color: AppColors.error)),
              onTap: () => Navigator.pop(context, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || res == null) return;
    if (res == 'delete') {
      if (_selectedFolderId == folder.id) {
        setState(() => _selectedFolderId = null);
      }
      await state.deleteFolder(folder.id);
    } else if (res == 'rename') {
      final ctrl = TextEditingController(text: folder.name);
      final name = await showDialog<String>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('Rename Folder'),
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
      if (name != null && name.trim().isNotEmpty && mounted) {
        await state.renameFolder(folder, name);
      }
    }
  }
}
