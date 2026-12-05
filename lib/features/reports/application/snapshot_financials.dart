import '../../../shared/data/shop_snapshot.dart';
import '../../../shared/models/shop_models.dart';
import '../domain/financial_summary.dart';
import '../domain/report_period.dart';

/// Alimente le calculateur financier du Tome 2 avec la vue locale. Aucune
/// règle de calcul n'est définie ici : seule la correspondance des données.
///
/// Les ventes en attente de synchronisation sont incluses avec le coût moyen
/// local du moment ; le serveur confirmera le coût définitif.
FinancialSummary summarizeSnapshot(
  ShopSnapshot snapshot,
  ReportPeriod period,
) => summarizePeriods(snapshot, [period]).single;

/// Bilans de plusieurs périodes (graphiques) : les données sont préparées une
/// seule fois, puis le même calculateur est appliqué à chaque période.
List<FinancialSummary> summarizePeriods(
  ShopSnapshot snapshot,
  List<ReportPeriod> periods,
) {
  final sales = snapshot.sales.values.where(
    (sale) => sale.isValidated || sale.isCancelled,
  );
  final returns = snapshot.saleReturns.where(
    (r) =>
        r.status == 'validated' &&
        r.validatedAt != null &&
        !(snapshot.sales[r.saleId]?.isCancelled ?? false),
  );
  final saleFigures = [
    for (final sale in sales)
      SaleFigures(
        date: sale.saleDate,
        totalAmount: sale.totalAmount,
        balanceDue: sale.balanceDue,
        isCancelled: sale.isCancelled,
        lines: [
          for (final item in sale.items)
            SaleLineFigures(quantity: item.quantity, unitCost: item.unitCost),
        ],
      ),
  ];
  final returnFigures = [
    for (final saleReturn in returns)
      ReturnFigures(
        date: saleReturn.validatedAt!,
        amount: saleReturn.totalAmount,
        restockedCost: saleReturn.restock
            ? _returnedCost(snapshot, saleReturn)
            : 0,
      ),
  ];
  final cashFlows = [
    for (final payment in snapshot.payments)
      if (payment.status == 'confirmed')
        CashFlow(
          date: payment.paidAt,
          amount: payment.amount,
          kind: payment.isRefund
              ? CashFlowKind.refund
              : payment.purchaseId != null
              ? CashFlowKind.purchasePayment
              : CashFlowKind.customerReceipt,
        ),
  ];
  final expenses = [
    for (final expense in snapshot.expenses.values)
      ExpenseFigures(
        date: expense.date,
        amount: expense.amount,
        isCancelled: expense.isCancelled,
      ),
  ];
  return [
    for (final period in periods)
      const FinancialCalculator().summarize(
        from: period.from,
        to: period.to,
        sales: saleFigures,
        returns: returnFigures,
        cashFlows: cashFlows,
        expenses: expenses,
      ),
  ];
}

num _returnedCost(ShopSnapshot snapshot, SaleReturn saleReturn) {
  final items = snapshot.sales[saleReturn.saleId]?.items ?? const <SaleItem>[];
  var cost = 0.0;
  saleReturn.items.forEach((saleItemId, quantity) {
    final item = items.where((i) => i.id == saleItemId).firstOrNull;
    if (item != null) cost += quantity * item.unitCost;
  });
  return cost;
}

/// Reste à payer total des clients (ventes non annulées).
num totalReceivables(ShopSnapshot snapshot) => snapshot.sales.values
    .where((sale) => sale.isValidated)
    .fold<num>(0, (sum, sale) => sum + sale.balanceDue);

/// Indique si des opérations à effet financier attendent la confirmation.
bool hasPendingFinancialOperations(ShopSnapshot snapshot) => snapshot.operations
    .where((op) => snapshot.projectedOperationIds.contains(op.operationId))
    .any((op) => _financialOperations.contains(op.operationType));

const _financialOperations = {
  'sale.post',
  'sale.cancel',
  'sale.return',
  'payment.record',
  'customer.payment',
  'order.deliver',
  'order.cancel',
  'expense.record',
  'expense.cancel',
  'stock.entry',
};

class MonthlyResult {
  const MonthlyResult(this.period, this.summary);

  final ReportPeriod period;
  final FinancialSummary summary;
}

/// Bilans des [count] derniers mois, du plus récent au plus ancien.
List<MonthlyResult> monthlyHistory(
  ShopSnapshot snapshot,
  DateTime today, {
  int count = 6,
}) {
  final periods = [
    for (var offset = 0; offset < count; offset++)
      ReportPeriod.month(today.year, today.month - offset),
  ];
  final summaries = summarizePeriods(snapshot, periods);
  return [
    for (var i = 0; i < count; i++) MonthlyResult(periods[i], summaries[i]),
  ];
}
