import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/features/customers/domain/customer_contact.dart';
import 'package:gestion_stock/features/orders/domain/order_board.dart';
import 'package:gestion_stock/features/reports/domain/financial_summary.dart';
import 'package:gestion_stock/features/reports/domain/report_period.dart';
import 'package:gestion_stock/features/stock/domain/stock_rules.dart';

void main() {
  group('stock', () {
    test('le stock total est la somme des tailles', () {
      expect(totalQuantity([5, 10, 8, 4]), 27);
    });

    test('une entrée augmente le stock et recalcule le CMP', () {
      final position = const StockPosition(
        quantity: 5,
        averageCost: 5000,
      ).receive(5, 6000);
      expect(position.quantity, 10);
      expect(position.averageCost, 5500);
      expect(position.valueAtCost, 55000);
    });

    test('une entrée sur stock nul prend le coût de l\'entrée', () {
      final position = const StockPosition(
        quantity: 0,
        averageCost: 0,
      ).receive(3, 2000);
      expect(position.averageCost, 2000);
    });

    test('une sortie diminue le stock sans changer le CMP', () {
      final position = const StockPosition(
        quantity: 10,
        averageCost: 5500,
      ).issue(4);
      expect(position.quantity, 6);
      expect(position.averageCost, 5500);
    });

    test('le stock négatif est interdit par défaut', () {
      const position = StockPosition(quantity: 1, averageCost: 100);
      expect(() => position.issue(2), throwsA(isA<InsufficientStock>()));
      expect(position.issue(2, allowNegative: true).quantity, -1);
    });

    test('le pointage calcule l\'écart à ajuster', () {
      const line = CountLine(variantId: 'm', expected: 4, counted: 3);
      expect(line.difference, -1);
      expect(line.needsAdjustment, isTrue);
      expect(
        const CountLine(
          variantId: 's',
          expected: 2,
          counted: 2,
        ).needsAdjustment,
        isFalse,
      );
    });
  });

  group('finances', () {
    const calculator = FinancialCalculator();
    final day = DateTime(2026, 11, 10);

    test('exemple obligatoire : 5 articles achetés 5 000 vendus 8 000', () {
      final summary = calculator.summarize(
        from: day,
        to: day,
        sales: [
          SaleFigures(
            date: day,
            totalAmount: 40000,
            lines: const [SaleLineFigures(quantity: 5, unitCost: 5000)],
          ),
        ],
        cashFlows: [
          CashFlow(
            date: day,
            amount: 40000,
            kind: CashFlowKind.customerReceipt,
          ),
        ],
        expenses: [ExpenseFigures(date: day, amount: 2000)],
      );
      expect(summary.revenue, 40000);
      expect(summary.costOfGoodsSold, 25000);
      expect(summary.grossProfit, 15000);
      expect(summary.expenses, 2000);
      expect(summary.netProfit, 13000);
      expect(summary.netCashFlow, 38000);
    });

    test('une vente à crédit compte dans le CA mais pas dans l\'encaissé', () {
      final summary = calculator.summarize(
        from: day,
        to: day,
        sales: [
          SaleFigures(
            date: day,
            totalAmount: 16000,
            balanceDue: 11000,
            lines: const [SaleLineFigures(quantity: 2, unitCost: 5000)],
          ),
        ],
        cashFlows: [
          CashFlow(date: day, amount: 5000, kind: CashFlowKind.customerReceipt),
          CashFlow(
            date: day.add(const Duration(days: 9)),
            amount: 6000,
            kind: CashFlowKind.customerReceipt,
          ),
        ],
      );
      expect(summary.revenue, 16000);
      expect(summary.grossProfit, 6000);
      expect(summary.cashIn, 5000);
      expect(summary.unpaid, 11000);
    });

    test('les ventes annulées et dépenses annulées sont exclues', () {
      final summary = calculator.summarize(
        from: day,
        to: day,
        sales: [
          SaleFigures(
            date: day,
            totalAmount: 7000,
            isCancelled: true,
            lines: const [SaleLineFigures(quantity: 2, unitCost: 2000)],
          ),
        ],
        expenses: [ExpenseFigures(date: day, amount: 500, isCancelled: true)],
      );
      expect(summary.revenue, 0);
      expect(summary.costOfGoodsSold, 0);
      expect(summary.expenses, 0);
    });

    test('le cumul mensuel additionne les jours et déduit les retours', () {
      final month = ReportPeriod.month(2026, 11);
      final summary = calculator.summarize(
        from: month.from,
        to: month.to,
        sales: [
          SaleFigures(
            date: DateTime(2026, 11, 10),
            totalAmount: 40000,
            lines: const [SaleLineFigures(quantity: 5, unitCost: 5000)],
          ),
          SaleFigures(
            date: DateTime(2026, 11, 13),
            totalAmount: 7000,
            lines: const [SaleLineFigures(quantity: 2, unitCost: 2000)],
          ),
          SaleFigures(
            date: DateTime(2026, 12, 1),
            totalAmount: 99999,
            lines: const [],
          ),
        ],
        returns: [
          ReturnFigures(
            date: DateTime(2026, 11, 13),
            amount: 3500,
            restockedCost: 2000,
          ),
        ],
        expenses: [
          ExpenseFigures(date: DateTime(2026, 11, 6), amount: 10000),
          ExpenseFigures(date: DateTime(2026, 11, 10), amount: 2000),
        ],
        cashFlows: [
          CashFlow(
            date: DateTime(2026, 11, 1),
            amount: 50000,
            kind: CashFlowKind.purchasePayment,
          ),
          CashFlow(
            date: DateTime(2026, 11, 13),
            amount: 3500,
            kind: CashFlowKind.refund,
          ),
        ],
      );
      expect(summary.salesCount, 2);
      expect(summary.revenue, 43500);
      expect(summary.costOfGoodsSold, 27000);
      expect(summary.grossProfit, 16500);
      expect(summary.netProfit, 4500);
      expect(summary.netCashFlow, -65500);
    });

    test('les centimes évitent les erreurs d\'arrondi flottant', () {
      expect(toCents(0.1) + toCents(0.2), toCents(0.3));
    });
  });

  group('périodes', () {
    final today = DateTime(2026, 3, 15, 18, 30);

    test('jour, mois courant et mois précédent', () {
      expect(ReportPeriod.day(today).dayCount, 1);
      final current = ReportPeriod.currentMonth(today);
      expect(current.from, DateTime(2026, 3));
      expect(current.to, DateTime(2026, 3, 31));
      final previous = ReportPeriod.previousMonth(today);
      expect(previous.from, DateTime(2026, 2));
      expect(previous.to, DateTime(2026, 2, 28));
      expect(
        ReportPeriod.previousMonth(DateTime(2026, 1, 5)).from,
        DateTime(2025, 12),
      );
    });

    test('période personnalisée et paramètres RPC', () {
      final period = ReportPeriod(DateTime(2026, 11, 1), DateTime(2026, 11, 7));
      expect(period.dayCount, 7);
      expect(period.toRpcParams(), {
        'p_from': '2026-11-01',
        'p_to': '2026-11-07',
      });
      expect(
        () => ReportPeriod(DateTime(2026, 11, 2), DateTime(2026, 11, 1)),
        throwsArgumentError,
      );
    });
  });

  group('commandes', () {
    final today = DateTime(2026, 11, 19, 15);

    test('classement selon la date et le statut', () {
      OrderBucket bucket(OrderStatus status, DateTime? due) =>
          classifyOrder(status: status, dueDate: due, today: today);

      expect(
        bucket(OrderStatus.pending, DateTime(2026, 11, 19)),
        OrderBucket.today,
      );
      expect(
        bucket(OrderStatus.ready, DateTime(2026, 11, 17)),
        OrderBucket.late,
      );
      expect(
        bucket(OrderStatus.confirmed, DateTime(2026, 11, 22)),
        OrderBucket.upcoming,
      );
      expect(bucket(OrderStatus.pending, null), OrderBucket.upcoming);
      expect(
        bucket(OrderStatus.delivered, DateTime(2026, 11, 1)),
        OrderBucket.delivered,
      );
      expect(
        bucket(OrderStatus.cancelled, DateTime(2026, 11, 1)),
        OrderBucket.cancelled,
      );
    });
  });

  group('contact client', () {
    test('appel et relance WhatsApp', () {
      expect(normalizePhone('07 00 00 00 00'), '2250700000000');
      expect(normalizePhone('+225 07 00 00 00 00'), '2250700000000');
      expect(normalizePhone('12'), isNull);
      expect(callUri('0700000000').toString(), 'tel:+2250700000000');
      final uri = whatsappUri(
        '0700000000',
        message: reminderMessage(
          customerName: 'Awa',
          formattedAmount: '5 000 FCFA',
        ),
      )!;
      expect(uri.host, 'wa.me');
      expect(uri.path, '/2250700000000');
      expect(uri.queryParameters['text'], contains('5 000 FCFA'));
      expect(whatsappUri(null), isNull);
    });
  });
}
