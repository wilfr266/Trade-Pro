/// Période de rapport en dates calendaires inclusives (fuseau de la boutique).
class ReportPeriod {
  ReportPeriod(DateTime from, DateTime to) : from = _day(from), to = _day(to) {
    if (this.to.isBefore(this.from)) {
      throw ArgumentError('La fin précède le début de la période.');
    }
  }

  factory ReportPeriod.day(DateTime date) => ReportPeriod(date, date);

  factory ReportPeriod.month(int year, int month) =>
      ReportPeriod(DateTime(year, month), DateTime(year, month + 1, 0));

  factory ReportPeriod.currentMonth(DateTime today) =>
      ReportPeriod.month(today.year, today.month);

  factory ReportPeriod.previousMonth(DateTime today) =>
      ReportPeriod.month(today.year, today.month - 1);

  final DateTime from;
  final DateTime to;

  /// Vrai si le jour calendaire de [date] est dans la période (bornes
  /// incluses). Comparaison par clé entière, sans créer de date locale.
  bool containsDay(DateTime date) {
    final key = calendarDayKey(date);
    return key >= calendarDayKey(from) && key <= calendarDayKey(to);
  }

  int get dayCount => to.difference(from).inDays + 1;

  /// Paramètres de `financial_summary` / `daily_financials`.
  Map<String, String> toRpcParams() => {'p_from': _iso(from), 'p_to': _iso(to)};

  static DateTime _day(DateTime value) =>
      DateTime(value.year, value.month, value.day);

  static String _iso(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';
}

/// Clé `aaaammjj` du jour calendaire d'une date : même ordre que la
/// comparaison des minuits locaux, sans le coût de leur construction.
int calendarDayKey(DateTime value) =>
    value.year * 10000 + value.month * 100 + value.day;
