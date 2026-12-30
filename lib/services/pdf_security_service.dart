import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';

/// Pure-Dart ISO 32000-1 §7.6 Standard Security Handler (RC4 128-bit, V=2, R=3)
/// for generating genuinely password-protected PDF files offline.
///
/// Encrypts PDF strings and streams across an existing unencrypted PDF byte stream
/// and injects the `/Encrypt` dictionary and `/ID` array into the trailer so
/// Adobe Reader, Chrome, macOS Preview, and Android PDF viewers prompt for password.
class PdfSecurityService {
  const PdfSecurityService();

  // ISO 32000-1 Table 3.1 padding string (32 bytes).
  static final Uint8List _padding = Uint8List.fromList([
    0x28, 0xBF, 0x4E, 0x5E, 0x4E, 0x75, 0x8A, 0x41,
    0x64, 0x00, 0x4E, 0x56, 0xFF, 0xFA, 0x01, 0x08,
    0x2E, 0x2E, 0x00, 0xB6, 0xD0, 0x68, 0x3E, 0x80,
    0x2F, 0x0C, 0xA9, 0xFE, 0x64, 0x53, 0x69, 0x7A,
  ]);

  /// Encrypts a standard uncompressed/flate classic-xref PDF byte buffer
  /// produced by package:pdf using RC4-128 with [userPassword] and optional [ownerPassword].
  Uint8List encryptPdf({
    required Uint8List pdfBytes,
    required String userPassword,
    String? ownerPassword,
    int permissions = -4, // Allow print/copy/etc. (-4 = 0xFFFFFFFC in signed 32-bit)
  }) {
    if (userPassword.isEmpty && (ownerPassword == null || ownerPassword.isEmpty)) {
      return pdfBytes;
    }

    final effectiveOwner = (ownerPassword == null || ownerPassword.isEmpty)
        ? userPassword
        : ownerPassword;

    final docId = _generateDocId();
    final oValue = _computeOValue(effectiveOwner, userPassword);
    final fileKey = _computeFileEncryptionKey(
      userPassword: userPassword,
      oValue: oValue,
      permissions: permissions,
      docId: docId,
    );
    final uValue = _computeUValue(fileKey: fileKey, docId: docId);

    // Parse all indirect objects ("N G obj ... endobj") from classic PDF output.
    final raw = latin1.decode(pdfBytes);
    final objects = _parseObjects(pdfBytes, raw);
    if (objects.isEmpty) {
      throw const FormatException('Could not parse PDF object structure for encryption.');
    }

    final rootMatch = RegExp(r'/Root\s+(\d+\s+\d+\s+R)').firstMatch(raw);
    if (rootMatch == null) {
      throw const FormatException('PDF missing /Root catalog entry.');
    }
    final rootRef = rootMatch.group(1)!;
    final infoMatch = RegExp(r'/Info\s+(\d+\s+\d+\s+R)').firstMatch(raw);
    final infoRef = infoMatch?.group(1);

    final maxObjNum = objects.map((o) => o.num).reduce(max);
    final encryptObjNum = maxObjNum + 1;

    final out = BytesBuilder(copy: false);
    out.add(latin1.encode('%PDF-1.4\n%\xE2\xE3\xCF\xD3\n'));

    final offsets = <int, int>{};

    for (final obj in objects) {
      offsets[obj.num] = out.length;
      final objKey = _computeObjectKey(fileKey, obj.num, obj.gen);
      out.add(latin1.encode('${obj.num} ${obj.gen} obj\n'));
      final encryptedBody = _encryptObjectBody(obj.bodyBytes, objKey);
      out.add(encryptedBody);
      out.add(latin1.encode('\nendobj\n'));
    }

    // Write /Encrypt dictionary object (must remain unencrypted).
    offsets[encryptObjNum] = out.length;
    final encryptDict = '<< '
        '/Filter /Standard '
        '/V 2 '
        '/R 3 '
        '/Length 128 '
        '/P $permissions '
        '/O <${_toHex(oValue)}> '
        '/U <${_toHex(uValue)}> '
        '>>';
    out.add(latin1.encode('$encryptObjNum 0 obj\n$encryptDict\nendobj\n'));

    final xrefOffset = out.length;
    final totalSize = encryptObjNum + 1;
    out.add(latin1.encode('xref\n0 $totalSize\n'));
    out.add(latin1.encode('0000000000 65535 f \n'));
    for (var i = 1; i < totalSize; i++) {
      final off = offsets[i];
      if (off == null) {
        out.add(latin1.encode('0000000000 65535 f \n'));
      } else {
        out.add(latin1.encode('${off.toString().padLeft(10, '0')} 00000 n \n'));
      }
    }

    final idHex = _toHex(docId);
    final trailer = StringBuffer()
      ..writeln('trailer')
      ..writeln('<<')
      ..writeln('/Size $totalSize')
      ..writeln('/Root $rootRef');
    if (infoRef != null) {
      trailer.writeln('/Info $infoRef');
    }
    trailer
      ..writeln('/Encrypt $encryptObjNum 0 R')
      ..writeln('/ID [<$idHex> <$idHex>]')
      ..writeln('>>')
      ..writeln('startxref')
      ..writeln('$xrefOffset')
      ..writeln('%%EOF');

    out.add(latin1.encode(trailer.toString()));
    return out.toBytes();
  }

