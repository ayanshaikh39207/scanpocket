import 'package:flutter/material.dart';
import '../core/utils/page_sizes.dart';
import '../models/scan_models.dart';

class ExportSheetResult {
  final ExportFormat format;
  final PdfExportOptions pdfOptions;
  final bool pickDestination;
  final bool shareImmediately;

  const ExportSheetResult({
    required this.format,
    required this.pdfOptions,
    required this.pickDestination,
    required this.shareImmediately,
  });
}

/// Modal bottom sheet allowing users to configure filename, format (PDF/JPG/PNG/TXT),
/// page size (A4/A3/A5/Letter/Legal/Custom), orientation, margins, quality,
/// compression, optional OCR searchable layer, and optional PDF password protection.
class PdfExportSheet extends StatefulWidget {
  const PdfExportSheet({
    super.key,
    required this.defaultFileName,
    required this.defaultPageSize,
    required this.defaultQuality,
    this.hasOcrText = false,
  });

  final String defaultFileName;
  final PdfPageSizePreset defaultPageSize;
  final PdfQualityPreset defaultQuality;
  final bool hasOcrText;

  static Future<ExportSheetResult?> show(
    BuildContext context, {
    required String defaultFileName,
    required PdfPageSizePreset defaultPageSize,
    required PdfQualityPreset defaultQuality,
    bool hasOcrText = false,
  }) {
    return showModalBottomSheet<ExportSheetResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => PdfExportSheet(
        defaultFileName: defaultFileName,
        defaultPageSize: defaultPageSize,
        defaultQuality: defaultQuality,
        hasOcrText: hasOcrText,
      ),
    );
  }

  @override
  State<PdfExportSheet> createState() => _PdfExportSheetState();
}

class _PdfExportSheetState extends State<PdfExportSheet> {
  late final TextEditingController _nameCtrl;
  final TextEditingController _passwordCtrl = TextEditingController();
  final TextEditingController _customWCtrl = TextEditingController(text: '210');
  final TextEditingController _customHCtrl = TextEditingController(text: '297');

  ExportFormat _format = ExportFormat.pdf;
  late PdfPageSizePreset _pageSize;
  PdfPageOrientation _orientation = PdfPageOrientation.auto;
  late PdfQualityPreset _quality;
  PdfCompressionLevel _compression = PdfCompressionLevel.balanced;
  double _marginMm = 8;
  bool _searchableOcr = false;
  bool _protectPdf = false;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.defaultFileName);
    _pageSize = widget.defaultPageSize;
    _quality = widget.defaultQuality;
    _searchableOcr = widget.hasOcrText;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _passwordCtrl.dispose();
    _customWCtrl.dispose();
    _customHCtrl.dispose();
    super.dispose();
  }

  void _submit({required bool pickDestination, required bool share}) {
    final options = PdfExportOptions(
      fileName: _nameCtrl.text.trim().isEmpty
          ? widget.defaultFileName
          : _nameCtrl.text.trim(),
      pageSize: _pageSize,
      customWidthMm: double.tryParse(_customWCtrl.text.trim()) ?? 210,
      customHeightMm: double.tryParse(_customHCtrl.text.trim()) ?? 297,
      orientation: _orientation,
      marginMm: _marginMm,
      quality: _quality,
      compression: _compression,
      searchableOcr: _searchableOcr,
      userPassword: _protectPdf ? _passwordCtrl.text.trim() : null,
      ownerPassword: _protectPdf ? _passwordCtrl.text.trim() : null,
    );
    Navigator.pop(
      context,
      ExportSheetResult(
        format: _format,
        pdfOptions: options,
        pickDestination: pickDestination,
        shareImmediately: share,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + bottomInset),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Export & Share (No Watermarks)',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(
                labelText: 'File name',
                prefixIcon: Icon(Icons.edit_document),
              ),
            ),
            const SizedBox(height: 14),
            const Text('Format', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: ExportFormat.values.map((f) {
                return ChoiceChip(
                  label: Text(f.label),
                  selected: _format == f,
                  onSelected: (_) => setState(() => _format = f),
                );
              }).toList(),
            ),
            if (_format == ExportFormat.pdf) ...[
              const SizedBox(height: 14),
              const Text('Page Size', style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: PdfPageSizePreset.values.map((s) {
                  return ChoiceChip(
                    label: Text(s.label),
                    selected: _pageSize == s,
                    onSelected: (_) => setState(() => _pageSize = s),
                  );
                }).toList(),
              ),
              if (_pageSize == PdfPageSizePreset.custom) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _customWCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Width (mm)'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: _customHCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Height (mm)'),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<PdfPageOrientation>(
                      initialValue: _orientation,
                      decoration: const InputDecoration(labelText: 'Orientation'),
                      items: PdfPageOrientation.values
                          .map((o) => DropdownMenuItem(value: o, child: Text(o.label)))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setState(() => _orientation = v);
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: DropdownButtonFormField<PdfQualityPreset>(
                      initialValue: _quality,
                      decoration: const InputDecoration(labelText: 'Quality'),
                      items: PdfQualityPreset.values
                          .map((q) => DropdownMenuItem(value: q, child: Text(q.label)))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setState(() => _quality = v);
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              DropdownButtonFormField<PdfCompressionLevel>(
                initialValue: _compression,
                decoration: const InputDecoration(labelText: 'Compression'),
                items: PdfCompressionLevel.values
                    .map((c) => DropdownMenuItem(value: c, child: Text(c.label)))
                    .toList(),
                onChanged: (v) {
                  if (v != null) setState(() => _compression = v);
                },
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Text('Margins: ${_marginMm.round()} mm',
                      style: const TextStyle(fontWeight: FontWeight.w500)),
                  Expanded(
                    child: Slider(
                      value: _marginMm,
                      min: 0,
                      max: 25,
                      divisions: 25,
                      onChanged: (v) => setState(() => _marginMm = v),
                    ),
                  ),
                ],
              ),
              if (widget.hasOcrText)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Searchable PDF (embed OCR text)'),
                  value: _searchableOcr,
                  onChanged: (v) => setState(() => _searchableOcr = v),
                ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Password protect PDF'),
                value: _protectPdf,
                onChanged: (v) => setState(() => _protectPdf = v),
              ),
              if (_protectPdf)
                TextField(
                  controller: _passwordCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'PDF Password (RC4-128)',
                    prefixIcon: Icon(Icons.lock_outline_rounded),
                  ),
                ),
            ] else if (_format == ExportFormat.jpg || _format == ExportFormat.png) ...[
              const SizedBox(height: 14),
              DropdownButtonFormField<PdfQualityPreset>(
                initialValue: _quality,
                decoration: const InputDecoration(labelText: 'Image Quality'),
                items: PdfQualityPreset.values
                    .map((q) => DropdownMenuItem(value: q, child: Text(q.label)))
                    .toList(),
                onChanged: (v) {
                  if (v != null) setState(() => _quality = v);
                },
              ),
            ],
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _submit(pickDestination: true, share: false),
                    icon: const Icon(Icons.save_alt_rounded, size: 19),
                    label: const Text('Save As'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => _submit(pickDestination: false, share: true),
                    icon: const Icon(Icons.share_rounded, size: 19),
                    label: const Text('Share'),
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
