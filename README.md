# ScanPocket

**Offline-first, ad-free, watermark-free mobile document scanner for Android & iOS.**

ScanPocket is built with **Flutter** (Dart) and open-source libraries to scan, enhance, annotate, OCR, organize, convert, encrypt, back up, and share documents completely locally — with **no ads**, **no mandatory account**, **no subscriptions**, **no watermarks**, and **no paid APIs**.

> Release builds do **not** request the Android `INTERNET` permission.

---

## Key Features

### Dashboard & Navigation
- Modern minimalist Material 3 UI (`#2563EB` primary, `#6366F1` secondary, `#F8FAFC` light / `#0F172A` dark, `#22C55E` success)
- Light, Dark, and System theme modes with haptic feedback
- Recent documents, favourites strip, folders strip, search across titles **and extracted OCR text**
- Grid & list view toggle, sorting by date, name, and file size
- Local storage usage card, recently deleted quick link, gallery import, and floating Scan button
- Bottom navigation: **Home**, **Files**, **Scan**, **Tools**, **Settings**
- Automatic recovery banner for interrupted multi-page scan sessions

### Camera Document Scanner
- Live camera preview with alignment guidelines (rule-of-thirds + corner brackets)
- Manual capture & **Auto-Capture** mode gated by real frame-to-frame stability (MAD) and Laplacian sharpness (blur detection)
- Flashlight cycling (Off / Torch / Auto) & zoom slider
- Multi-page scanning tray with live draft persistence
- Gallery multi-image importing
- Graceful permission denied / permanently denied handling with Settings recovery

### Real Computer Vision & Image Enhancement (Pure Dart in Background Isolates)
- Automatic document edge detection (Gaussian smoothing → Sobel gradient magnitude → background-contrast foreground mask → extremal quad corners + confidence score)
- Interactive 4-corner manual perspective adjustment with **Auto-Detect** reset and 90° rotate
- Genuine 3×3 projective **homography perspective warp** with inverse bilinear interpolation
- **9 enhancement filters**: Original, Auto, Magic Color, B&W (Bradley-Roth integral-image adaptive threshold), Grayscale, High Contrast (S-curve), Whiteboard (glare removal), Text Enhance, and No Shadow (flat-field illumination division)
- Manual **Brightness**, **Contrast**, **Saturation**, and **Sharpness** sliders
- Hold-to-compare original preview & non-destructive editing (original file always preserved)

### Document Editor
- Multi-page viewer with pinch-to-zoom and thumbnail strip
- Drag-and-drop page reordering, add page (camera/gallery), duplicate page, delete page
- Rotate (90°) and resize page resolution (Compact / Balanced / High / Original)
- Freehand drawing, highlighter, text annotation, handwritten signature placement
- **Permanent manual redaction** (solid black pixel-level blackout burned into exported PDFs/images)
- Undo / redo stack

### PDF & Scan Tools (11 Tools)
| Tool | Function |
| --- | --- |
| **Image to PDF** | Convert multiple images into one PDF with page size, orientation, margins, quality, compression & password options |
| **PDF to Image** | Render PDF pages to JPG images using native platform renderer (`PdfRenderer` / `PDFKit`) |
| **Merge PDF** | Combine multiple PDF files into one document |
| **Split PDF** | Extract selected page ranges (e.g., `1,3-4`) |
| **Compress PDF** | Reduce PDF file size (Balanced / Strong / Maximum) |
| **Organize PDF** | Drag-and-drop reorder or delete pages from existing PDFs |
| **Protect PDF** | Encrypt PDF locally with ISO 32000-1 RC4-128 standard password protection |
| **Sign PDF** | Place handwritten signatures onto PDFs |
| **Extract Text** | Offline OCR workflow with editable text, copy, TXT export, and searchable PDF output |
| **Scan ID Card** | Guided Front + Back capture/import composited onto one page at ISO/IEC 7810 ID-1 proportions |
| **Signatures** | Drawing pad and local library of reusable handwritten signatures |

Supports **A4, A3, A5, Letter, Legal, and Custom** page sizes with Portrait, Landscape, and Auto orientation, configurable margins, quality presets, and compression levels.

### Offline OCR
- **English (Latin)** & **Hindi (Devanagari)**: On-device offline recognition via `google_mlkit_text_recognition` (no paid cloud API)
- **Gujarati**: Ready for optional native Tesseract engine bridge (`com.scanpocket/tesseract_ocr`) + local `tessdata/guj.traineddata` model (clearly reports status in UI when model/bridge is not bundled — never fakes output)
- Copy, edit, save back to SQLite for full-text document search, export `.txt`, and generate searchable PDFs (with transparent embedded text layer)
- Honest recognition limitations shown in-app for cursive handwriting and unsupported scripts

### File Management, Security & Offline Backup
- Persistent **SQLite** database (`folders`, `documents`, `document_pages`, `signatures`, `scan_sessions`, `app_settings`)
- Folders CRUD with color coding, rename, move, copy, multi-select batch actions, favourites, soft delete, Trash restore, and permanent delete
- Export in **PDF, JPG, PNG, and TXT** with custom filename & destination folder picker
- Native OS share sheet (`share_plus`) supporting WhatsApp, Email, Bluetooth, cloud apps, etc.
- Optional **4-digit PIN App Lock** (salted SHA-256 hash stored in `flutter_secure_storage`) + **Fingerprint / Face ID** biometric unlock (`local_auth`)
- Lifecycle auto-lock when app is backgrounded
- Secure temporary file cleanup & full offline **`.zip` backup and restore** (with zip-slip path traversal protection)

---

## Project Structure

