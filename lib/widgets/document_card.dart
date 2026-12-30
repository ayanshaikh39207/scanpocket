import 'dart:io';
import 'package:flutter/material.dart';
import '../core/theme/app_colors.dart';
import '../core/utils/formatters.dart';
import '../models/scan_models.dart';

class DocumentCard extends StatelessWidget {
  const DocumentCard({
    super.key,
    required this.document,
    required this.isGrid,
    required this.onTap,
    this.onLongPress,
    this.onFavoriteToggle,
    this.onMoreTap,
    this.selected = false,
    this.selectionMode = false,
    this.folderName,
  });

  final DocumentModel document;
  final bool isGrid;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onFavoriteToggle;
  final VoidCallback? onMoreTap;
  final bool selected;
  final bool selectionMode;
  final String? folderName;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final borderColor = selected
        ? AppColors.primary
        : (isDark ? AppColors.darkBorder : AppColors.lightBorder);

    return Material(
      color: isDark ? AppColors.darkSurface : AppColors.white,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(18),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: borderColor, width: selected ? 2 : 1),
          ),
          child: isGrid ? _buildGrid(context, isDark) : _buildList(context, isDark),
        ),
      ),
    );
  }

  Widget _buildGrid(BuildContext context, bool isDark) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(17)),
            child: Stack(
              fit: StackFit.expand,
              children: [
                _Thumbnail(path: document.coverThumbnailPath, isDark: isDark),
                Positioned(
                  top: 8,
                  left: 8,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '${document.pageCount}p',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: 6,
                  right: 6,
                  child: selectionMode
                      ? _SelectionBadge(selected: selected)
                      : Material(
                          color: Colors.black.withValues(alpha: 0.35),
                          shape: const CircleBorder(),
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            onTap: onFavoriteToggle,
                            child: Padding(
                              padding: const EdgeInsets.all(6),
                              child: Icon(
                                document.isFavorite
                                    ? Icons.star_rounded
                                    : Icons.star_border_rounded,
                                size: 17,
                                color: document.isFavorite
                                    ? const Color(0xFFFACC15)
                                    : Colors.white,
                              ),
                            ),
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(11, 9, 6, 9),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      document.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13.5,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${Formatters.relativeDate(document.updatedAt)} • ${Formatters.fileSize(document.totalSizeBytes)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: isDark
                            ? AppColors.darkTextSecondary
                            : AppColors.lightTextSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              if (!selectionMode && onMoreTap != null)
                IconButton(
                  icon: const Icon(Icons.more_vert_rounded, size: 19),
                  visualDensity: VisualDensity.compact,
                  onPressed: onMoreTap,
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildList(BuildContext context, bool isDark) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              width: 54,
              height: 68,
              child: _Thumbnail(path: document.coverThumbnailPath, isDark: isDark),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  document.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5),
                ),
                const SizedBox(height: 4),
                Text(
                  '${document.pageCount} ${document.pageCount == 1 ? "page" : "pages"} • '
                  '${Formatters.fileSize(document.totalSizeBytes)} • '
                  '${Formatters.relativeDate(document.updatedAt)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark
                        ? AppColors.darkTextSecondary
                        : AppColors.lightTextSecondary,
                  ),
                ),
                if (folderName != null) ...[
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      const Icon(Icons.folder_rounded, size: 13, color: AppColors.secondary),
                      const SizedBox(width: 4),
                      Text(
                        folderName!,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppColors.secondary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          if (selectionMode)
            _SelectionBadge(selected: selected)
          else ...[
            if (onFavoriteToggle != null)
              IconButton(
                icon: Icon(
                  document.isFavorite ? Icons.star_rounded : Icons.star_border_rounded,
                  color: document.isFavorite ? const Color(0xFFF59E0B) : AppColors.lightTextMuted,
                ),
                onPressed: onFavoriteToggle,
                visualDensity: VisualDensity.compact,
              ),
            if (onMoreTap != null)
              IconButton(
                icon: const Icon(Icons.more_vert_rounded),
                onPressed: onMoreTap,
                visualDensity: VisualDensity.compact,
              ),
          ],
        ],
      ),
    );
  }
}

class _Thumbnail extends StatelessWidget {
  const _Thumbnail({required this.path, required this.isDark});
  final String? path;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    if (path != null && path!.isNotEmpty) {
      final f = File(path!);
      if (f.existsSync()) {
        return Image.file(
          f,
          fit: BoxFit.cover,
          cacheWidth: 420,
          errorBuilder: (_, _, _) => _placeholder(),
        );
      }
    }
    return _placeholder();
  }

  Widget _placeholder() {
    return Container(
      color: isDark ? AppColors.darkSurfaceVariant : AppColors.lightSurfaceVariant,
      child: const Center(
        child: Icon(Icons.description_rounded, color: AppColors.primary, size: 30),
      ),
    );
  }
}

class _SelectionBadge extends StatelessWidget {
  const _SelectionBadge({required this.selected});
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        color: selected ? AppColors.primary : Colors.black.withValues(alpha: 0.35),
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 1.5),
      ),
      child: selected
          ? const Icon(Icons.check_rounded, size: 15, color: Colors.white)
          : null,
    );
  }
}
