import 'package:flutter_test/flutter_test.dart';
import 'package:asmr_client/domain/rj_number.dart';

void main() {
  group('normalizeRj', () {
    test('trims whitespace and uppercases the prefix', () {
      expect(normalizeRj('  rj123456  '), 'RJ123456');
    });

    test('preserves leading zeroes in the identifier', () {
      expect(normalizeRj('rj001234'), 'RJ001234');
    });

    test('rejects values that are not RJ followed by digits', () {
      for (final input in ['', '123456', 'RJ', 'RJ12A', 'RJ-12', 'RJ 12']) {
        expect(() => normalizeRj(input), throwsArgumentError, reason: input);
      }
    });
  });
}