  /// Exposed helper for unit testing RC4 round-trip and key derivation.
  static Uint8List rc4(Uint8List key, Uint8List data) {
    final s = List<int>.generate(256, (i) => i);
    var j = 0;
    for (var i = 0; i < 256; i++) {
      j = (j + s[i] + key[i % key.length]) & 0xFF;
      final tmp = s[i];
      s[i] = s[j];
      s[j] = tmp;
    }
    final out = Uint8List(data.length);
    var i = 0;
    j = 0;
    for (var k = 0; k < data.length; k++) {
      i = (i + 1) & 0xFF;
      j = (j + s[i]) & 0xFF;
      final tmp = s[i];
      s[i] = s[j];
      s[j] = tmp;
      out[k] = data[k] ^ s[(s[i] + s[j]) & 0xFF];
    }
    return out;
  }

  static Uint8List _padPassword(String password) {
    final raw = latin1.encode(password);
    final out = Uint8List(32);
    final copyLen = min(raw.length, 32);
    out.setRange(0, copyLen, raw);
    if (copyLen < 32) {
      out.setRange(copyLen, 32, _padding.sublist(0, 32 - copyLen));
    }
    return out;
  }

  static Uint8List _md5(List<int> input) => Uint8List.fromList(md5.convert(input).bytes);

  static Uint8List _computeOValue(String ownerPassword, String userPassword) {
    var hash = _md5(_padPassword(ownerPassword));
    for (var i = 0; i < 50; i++) {
      hash = _md5(hash);
    }
    final key = Uint8List.fromList(hash.sublist(0, 16));
    var result = rc4(key, _padPassword(userPassword));
    for (var i = 1; i <= 19; i++) {
      final stepKey = Uint8List.fromList(key.map((b) => b ^ i).toList());
      result = rc4(stepKey, result);
    }
    return result;
  }

  static Uint8List _computeFileEncryptionKey({
    required String userPassword,
    required Uint8List oValue,
    required int permissions,
    required Uint8List docId,
  }) {
    final buf = BytesBuilder();
    buf.add(_padPassword(userPassword));
    buf.add(oValue);
    // Low-order 4 bytes of P (little-endian).
    final pBytes = ByteData(4)..setInt32(0, permissions, Endian.little);
    buf.add(pBytes.buffer.asUint8List());
    buf.add(docId);

    var hash = _md5(buf.toBytes());
    for (var i = 0; i < 50; i++) {
      hash = _md5(hash.sublist(0, 16));
    }
    return Uint8List.fromList(hash.sublist(0, 16));
  }

  static Uint8List _computeUValue({
    required Uint8List fileKey,
    required Uint8List docId,
  }) {
    final buf = BytesBuilder()
      ..add(_padding)
      ..add(docId);
    final hash = _md5(buf.toBytes());
    var result = rc4(fileKey, hash);
    for (var i = 1; i <= 19; i++) {
      final stepKey = Uint8List.fromList(fileKey.map((b) => b ^ i).toList());
      result = rc4(stepKey, result);
    }
    final out = Uint8List(32);
    out.setRange(0, 16, result);
    out.setRange(16, 32, _padding.sublist(0, 16));
    return out;
  }

  static Uint8List _computeObjectKey(Uint8List fileKey, int objNum, int objGen) {
    final buf = BytesBuilder()..add(fileKey);
    buf.add([
      objNum & 0xFF,
      (objNum >> 8) & 0xFF,
      (objNum >> 16) & 0xFF,
      objGen & 0xFF,
      (objGen >> 8) & 0xFF,
    ]);
    final hash = _md5(buf.toBytes());
    final len = min(fileKey.length + 5, 16);
    return Uint8List.fromList(hash.sublist(0, len));
  }

  static Uint8List _generateDocId() {
    final rng = Random.secure();
    return Uint8List.fromList(List<int>.generate(16, (_) => rng.nextInt(256)));
  }

