import 'dart:io';
import 'package:permission_handler/permission_handler.dart';

class PermissionCheckResult {
  final bool granted;
  final bool permanentlyDenied;
  final String message;

  const PermissionCheckResult({
    required this.granted,
    this.permanentlyDenied = false,
    this.message = '',
  });
}

/// Requests only minimal permissions needed for scanning and gallery import,
/// with graceful handling when denied or permanently denied.
class PermissionService {
  Future<PermissionCheckResult> requestCamera() async {
    if (!Platform.isAndroid && !Platform.isIOS) {
      return const PermissionCheckResult(granted: true);
    }
    final status = await Permission.camera.request();
    if (status.isGranted || status.isLimited) {
      return const PermissionCheckResult(granted: true);
    }
    if (status.isPermanentlyDenied) {
      return const PermissionCheckResult(
        granted: false,
        permanentlyDenied: true,
        message: 'Camera access is permanently denied. Enable it in Settings to scan documents.',
      );
    }
    return const PermissionCheckResult(
      granted: false,
      message: 'Camera permission is needed to scan documents. You can also import from Gallery.',
    );
  }

  Future<PermissionCheckResult> requestGallery() async {
    if (!Platform.isAndroid && !Platform.isIOS) {
      return const PermissionCheckResult(granted: true);
    }
    final permission = Platform.isIOS ? Permission.photos : Permission.photos;
    var status = await permission.request();
    if (!status.isGranted && !status.isLimited && Platform.isAndroid) {
      // Fallback for Android 12 and below.
      final storage = await Permission.storage.request();
      status = storage;
    }
    if (status.isGranted || status.isLimited) {
      return const PermissionCheckResult(granted: true);
    }
    if (status.isPermanentlyDenied) {
      return const PermissionCheckResult(
        granted: false,
        permanentlyDenied: true,
        message: 'Photo library access is disabled in system settings.',
      );
    }
    return const PermissionCheckResult(
      granted: false,
      message: 'Permission to access photos was denied.',
    );
  }

  Future<void> openSettings() async {
    await openAppSettings();
  }
}
