import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../models/scan_models.dart';
import '../../providers/app_state_provider.dart';
import '../../widgets/loading_overlay.dart';

/// On-device offline OCR screen supporting English, Hindi, and Gujarati status,
/// with editing, copy, TXT export, and searchable PDF generation.
class OcrScreen extends StatefulWidget {
  const OcrScreen({super.key, this.page, this.document, this.pages});

  final DocumentPageModel? page;
  final DocumentModel? document;
  final List<DocumentPageModel>? pages;

  @override
  State<OcrScreen> createState() => _OcrScreenState();
}

class _OcrScreenState extends State<OcrScreen> {
  final TextEditingController _textCtrl = TextEditingController();
  late OcrLanguage _language;
  bool _running = false;
  String _statusMsg = '';
  String? _engineInfo;
  String? _warning;

  @override
  void initState() {
    super.initState();
    _language = context.read<AppStateProvider>().settings.defaultOcrLanguage;
    _textCtrl.text = widget.page?.ocrText ?? widget.document?.ocrText ?? '';
  }

  @override
  void dispose() {
    _textCtrl.dispose();
    super.dispose();
  }

  Future<void> _runOcr() async {
    final state = context.read<AppStateProvider>();
    setState(() {
      _running = true;
      _statusMsg = 'Running offline ${_language.label} OCR…';
      _warning = null;
    });

    try {
      if (widget.page != null) {
        final res = await state.ocr.recognizeImage(
          imagePath: widget.page!.processedPath,
          language: _language,
        );
        if (!mounted) return;
        setState(() {
          _engineInfo = res.engineName;
          _warning = res.warning;
          if (res.available && res.text.isNotEmpty) {
            _textCtrl.text = res.text;
          }
        });
        if (res.available) {
          await state.updatePageOcrText(widget.page!, res.text);
        }
      } else if (widget.pages != null && widget.pages!.isNotEmpty) {
        final res = await state.ocr.recognizeMultipleImages(
          imagePaths: widget.pages!.map((p) => p.processedPath).toList(),
          language: _language,
          onProgress: (cur, total) {
            if (mounted) {
              setState(() => _statusMsg = 'Scanning page $cur of $total…');
            }
          },
        );
        if (!mounted) return;
        setState(() {
          _engineInfo = res.engineName;
          _warning = res.warning;
          if (res.available) {
            _textCtrl.text = res.text;
          }
        });
        if (res.available && widget.pages!.isNotEmpty) {
          await state.updatePageOcrText(widget.pages!.first, res.text);
        }
      }
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  Future<void> _saveEdits() async {
    final state = context.read<AppStateProvider>();
    if (widget.page != null) {
      await state.updatePageOcrText(widget.page!, _textCtrl.text);
    } else if (widget.pages != null && widget.pages!.isNotEmpty) {
      await state.updatePageOcrText(widget.pages!.first, _textCtrl.text);
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Extracted text saved locally to document.')),
      );
    }
  }

  Future<void> _exportTxt() async {
    final state = context.read<AppStateProvider>();
    final title = Formatters.sanitizeFileName(widget.document?.title ?? 'OCR_Extract');
    final bytes = Uint8List.fromList(utf8.encode(_textCtrl.text));
    await state.exporter.saveBytesAndOptionallyShare(
      bytes: bytes,
      fileName: '$title.txt',
      mimeType: 'text/plain',
      pickLocation: true,
      share: false,
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Exported $title.txt')),
      );
    }
  }

  Future<void> _exportSearchablePdf() async {
    final state = context.read<AppStateProvider>();
    final targetPages = widget.pages ?? (widget.page != null ? [widget.page!] : <DocumentPageModel>[]);
    if (targetPages.isEmpty) return;
    setState(() {
      _running = true;
      _statusMsg = 'Generating searchable PDF…';
    });
    try {
      await _saveEdits();
      final title = Formatters.sanitizeFileName(widget.document?.title ?? 'Searchable_Scan');
      final pdfBytes = await state.pdf.buildPdfFromImages(
        imagePaths: targetPages.map((p) => p.processedPath).toList(),
        ocrTexts: List.generate(
          targetPages.length,
          (i) => i == 0 ? _textCtrl.text : targetPages[i].ocrText,
        ),
        options: PdfExportOptions(
          fileName: title,
          pageSize: widget.document?.defaultPageSize ?? state.settings.defaultPdfSize,
          quality: state.settings.defaultScanQuality,
          searchableOcr: true,
        ),
      );
      await state.exporter.saveBytesAndOptionallyShare(
        bytes: pdfBytes,
        fileName: '${title}_searchable.pdf',
        mimeType: 'application/pdf',
        share: true,
      );
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Stack(
      children: [
        Scaffold(
          appBar: AppBar(
            title: const Text('Extract Text (Offline OCR)'),
            actions: [
              IconButton(
                tooltip: 'Copy text',
                icon: const Icon(Icons.copy_rounded),
                onPressed: _textCtrl.text.isEmpty
                    ? null
                    : () async {
                        await Clipboard.setData(ClipboardData(text: _textCtrl.text));
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Copied extracted text.')),
                          );
                        }
                      },
              ),
              IconButton(
                tooltip: 'Save text edits',
                icon: const Icon(Icons.save_outlined),
                onPressed: _saveEdits,
              ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              // Language selector
              const Text('Recognition Language', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: OcrLanguage.values.map((lang) {
                  return ChoiceChip(
                    label: Text(lang.label),
                    selected: _language == lang,
                    onSelected: (_) => setState(() => _language = lang),
                  );
                }).toList(),
              ),
              const SizedBox(height: 8),
              Text(
                _language.note,
                style: TextStyle(
                  fontSize: 12,
                  color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary,
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _runOcr,
                icon: const Icon(Icons.text_snippet_rounded, size: 19),
                label: Text('Extract ${_language.label} Text Offline'),
              ),
              if (_warning != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.warning.withValues(alpha: 0.13),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.warning.withValues(alpha: 0.4)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_engineInfo != null)
                        Text(
                          _engineInfo!,
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                        ),
                      const SizedBox(height: 4),
                      Text(_warning!, style: const TextStyle(fontSize: 12)),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
              TextField(
                controller: _textCtrl,
                maxLines: 14,
                minLines: 8,
                decoration: const InputDecoration(
                  hintText: 'Extracted text will appear here. You can edit it freely before copying or exporting.',
                  alignLabelWithHint: true,
                ),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: isDark ? AppColors.darkSurface : AppColors.lightSurfaceVariant,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.info_outline_rounded, size: 18, color: AppColors.primary),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Note: On-device OCR performs best on sharp, well-lit printed documents. '
                        'Cursive handwriting, stylized fonts, and unsupported scripts may have lower accuracy.',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _textCtrl.text.trim().isEmpty ? null : _exportTxt,
                      icon: const Icon(Icons.description_outlined, size: 18),
                      label: const Text('Export TXT'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _exportSearchablePdf,
                      icon: const Icon(Icons.picture_as_pdf_rounded, size: 18),
                      label: const Text('Searchable PDF'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        LoadingOverlay(visible: _running, message: _statusMsg),
      ],
    );
  }
}
