/// Application-wide constants and privacy policy text.
class AppConstants {
  AppConstants._();

  static const String appName = 'ScanPocket';
  static const String appVersion = '1.0.0';
  static const String appBuild = '1';
  static const String dbName = 'scanpocket.db';
  static const int dbVersion = 1;

  static const int maxThumbWidth = 420;
  static const int analysisDimension = 256;
  static const double blurThreshold = 110.0;
  static const double stabilityMadThreshold = 10.5;
  static const int stableFramesRequired = 3;

  static const String tessdataFolderName = 'tessdata';
  static const String privacyPolicy = '''
ScanPocket Privacy Policy

1. 100% Offline & Local-First
All scanned images, enhanced pages, PDFs, signatures, folders, and extracted OCR text are stored strictly on your device inside ScanPocket's local app storage and SQLite database.

2. Zero Tracking & Zero Ads
ScanPocket contains no advertising SDKs, no analytics trackers, no telemetry, and no background data collection. Release builds do not even request the Android INTERNET permission.

3. No Mandatory Accounts
You never need to register, sign in, or connect a cloud service. There are no watermarks, no scan limits, and no subscriptions.

4. Minimal Permissions
• Camera — Only used while actively scanning documents.
• Photos / Storage — Only used when you import images/PDFs or export files.
• Biometrics — Only used when you enable optional App Lock.

5. Temporary Files & Security
Temporary working images are cleaned automatically after export or via Settings → Storage Management. Password-protected PDFs are encrypted locally using standard PDF security (RC4 128-bit). App Lock PINs are stored as salted SHA-256 hashes inside platform secure storage (Android Keystore / iOS Keychain).

6. Explicit Sharing Only
Documents only leave your device when you explicitly choose Export, Backup, or Share.
''';
}