```text
lib/
  main.dart
  app.dart
  core/
    constants/app_constants.dart
    theme/app_colors.dart
    theme/app_theme.dart
    utils/formatters.dart
    utils/page_sizes.dart
  models/
    scan_models.dart
  providers/
    app_state_provider.dart
  services/
    database_service.dart
    storage_service.dart
    image_processing_service.dart
    pdf_service.dart
    pdf_security_service.dart
    ocr_service.dart
    security_service.dart
    export_service.dart
    backup_service.dart
    permission_service.dart
  screens/
    app_lock_screen.dart
    main_shell.dart
    home/home_screen.dart
    files/files_screen.dart
    files/trash_screen.dart
    scanner/scanner_screen.dart
    scanner/crop_adjust_screen.dart
    scanner/enhance_screen.dart
    editor/document_detail_screen.dart
    editor/document_editor_screen.dart
    editor/signature_pad_screen.dart
    editor/ocr_screen.dart
    tools/tools_screen.dart
    tools/id_card_scanner_screen.dart
    settings/settings_screen.dart
  widgets/
    document_card.dart
    empty_state.dart
    loading_overlay.dart
    pdf_export_sheet.dart
test/
  image_processing_test.dart
  pdf_and_security_test.dart
  database_and_widgets_test.dart
```

---

## Open-Source Dependencies & Licences

All core dependencies use permissive commercial-use licences (MIT / BSD / Apache-2.0):

| Package | Purpose | Licence |
| --- | --- | --- |
| `provider` | Reactive state management | MIT |
| `sqflite` | Local SQLite database | BSD-2-Clause |
| `path_provider`, `path` | Local filesystem paths | BSD-3-Clause |
| `image` | Pure-Dart image processing & CV engine | Apache-2.0 |
| `pdf` | Pure-Dart PDF generation | Apache-2.0 |
| `printing` | Native PDF rendering (`PdfRenderer`/`PDFKit`) | Apache-2.0 |
| `camera` | CameraX / AVFoundation preview & capture | BSD-3-Clause |
| `image_picker` | Multi-image gallery import | Apache-2.0 |
| `file_picker` | PDF/ZIP import & Save As destination picker | MIT |
| `share_plus` | Native OS share sheet | BSD-3-Clause |
| `permission_handler` | Runtime permission requests | MIT |
| `local_auth` | Fingerprint / Face ID authentication | BSD-3-Clause |
| `flutter_secure_storage` | Encrypted storage for PIN hash & salt | BSD-3-Clause |
| `crypto` | SHA-256 PIN hashing, MD5 for PDF security | BSD-3-Clause |
| `archive` | Offline ZIP backup & restore | Apache-2.0 |
| `uuid`, `intl` | IDs and date/size formatting | MIT / BSD-3-Clause |
| `google_mlkit_text_recognition` | On-device Latin/Devanagari OCR wrapper | Apache-2.0 (ML Kit binary terms apply) |

---

## Build & Installation Instructions

### Prerequisites
- Flutter 3.47+ (built & tested on **Flutter 3.50.0 / Dart 3.14.0**)
- Java 17+ (tested on OpenJDK 21)
- Android SDK (API 23 minSdk, API 34–36 compileSdk)
- For iOS builds: macOS with Xcode 15+ and CocoaPods

### Run Locally
```bash
flutter pub get
flutter analyze
flutter test
flutter run
```

### Build Debug Android APK
```bash
flutter build apk --debug
```
Output: `build/app/outputs/flutter-apk/app-debug.apk`

### Build Release Android APK / App Bundle
1. Generate a signing keystore:
   ```bash
   keytool -genkey -v -keystore ~/scanpocket-release.jks -keyalg RSA -keysize 2048 -validity 10000 -alias scanpocket
   ```
2. Configure `android/key.properties` and update `signingConfigs.release` in `android/app/build.gradle.kts`.
3. Build:
   ```bash
   flutter build apk --release --split-per-abi
   # or for Google Play:
   flutter build appbundle --release
   ```

### Build iOS Release (macOS)
```bash
cd ios && pod install && cd ..
flutter build ipa --release
```

---

## Honest Limitations & Notes

1. **Gujarati OCR**: Google ML Kit v2 bundles Latin (English) and Devanagari (Hindi) offline scripts, but does not include Gujarati. To keep the APK lightweight and NDK-free, ScanPocket implements a clean `com.scanpocket/tesseract_ocr` bridge that checks for `tessdata/guj.traineddata` and transparently informs users if the optional native Tesseract library is not linked in the build.
2. **Searchable PDF Font Layer**: The invisible embedded OCR layer currently uses PDF standard Helvetica (Latin-1 safe) so no large Unicode TTF font assets are required. Devanagari/Gujarati extracted text is fully stored in SQLite for in-app search and exported verbatim as UTF-8 `.txt`.
3. **PDF Merge / Split / Compress / Organize**: Uses native rasterization (`printing`) + `pdf` rebuilding for zero commercial-license dependencies and reliable cross-platform output. Very complex interactive PDF forms or vector annotations are flattened during manipulation.
4. **Hardware Testing**: Live camera preview, ML Kit OCR inference, biometric hardware prompts, and Android/iOS native share intents require testing on a physical device or emulator with camera/biometrics configured. Unit, SQLite, CV, PDF, encryption, backup, and widget smoke tests run automatically via `flutter test`.
5. **Security Note**: PDF password protection uses ISO 32000-1 RC4 128-bit encryption (V=2, R=3) for broad viewer compatibility offline.

---

## Licence

Source code provided for production use and customization. See individual package licences under **Settings → Open-source licences**.
