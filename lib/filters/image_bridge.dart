/// image_bridge.dart
///
/// Connects the `image` package (which handles JPEG/PNG decode+encode) to
/// our engine's LumaBuffer. Keeps the engine itself free of any dependency
/// on a specific image library -- the engine only ever deals in plain
/// pixel arrays, which makes it easy to test/port/replace independently
/// of whatever decodes photos.
library;

import 'dart:typed_data';
import 'package:image/image.dart' as img;
import 'filter_engine.dart';

/// Decode raw file bytes (JPEG/PNG/etc.) into a LumaBuffer, resizing to
/// [targetWidth] first. Default 384 matches a common 58mm thermal printer's
/// dot width -- no point processing at higher resolution than the printer
/// can ever output.
LumaBuffer decodeToLuma(Uint8List fileBytes, {int targetWidth = 384}) {
  final decoded = img.decodeImage(fileBytes);
  if (decoded == null) {
    throw Exception('Could not decode image -- unsupported or corrupt file.');
  }

  final resized = img.copyResize(decoded, width: targetWidth);

  final buffer = Float32List(resized.width * resized.height);
  int i = 0;
  for (int y = 0; y < resized.height; y++) {
    for (int x = 0; x < resized.width; x++) {
      final pixel = resized.getPixel(x, y);
      // ITU-R BT.601 weights, same as the rest of the engine.
      final luma = (0.299 * pixel.r + 0.587 * pixel.g + 0.114 * pixel.b) / 255.0;
      buffer[i++] = luma;
    }
  }
  return LumaBuffer(resized.width, resized.height, buffer);
}

/// Encode a LumaBuffer (0.0-1.0 grayscale values) back into PNG bytes,
/// suitable for `Image.memory(...)` display or saving to disk.
Uint8List lumaToPngBytes(LumaBuffer buffer) {
  final out = img.Image(width: buffer.width, height: buffer.height);
  for (int y = 0; y < buffer.height; y++) {
    for (int x = 0; x < buffer.width; x++) {
      final v = (buffer.at(x, y).clamp(0.0, 1.0) * 255).round();
      out.setPixelRgb(x, y, v, v, v);
    }
  }
  return Uint8List.fromList(img.encodePng(out));
}
