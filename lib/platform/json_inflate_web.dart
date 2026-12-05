import 'dart:typed_data';

// The web build does not announce 'Z' records, so none arrive.
const bool canInflateJson = false;

String inflateJson(Uint8List deflated) =>
    throw UnsupportedError('Compressed records are not read in a browser');
