import 'package:flutter_test/flutter_test.dart';
import 'package:trackx/core/format_rupees.dart';

void main() {
  test('formats exact paise with Indian digit grouping', () {
    expect(formatRupees(0), '₹0.00');
    expect(formatRupees(-1), '-₹0.01');
    expect(formatRupees(99999), '₹999.99');
    expect(formatRupees(100000), '₹1,000.00');
    expect(formatRupees(12500050), '₹1,25,000.50');
    expect(formatRupees(-9223372036854775808), '-₹92,23,37,20,36,85,47,758.08');
  });
}
