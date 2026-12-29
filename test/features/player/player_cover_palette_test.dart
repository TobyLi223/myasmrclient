import 'dart:typed_data';

import 'package:asmr_client/features/player/player_cover_palette.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'samples the dominant saturated cover color and ignores transparency',
    () {
      final palette = playerPaletteFromRgba(
        Uint8List.fromList([
          230,
          30,
          40,
          255,
          225,
          32,
          43,
          255,
          20,
          40,
          230,
          255,
          0,
          220,
          0,
          0,
        ]),
      );

      expect(palette, const Color.fromARGB(255, 227, 31, 41));
    },
  );
}
