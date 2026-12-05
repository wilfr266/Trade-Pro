import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/core/utils/currency_formatter.dart';

void main() {
  test('formats amounts with the default XOF currency', () {
    final formatter = CurrencyFormatter();

    expect(formatter.format(12500), contains('FCFA'));
  });
}
