import 'package:intl/intl.dart';

import '../constants/app_constants.dart';
import 'currency_formatter.dart';

/// Formats d'affichage partagés (français, FCFA). Les données de date
/// `fr_FR` sont chargées au démarrage (`initializeDateFormatting`).
abstract final class AppFormat {
  static final _money = CurrencyFormatter();
  static final _quantity = NumberFormat.decimalPattern(
    AppConstants.defaultLocale,
  );

  /// Montant arrondi au franc : `12 500 FCFA`.
  static String money(num amount) => _money.format(amount);

  /// Montant signé pour les écarts et la trésorerie : `+2 000 FCFA`.
  static String signedMoney(num amount) =>
      amount > 0 ? '+${money(amount)}' : money(amount);

  /// Quantité sans décimales inutiles : `12`, `2,5`.
  static String quantity(num value) => _quantity.format(value);

  static String signedQuantity(num value) =>
      value > 0 ? '+${quantity(value)}' : quantity(value);

  static String date(DateTime value) =>
      DateFormat('d MMM yyyy', AppConstants.defaultLocale).format(value);

  static String dateTime(DateTime value) =>
      DateFormat('d MMM yyyy, HH:mm', AppConstants.defaultLocale).format(value);

  static String longDate(DateTime value) {
    final text = DateFormat(
      'EEEE d MMMM yyyy',
      AppConstants.defaultLocale,
    ).format(value);
    return text[0].toUpperCase() + text.substring(1);
  }

  static String monthYear(DateTime value) {
    final text = DateFormat(
      'MMMM yyyy',
      AppConstants.defaultLocale,
    ).format(value);
    return text[0].toUpperCase() + text.substring(1);
  }

  /// Mois abrégé pour les axes de graphiques : `Nov.`.
  static String shortMonth(DateTime value) {
    final text = DateFormat('MMM', AppConstants.defaultLocale).format(value);
    return text[0].toUpperCase() + text.substring(1);
  }

  /// Montant compact pour les axes : `12,5 k`, `1,2 M` (sans devise).
  static String compactMoney(num amount) =>
      NumberFormat.compact(locale: AppConstants.defaultLocale).format(amount);

  /// Saisie d'un montant ou d'une quantité (« 12 500 », « 2,5 »).
  static num? parseNumber(String input) {
    final cleaned = input
        .replaceAll(RegExp(r'[\s  ]'), '')
        .replaceAll('FCFA', '')
        .replaceAll(',', '.');
    if (cleaned.isEmpty) return null;
    return num.tryParse(cleaned);
  }
}
