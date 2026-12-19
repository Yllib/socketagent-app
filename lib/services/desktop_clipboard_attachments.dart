import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:pasteboard/pasteboard.dart';
import 'package:path_provider/path_provider.dart';
import 'package:app/platform/app_platform.dart';

/// Paths to attach when pasting into the desktop composer. Files and
/// folders keep their paths and copied images are saved as PNGs. Returns
/// an empty list when the clipboard holds text, so the composer pastes it as
/// usual. Text wins over an image because Word and Excel copy both. Throws
/// when a copied image cannot be converted.
Future<List<String>> clipboardAttachmentPaths() async {
  final files = await Pasteboard.files();
  if (files.isNotEmpty) return files;
  final text = await Clipboard.getData(Clipboard.kTextPlain);
  if (text?.text?.isNotEmpty ?? false) return const [];
  final bitmap = await Pasteboard.image;
  if (bitmap == null) return const [];
  // The Mac pasteboard already returns PNG.
  final png = AppPlatform.isMacOS
      ? bitmap
      : await compute(pngFromClipboardBitmap, bitmap);
  if (png == null) {
    throw const FormatException('The copied image is not a readable bitmap');
  }
  final folder = Directory(
    '${(await getTemporaryDirectory()).path}${AppPlatform.pathSeparator}socketagent-paste',
  );
  await folder.create(recursive: true);
  final stamp = DateTime.now()
      .toIso8601String()
      .replaceAll(RegExp(r'[^0-9]'), '')
      .substring(0, 17);
  final file = File(
    '${folder.path}${AppPlatform.pathSeparator}pasted-$stamp.png',
  );
  await file.writeAsBytes(png);
  return [file.path];
}

/// Windows hands the clipboard image over as a BMP, which the agents cannot
/// read. Its alpha byte is unused padding, often zero, so it is dropped.
Uint8List? pngFromClipboardBitmap(Uint8List bmp) {
  final image = img.decodeBmp(bmp);
  if (image == null) return null;
  return img.encodePng(image.convert(numChannels: 3));
}
