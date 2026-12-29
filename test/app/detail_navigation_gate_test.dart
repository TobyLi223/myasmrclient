import 'package:asmr_client/app/detail_navigation_gate.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'blocks a duplicate in-flight detail navigation and reopens after leave',
    () {
      final gate = DetailNavigationGate();

      expect(gate.tryEnter('RJ000001'), isTrue);
      expect(gate.tryEnter('RJ000001'), isFalse);
      gate.leave('RJ000001');
      expect(gate.tryEnter('RJ000001'), isTrue);
    },
  );

  test('different works can enter independently', () {
    final gate = DetailNavigationGate();

    expect(gate.tryEnter('RJ000001'), isTrue);
    expect(gate.tryEnter('RJ000002'), isTrue);
  });
}
