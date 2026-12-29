import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../domain/price_tag_color_scheme.dart';

class PriceTagBand {
  const PriceTagBand({required this.maxPrice, required this.color});

  final int? maxPrice;
  final Color color;
}

class PriceTagPalette {
  const PriceTagPalette({required this.background, required this.foreground});

  final Color background;
  final Color foreground;
}

const Map<PriceTagColorScheme, List<PriceTagBand>> priceTagBandsByScheme = {
  PriceTagColorScheme.lowNoise: [
    PriceTagBand(maxPrice: 550, color: Color(0xFFD7E5EF)),
    PriceTagBand(maxPrice: 1650, color: Color(0xFFDCE7DF)),
    PriceTagBand(maxPrice: null, color: Color(0xFFE2DCE8)),
  ],
  PriceTagColorScheme.fiveAnchors: [
    PriceTagBand(maxPrice: 500, color: Color(0xFFD8E5F1)),
    PriceTagBand(maxPrice: 1000, color: Color(0xFFD6E8E4)),
    PriceTagBand(maxPrice: 1500, color: Color(0xFFDCE6D8)),
    PriceTagBand(maxPrice: 2000, color: Color(0xFFE9E1D2)),
    PriceTagBand(maxPrice: null, color: Color(0xFFE2DCE9)),
  ],
  PriceTagColorScheme.marketBands: [
    PriceTagBand(maxPrice: 330, color: Color(0xFFD8E5F1)),
    PriceTagBand(maxPrice: 550, color: Color(0xFFD6E7EE)),
    PriceTagBand(maxPrice: 880, color: Color(0xFFD4E8E2)),
    PriceTagBand(maxPrice: 1100, color: Color(0xFFDCE6D8)),
    PriceTagBand(maxPrice: 1650, color: Color(0xFFE9E1D2)),
    PriceTagBand(maxPrice: 2200, color: Color(0xFFE9DAD4)),
    PriceTagBand(maxPrice: null, color: Color(0xFFE2DCE9)),
  ],
};

List<PriceTagBand> priceTagBandsFor(PriceTagColorScheme scheme) =>
    priceTagBandsByScheme[scheme]!;

PriceTagPalette priceTagPaletteFor(
  int price,
  Color onSurface, {
  PriceTagColorScheme scheme = PriceTagColorScheme.fiveAnchors,
}) {
  final normalizedPrice = math.max(0, price);
  final bands = priceTagBandsFor(scheme);
  final band = bands.firstWhere(
    (candidate) =>
        candidate.maxPrice == null || normalizedPrice <= candidate.maxPrice!,
  );
  return PriceTagPalette(
    background: band.color,
    foreground: _contrastingTextColor(band.color, onSurface),
  );
}

Color priceTagColor(
  int price,
  ColorScheme colors, {
  PriceTagColorScheme scheme = PriceTagColorScheme.fiveAnchors,
}) => priceTagPaletteFor(price, colors.onSurface, scheme: scheme).background;

Color priceTagTextColor(
  int price,
  ColorScheme colors, {
  PriceTagColorScheme scheme = PriceTagColorScheme.fiveAnchors,
}) => priceTagPaletteFor(price, colors.onSurface, scheme: scheme).foreground;

Color priceTagBorderColor(Color background) {
  final overlay = background.computeLuminance() > 0.45
      ? Colors.black.withValues(alpha: 0.28)
      : Colors.white.withValues(alpha: 0.28);
  return Color.alphaBlend(overlay, background);
}

Color _contrastingTextColor(Color background, Color onSurface) {
  double contrast(Color foreground) {
    final foregroundLuminance = foreground.computeLuminance();
    final backgroundLuminance = background.computeLuminance();
    final lighter = math.max(foregroundLuminance, backgroundLuminance);
    final darker = math.min(foregroundLuminance, backgroundLuminance);
    return (lighter + 0.05) / (darker + 0.05);
  }

  final candidates = [onSurface, Colors.black, Colors.white];
  return candidates.reduce(
    (best, candidate) =>
        contrast(candidate) > contrast(best) ? candidate : best,
  );
}
