import 'package:intl/intl.dart';

import '../constants/app_constants.dart';

class CurrencyFormatter {
  CurrencyFormatter()
    : _format = NumberFormat.currency(
        locale: AppConstants.defaultLocale,
        name: AppConstants.defaultCurrencyCode,
        symbol: AppConstants.defaultCurrencySymbol,
        decimalDigits: 0,
      );

  final NumberFormat _format;

  String format(num amount) => _format.format(amount);
}
