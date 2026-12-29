import 'package:asmr_client/domain/source_display_name.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('keeps Eara and Japanese ASMR source names distinct', () {
    expect(sourceDisplayName('eara'), 'Eara');
    expect(sourceDisplayName('jp-asmr'), 'Eara');
    expect(sourceDisplayName('japanese-asmr'), 'Japanese ASMR');
  });
}
