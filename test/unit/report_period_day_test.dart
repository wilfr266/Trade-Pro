import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/features/reports/domain/financial_summary.dart';
import 'package:gestion_stock/features/reports/domain/report_period.dart';

void main() {
  test('containsDay includes both bounds and ignores the time of day', () {
    final period = ReportPeriod(DateTime(2026, 11, 1), DateTime(2026, 11, 30));
    expect(period.containsDay(DateTime(2026, 11, 1)), isTrue);
    expect(period.containsDay(DateTime(2026, 11, 30, 23, 59, 59)), isTrue);
    expect(period.containsDay(DateTime(2026, 10, 31, 23, 59)), isFalse);
    expect(period.containsDay(DateTime(2026, 12, 1)), isFalse);
  });

  test('calendarDayKey orders days like their local midnights', () {
    final days = [
      DateTime(2025, 12, 31),
      DateTime(2026, 1, 1),
      DateTime(2026, 2, 28),
      DateTime(2026, 3, 1),
      DateTime(2026, 12, 31),
    ];
    for (var i = 1; i < days.length; i++) {
      expect(calendarDayKey(days[i - 1]) < calendarDayKey(days[i]), isTrue);
    }
  });

  test('calculator keeps inclusive day bounds', () {
    final summary = const FinancialCalculator().summarize(
      from: DateTime(2026, 11, 19, 15),
      to: DateTime(2026, 11, 19, 8),
      sales: [
        SaleFigures(
          date: DateTime(2026, 11, 19, 23, 30),
          totalAmount: 1000,
          balanceDue: 0,
          isCancelled: false,
          lines: const [],
        ),
        SaleFigures(
          date: DateTime(2026, 11, 20),
          totalAmount: 500,
          balanceDue: 0,
          isCancelled: false,
          lines: const [],
        ),
      ],
    );
    expect(summary.salesCount, 1);
    expect(summary.revenue, 1000);
  });
}
