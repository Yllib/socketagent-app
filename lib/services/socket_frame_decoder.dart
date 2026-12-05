import 'dart:convert';
import 'dart:typed_data';
import '../models/browser_frame_wire.dart';
import '../models/file_download_frame.dart';
import 'nacl_cipher.dart';
import 'package:app/platform/json_inflate.dart';
import 'package:app/platform/off_main.dart';

/// [nonce] is the opened frame's nonce, for the session replay check. Null
/// for a frame that was not sealed.
typedef DecodedSocketFrame = ({
  Map<String, dynamic> message,
  bool encrypted,
  Uint8List? nonce,
});

/// Frames at least this large are parsed off the UI isolate.
const _largeFrameBytes = 32 * 1024;

/// 'Z' records arrive deflated about five times, so a smaller one already
/// holds a large message.
const _largeCompressedFrameBytes = 8 * 1024;

// The first byte of a JSON record. Keep in sync with the server's
// json-record-wire.ts.
const _jsonMarker = 0x4A; // 'J'
const _compressedJsonMarker = 0x5A; // 'Z'

/// Decrypts and parses one socket frame. Native decryption is fast enough to
/// run inline, so only parsing a large JSON frame such as a history page moves
/// off the UI isolate. Without libsodium the whole large frame does, since
/// pure Dart decryption would stall the UI. The caller must await frames in
/// order.
Future<DecodedSocketFrame?> decodeSocketFrame(
  Object? frame, {
  NaclCipher? cipher,
  bool encryptedBinary = false,
}) async {
  final size = switch (frame) {
    String value => value.length,
    List<int> value => value.length,
    _ => 0,
  };
  final large = size >= _largeFrameBytes;
  if (large && cipher != null && !cipher.isNative) {
    final box = cipher.box;
    return runOffMain(
      () => _decode(frame, NaclCipher(box, native: false), encryptedBinary),
    );
  }
  final opened = _open(frame, cipher, encryptedBinary);
  if (opened == null) return null;
  final (:body, :encrypted, :nonce) = opened;
  final marker = body is Uint8List ? body.first : null;
  final json = body is String || marker == _jsonMarker;
  final compressed = marker == _compressedJsonMarker;
  if ((large && json) || (compressed && size >= _largeCompressedFrameBytes)) {
    return runOffMain(() => _parse(body, encrypted, nonce));
  }
  return _parse(body, encrypted, nonce);
}

DecodedSocketFrame? _decode(
  Object? frame,
  NaclCipher? cipher,
  bool encryptedBinary,
) {
  final opened = _open(frame, cipher, encryptedBinary);
  return opened == null
      ? null
      : _parse(opened.body, opened.encrypted, opened.nonce);
}

/// Decrypts [frame] when it is sealed. The body is JSON text as a String, or
/// wire bytes that start with a marker byte.
({Object body, bool encrypted, Uint8List? nonce})? _open(
  Object? frame,
  NaclCipher? cipher,
  bool encryptedBinary,
) {
  if (frame is String) {
    // Sealed text frames are always `{"n":…,"c":…}`, so plain JSON is never
    // parsed here on the UI isolate just to look for those keys.
    if (!frame.startsWith('{"n":')) {
      return (body: frame, encrypted: false, nonce: null);
    }
    final raw = jsonDecode(frame) as Map<String, dynamic>;
    if (cipher == null) throw StateError('Encryption not initialized');
    final nonce = base64Decode(raw['n'] as String);
    final plaintext = cipher.open(base64Decode(raw['c'] as String), nonce);
    return (body: utf8.decode(plaintext), encrypted: true, nonce: nonce);
  }
  if (frame is! List<int>) return null;
  var bytes = frame is Uint8List ? frame : Uint8List.fromList(frame);
  Uint8List? nonce;
  if (encryptedBinary) {
    if (cipher == null) throw StateError('Encryption not initialized');
    if (bytes.length < 24) throw const FormatException('Truncated envelope');
    nonce = Uint8List.fromList(Uint8List.sublistView(bytes, 0, 24));
    bytes = cipher.open(Uint8List.sublistView(bytes, 24), nonce);
  }
  if (bytes.isEmpty) return null;
  return (body: bytes, encrypted: encryptedBinary, nonce: nonce);
}

DecodedSocketFrame? _parse(Object body, bool encrypted, Uint8List? nonce) {
  final Map<String, dynamic>? message = switch (body) {
    String text => jsonDecode(text) as Map<String, dynamic>,
    Uint8List bytes => switch (bytes[0]) {
      _jsonMarker =>
        jsonDecode(utf8.decode(Uint8List.sublistView(bytes, 1)))
            as Map<String, dynamic>,
      _compressedJsonMarker =>
        jsonDecode(inflateJson(Uint8List.sublistView(bytes, 1)))
            as Map<String, dynamic>,
      binaryBrowserFrameMarker => decodeBinaryBrowserFrame(bytes),
      _ => decodeBinaryFileDownloadFrame(bytes),
    },
    _ => null,
  };
  return message == null
      ? null
      : (message: message, encrypted: encrypted, nonce: nonce);
}
