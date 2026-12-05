import 'dart:typed_data';

import 'json_inflate_native.dart'
    if (dart.library.js_interop) 'json_inflate_web.dart'
    as impl;

/// Whether this build reads 'Z' records, JSON messages the computer deflated
/// before sealing. Browsers have no zlib in dart:io, so the web build says
/// no and keeps getting plain JSON.
const bool canInflateJson = impl.canInflateJson;

/// The JSON text of a 'Z' record's body, the bytes after the marker.
String inflateJson(Uint8List deflated) => impl.inflateJson(deflated);
