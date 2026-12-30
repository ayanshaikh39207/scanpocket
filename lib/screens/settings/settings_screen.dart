import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_constants.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/page_sizes.dart';
import '../../models/scan_models.dart';
import '../../providers/app_state_provider.dart';
import '../../widgets/loading_overlay.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _busy = false;
  String _busyMsg = '';
  bool _bioAvailable = false;

  @override
  void initState() {
    super.initState();
    context.read<AppStateProvider>().security.isBiometricAvailable().then((v) {
      if (mounted) setState(() => _bioAvailable = v);
    });
  }

  Future<void> _setupPin() async {
    final ctrl = TextEditingController();
    final pin = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Set 4-Digit App Lock PIN'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          obscureText: true,
          maxLength: 4,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(hintText: 'Enter 4 digits'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              final v = ctrl.text.trim();
              if (v.length == 4 && int.tryParse(v) != null) {
                Navigator.pop(context, v);
              }
            },
            child: const Text('Enable'),
          ),
        ],
      ),
    );
    if (pin != null && mounted) {
      await context.read<AppStateProvider>().enablePinLock(pin);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('App Lock PIN enabled (salted SHA-256 in secure storage).')),
        );
      }
    }
  }

  Future<void> _createBackup() async {
    final state = context.read<AppStateProvider>();
    setState(() {
      _busy = true;
      _busyMsg = 'Creating offline ZIP backup…';
    });
    try {
      final path = await state.createBackupZip();
      await state.exporter.shareFiles([path], subject: 'ScanPocket Local Backup');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Offline backup created and ready to save.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Backup failed: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreBackup() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['zip'],
      dialogTitle: 'Select ScanPocket Backup (.zip)',
    );
    if (files.isEmpty || !mounted) return;
    final state = context.read<AppStateProvider>();
    setState(() {
      _busy = true;
      _busyMsg = 'Restoring vault from backup…';
    });
    try {
      final f = files.first;
      final bytes = await f.readAsBytes();
      final count = await state.restoreBackupZip(bytes);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Restored $count file(s) from backup.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Restore failed: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppStateProvider>();
    final s = state.settings;
    final stats = state.storageStats;

    return Stack(
      children: [
        Scaffold(
          appBar: AppBar(title: const Text('Settings')),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
            children: [
              _sectionHeader('Appearance'),
              Card(
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.palette_outlined, color: AppColors.primary),
                      title: const Text('Theme'),
                      trailing: DropdownButton<AppThemeMode>(
                        value: s.themeMode,
                        underline: const SizedBox.shrink(),
                        items: AppThemeMode.values
                            .map((m) => DropdownMenuItem(value: m, child: Text(m.label)))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) state.updateSettings(s.copyWith(themeMode: v));
                        },
                      ),
                    ),
                    const Divider(height: 1),
                    SwitchListTile(
                      secondary: const Icon(Icons.vibration_rounded, color: AppColors.secondary),
                      title: const Text('Haptic feedback'),
                      value: s.soundOrHaptics,
                      onChanged: (v) => state.updateSettings(s.copyWith(soundOrHaptics: v)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              _sectionHeader('Scanner & PDF Defaults'),
              Card(
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.high_quality_rounded, color: AppColors.primary),
                      title: const Text('Default scan quality'),
                      trailing: DropdownButton<PdfQualityPreset>(
                        value: s.defaultScanQuality,
                        underline: const SizedBox.shrink(),
                        items: PdfQualityPreset.values
                            .map((q) => DropdownMenuItem(value: q, child: Text(q.label)))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) state.updateSettings(s.copyWith(defaultScanQuality: v));
                        },
                      ),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.straighten_rounded, color: AppColors.primary),
                      title: const Text('Default PDF page size'),
                      trailing: DropdownButton<PdfPageSizePreset>(
                        value: s.defaultPdfSize,
                        underline: const SizedBox.shrink(),
                        items: PdfPageSizePreset.values
                            .where((p) => p != PdfPageSizePreset.custom)
                            .map((p) => DropdownMenuItem(value: p, child: Text(p.label)))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) state.updateSettings(s.copyWith(defaultPdfSize: v));
                        },
                      ),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.translate_rounded, color: AppColors.secondary),
                      title: const Text('Default OCR language'),
                      subtitle: Text(s.defaultOcrLanguage.label),
                      trailing: DropdownButton<OcrLanguage>(
                        value: s.defaultOcrLanguage,
                        underline: const SizedBox.shrink(),
                        items: OcrLanguage.values
                            .map((l) => DropdownMenuItem(value: l, child: Text(l.label)))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) state.updateSettings(s.copyWith(defaultOcrLanguage: v));
                        },
                      ),
                    ),
                    const Divider(height: 1),
                    SwitchListTile(
                      secondary: const Icon(Icons.auto_fix_high_rounded, color: AppColors.primary),
                      title: const Text('Automatic enhancement'),
                      subtitle: const Text('Apply Magic Color after capture'),
                      value: s.autoEnhance,
                      onChanged: (v) => state.updateSettings(s.copyWith(autoEnhance: v)),
                    ),
                    const Divider(height: 1),
                    SwitchListTile(
                      secondary: const Icon(Icons.crop_free_rounded, color: AppColors.primary),
                      title: const Text('Auto edge crop'),
                      value: s.autoCropEnabled,
                      onChanged: (v) => state.updateSettings(s.copyWith(autoCropEnabled: v)),
                    ),
                    const Divider(height: 1),
                    SwitchListTile(
                      secondary: const Icon(Icons.camera_enhance_outlined, color: AppColors.primary),
                      title: const Text('Auto-capture when stable'),
                      value: s.autoCaptureEnabled,
                      onChanged: (v) => state.updateSettings(s.copyWith(autoCaptureEnabled: v)),
                    ),
                    const Divider(height: 1),
                    SwitchListTile(
                      secondary: const Icon(Icons.grid_on_rounded, color: AppColors.primary),
                      title: const Text('Camera alignment grid'),
                      value: s.showGridOverlay,
                      onChanged: (v) => state.updateSettings(s.copyWith(showGridOverlay: v)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              _sectionHeader('Privacy & Security'),
              Card(
                child: Column(
                  children: [
                    SwitchListTile(
                      secondary: const Icon(Icons.lock_outline_rounded, color: AppColors.success),
                      title: const Text('App Lock (4-digit PIN)'),
                      subtitle: const Text('Stored as salted SHA-256 hash locally'),
                      value: s.appLockEnabled,
                      onChanged: (v) async {
                        if (v) {
                          await _setupPin();
                        } else {
                          await state.disablePinLock();
                        }
                      },
                    ),
                    if (s.appLockEnabled) ...[
                      const Divider(height: 1),
                      SwitchListTile(
                        secondary: const Icon(Icons.fingerprint_rounded, color: AppColors.primary),
                        title: const Text('Unlock with fingerprint / face'),
                        subtitle: Text(
                          _bioAvailable
                              ? 'Biometric hardware ready'
                              : 'Biometrics not available on this device',
                        ),
                        value: s.biometricEnabled,
                        onChanged: _bioAvailable
                            ? (v) => state.updateSettings(s.copyWith(biometricEnabled: v))
                            : null,
                      ),
                    ],
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.privacy_tip_outlined, color: AppColors.primary),
                      title: const Text('Privacy Policy'),
                      subtitle: const Text('100% offline • No ads • No tracking'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => showDialog(
                        context: context,
                        builder: (_) => AlertDialog(
                          title: const Text('Privacy Policy'),
                          content: const SingleChildScrollView(
                            child: Text(AppConstants.privacyPolicy),
                          ),
                          actions: [
                            FilledButton(
                              onPressed: () => Navigator.pop(context),
                              child: const Text('Close'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              _sectionHeader('Storage & Offline Backup'),
              Card(
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.storage_rounded, color: AppColors.primary),
                      title: const Text('Local vault usage'),
                      subtitle: Text(
                        '${Formatters.fileSize(stats.documentsBytes)} documents • '
                        '${Formatters.fileSize(stats.tempBytes)} temporary cache',
                      ),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.cleaning_services_outlined, color: AppColors.warning),
                      title: const Text('Clear temporary files'),
                      subtitle: const Text('Deletes cached exports & working images safely'),
                      onTap: () async {
                        final freed = await state.clearTempCache();
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Cleared ${Formatters.fileSize(freed)} of temp files.'),
                            ),
                          );
                        }
                      },
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.backup_outlined, color: AppColors.primary),
                      title: const Text('Backup vault to ZIP'),
                      subtitle: Text(
                        s.lastBackupAt == null
                            ? 'Create a local portable backup'
                            : 'Last backup: ${Formatters.dateTime(s.lastBackupAt!)}',
                      ),
                      onTap: _createBackup,
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.restore_page_outlined, color: AppColors.secondary),
                      title: const Text('Restore from ZIP backup'),
                      onTap: _restoreBackup,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              _sectionHeader('About'),
              Card(
                child: Column(
                  children: [
                    const ListTile(
                      leading: Icon(Icons.info_outline_rounded, color: AppColors.primary),
                      title: Text('ScanPocket'),
                      subtitle: Text(
                        'Version ${AppConstants.appVersion} (build ${AppConstants.appBuild})\n'
                        'Ad-free • Watermark-free • Offline-first',
                      ),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.gavel_rounded, color: Colors.grey),
                      title: const Text('Open-source licences'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => showLicensePage(
                        context: context,
                        applicationName: AppConstants.appName,
                        applicationVersion: AppConstants.appVersion,
                      ),
                    ),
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

  Widget _sectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        title.toUpperCase(),
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.7,
          color: AppColors.primary,
        ),
      ),
    );
  }
}