  static String _toHex(Uint8List bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join().toUpperCase();

  List<_PdfObj> _parseObjects(Uint8List bytes, String raw) {
    final objs = <_PdfObj>[];
    final headerRe = RegExp(r'(\d+)\s+(\d+)\s+obj\b');
    for (final m in headerRe.allMatches(raw)) {
      final objNum = int.parse(m.group(1)!);
      final objGen = int.parse(m.group(2)!);
      final bodyStart = m.end;
      final endIdx = raw.indexOf('endobj', bodyStart);
      if (endIdx == -1) continue;
      // Trim leading/trailing ASCII whitespace safely.
      var s = bodyStart;
      var e = endIdx;
      while (s < e && (bytes[s] == 10 || bytes[s] == 13 || bytes[s] == 32)) {
        s++;
      }
      while (e > s && (bytes[e - 1] == 10 || bytes[e - 1] == 13 || bytes[e - 1] == 32)) {
        e--;
      }
      objs.add(_PdfObj(objNum, objGen, bytes.sublist(s, e)));
    }
    return objs;
  }

  Uint8List _encryptObjectBody(Uint8List body, Uint8List objKey) {
    final raw = latin1.decode(body);
    final streamIdx = raw.indexOf('stream');
    if (streamIdx != -1) {
      // Find actual stream data start after 'stream\r\n' or 'stream\n'.
      var dataStart = streamIdx + 6;
      if (dataStart < body.length && body[dataStart] == 13) dataStart++;
      if (dataStart < body.length && body[dataStart] == 10) dataStart++;
      final endStreamIdx = raw.lastIndexOf('endstream');
      if (endStreamIdx > dataStart) {
        var dataEnd = endStreamIdx;
        if (dataEnd > dataStart && body[dataEnd - 1] == 10) dataEnd--;
        if (dataEnd > dataStart && body[dataEnd - 1] == 13) dataEnd--;

        final dictPart = _encryptLiteralStrings(body.sublist(0, streamIdx), objKey);
        final streamData = body.sublist(dataStart, dataEnd);
        final encStream = rc4(objKey, streamData);

        final builder = BytesBuilder(copy: false)
          ..add(dictPart)
          ..add(latin1.encode('stream\n'))
          ..add(encStream)
          ..add(latin1.encode('\nendstream'));
        return builder.toBytes();
      }
    }
    return _encryptLiteralStrings(body, objKey);
  }

  /// Encrypts top-level PDF literal strings `(...)` outside of streams.
  Uint8List _encryptLiteralStrings(Uint8List input, Uint8List objKey) {
    final out = BytesBuilder(copy: false);
    var i = 0;
    while (i < input.length) {
      final b = input[i];
      if (b == 0x28 /* '(' */) {
        final decoded = BytesBuilder(copy: false);
        var depth = 1;
        i++;
        while (i < input.length && depth > 0) {
          final c = input[i];
          if (c == 0x5C /* '\\' */ && i + 1 < input.length) {
            i++;
            final n = input[i];
            switch (n) {
              case 0x6E: decoded.addByte(0x0A); // \n
              case 0x72: decoded.addByte(0x0D); // \r
              case 0x74: decoded.addByte(0x09); // \t
              case 0x62: decoded.addByte(0x08); // \b
              case 0x66: decoded.addByte(0x0C); // \f
              case 0x28: decoded.addByte(0x28); // \(
              case 0x29: decoded.addByte(0x29); // \)
              case 0x5C: decoded.addByte(0x5C); // \\
              default:
                if (n >= 0x30 && n <= 0x37) {
                  // Octal escape up to 3 digits.
                  var val = n - 0x30;
                  for (var k = 0; k < 2 && i + 1 < input.length; k++) {
                    final nx = input[i + 1];
                    if (nx >= 0x30 && nx <= 0x37) {
                      val = (val << 3) + (nx - 0x30);
                      i++;
                    } else {
                      break;
                    }
                  }
                  decoded.addByte(val & 0xFF);
                } else {
                  decoded.addByte(n);
                }
            }
          } else if (c == 0x28) {
            depth++;
            decoded.addByte(c);
          } else if (c == 0x29) {
            depth--;
            if (depth > 0) decoded.addByte(c);
          } else {
            decoded.addByte(c);
          }
          i++;
        }
        final enc = rc4(objKey, decoded.toBytes());
        out.add(latin1.encode('<${_toHex(enc)}>'));
      } else {
        out.addByte(b);
        i++;
      }
    }
    return out.toBytes();
  }
}

class _PdfObj {
  final int num;
  final int gen;
  final Uint8List bodyBytes;
  const _PdfObj(this.num, this.gen, this.bodyBytes);
}
