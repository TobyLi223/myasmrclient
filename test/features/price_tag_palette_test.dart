import 'package:asmr_client/features/discover/price_tag_palette.dart';
import 'package:asmr_client/domain/price_tag_color_scheme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final colors = ColorScheme.fromSeed(seedColor: const Color(0xFF526B62));

  test('price schemes are data tables with three, five, and seven bands', () {
    expect(
      priceTagBandsFor(PriceTagColorScheme.lowNoise)
          .map((band) => band.maxPrice)
          .toList(),
      [550, 1650, null],
    );
    expect(
      priceTagBandsFor(PriceTagColorScheme.fiveAnchors)
          .map((band) => band.maxPrice)
          .toList(),
      [500, 1000, 1500, 2000, null],
    );
    expect(
      priceTagBandsFor(PriceTagColorScheme.marketBands)
          .map((band) => band.maxPrice)
          .toList(),
      [330, 550, 880, 1100, 1650, 2200, null],
    );
  });

  test(
    'palette lookup follows each band upper bound without scheme branches',
    () {
      for (final scheme in PriceTagColorScheme.values) {
        final bands = priceTagBandsFor(scheme);
        for (var index = 0; index < bands.length; index++) {
          final band = bands[index];
          final price = band.maxPrice ?? 5000;

          expect(
            priceTagPaletteFor(
              price,
              colors.onSurface,
              scheme: scheme,
            ).background,
            band.color,
          );
          if (band.maxPrice != null && index + 1 < bands.length) {
            expect(
              priceTagPaletteFor(
                band.maxPrice! + 1,
                colors.onSurface,
                scheme: scheme,
              ).background,
              bands[index + 1].color,
            );
          }
        }
      }
    },
  );

  test('price foreground stays readable across every configured band', () {
    for (final scheme in PriceTagColorScheme.values) {
      for (final band in priceTagBandsFor(scheme)) {
        final price = band.maxPrice ?? 5000;
        final palette = priceTagPaletteFor(
          price,
          colors.onSurface,
          scheme: scheme,
        );
        final lighter =
            palette.foreground.computeLuminance() >
                palette.background.computeLuminance()
            ? palette.foreground.computeLuminance()
            : palette.background.computeLuminance();
        final darker =
            palette.foreground.computeLuminance() >
                palette.background.computeLuminance()
            ? palette.background.computeLuminance()
            : palette.foreground.computeLuminance();

        expect(
          (lighter + 0.05) / (darker + 0.05),
          greaterThanOrEqualTo(4.5),
          reason: '${scheme.label} ¥$price remains readable',
        );
      }
    }
  });
}
