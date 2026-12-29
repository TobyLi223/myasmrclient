import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

Future<Color?> samplePlayerCoverPalette(File file) async {
  try {
    final bytes = await file.readAsBytes();
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: 32);
    try {
      final frame = await codec.getNextFrame();
      try {
        final pixels = await frame.image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        if (pixels == null) return null;
        return playerPaletteFromRgba(pixels.buffer.asUint8List());
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
  } on Object {
    return null;
  }
}

Color? playerPaletteFromRgba(Uint8List rgba) {
  if (rgba.length < 4 || rgba.length % 4 != 0) return null;
  final buckets =
      <int, ({int red, int green, int blue, int count, int weight})>{};
  for (var offset = 0; offset + 3 < rgba.length; offset += 4) {
    if (rgba[offset + 3] < 128) continue;
    final red = rgba[offset];
    final green = rgba[offset + 1];
    final blue = rgba[offset + 2];
    final key = ((red >> 6) << 4) | ((green >> 6) << 2) | (blue >> 6);
    final maximum = [red, green, blue].reduce((a, b) => a > b ? a : b);
    final minimum = [red, green, blue].reduce((a, b) => a < b ? a : b);
    final previous = buckets[key];
    buckets[key] = (
      red: (previous?.red ?? 0) + red,
      green: (previous?.green ?? 0) + green,
      blue: (previous?.blue ?? 0) + blue,
      count: (previous?.count ?? 0) + 1,
      weight: (previous?.weight ?? 0) + 256 + maximum - minimum,
    );
  }
  if (buckets.isEmpty) return null;
  final dominant = buckets.values.reduce(
    (first, second) => first.weight >= second.weight ? first : second,
  );
  return Color.fromARGB(
    255,
    dominant.red ~/ dominant.count,
    dominant.green ~/ dominant.count,
    dominant.blue ~/ dominant.count,
  );
}
