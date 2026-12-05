import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

const bool canInflateJson = true;

String inflateJson(Uint8List deflated) => utf8.decode(zlib.decode(deflated));
