/// Trims and uppercases an RJ identifier without changing its digits.
String normalizeRj(String input) {
  final normalized = input.trim().toUpperCase();
  if (!RegExp(r'^RJ\d+$').hasMatch(normalized)) {
    throw ArgumentError.value(input, 'input', 'Must be RJ followed by digits');
  }
  return normalized;
}
