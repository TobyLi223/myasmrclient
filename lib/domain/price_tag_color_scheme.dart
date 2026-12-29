enum PriceTagColorScheme {
  lowNoise('low-noise', '三段低噪'),
  fiveAnchors('five-anchors', '五档锚点'),
  marketBands('market-bands', '七档实价');

  const PriceTagColorScheme(this.key, this.label);

  final String key;
  final String label;

  static PriceTagColorScheme fromStorageKey(String? key) {
    for (final scheme in values) {
      if (scheme.key == key) return scheme;
    }
    return fiveAnchors;
  }
}
