/// Calculs financiers de la boutique, identiques à `public.financial_summary`.
///
/// - Chiffre d'affaires : ventes validées non annulées (après remise) moins
///   les retours de la période.
/// - Coût des marchandises vendues : quantités × coût historique de la ligne.
/// - Bénéfice brut = CA − coût ; bénéfice net estimé = brut − dépenses.
/// - Trésorerie = encaissements − remboursements − achats payés − dépenses.
///
/// Les montants sont manipulés en centimes entiers pour éviter les erreurs
/// d'arrondi des nombres flottants.
library;

int toCents(num amount) => (amount * 100).round();

double fromCents(int cents) => cents / 100;

class SaleLineFigures {
  const SaleLineFigures({required this.quantity, required this.unitCost});

  final num quantity;
  final num unitCost;

  int get costCents => toCents(quantity * unitCost);
}

class SaleFigures {
  const SaleFigures({
    required this.date,
    required this.totalAmount,
    required this.lines,
    this.balanceDue = 0,
    this.isCancelled = false,
  });

  /// Date calendaire de la vente dans le fuseau de la boutique.
  final DateTime date;

  /// Montant après remise.
  final num totalAmount;
  final List<SaleLineFigures> lines;
  final num balanceDue;
  final bool isCancelled;
}

class ReturnFigures {
  const ReturnFigures({
    required this.date,
    required this.amount,
    required this.restockedCost,
  });

  final DateTime date;
  final num amount;

  /// Coût historique des articles remis en stock (0 si non remis en stock).
  final num restockedCost;
}

enum CashFlowKind { customerReceipt, refund, purchasePayment }

class CashFlow {
  const CashFlow({
    required this.date,
    required this.amount,
    required this.kind,
  });

  final DateTime date;
  final num amount;
  final CashFlowKind kind;
}

class ExpenseFigures {
  const ExpenseFigures({
    required this.date,
    required this.amount,
    this.isCancelled = false,
  });

  final DateTime date;
  final num amount;
  final bool isCancelled;
}

class FinancialSummary {
  const FinancialSummary({
    required this.salesCount,
    required this.revenueCents,
    required this.costOfGoodsSoldCents,
    required this.expensesCents,
    required this.cashInCents,
    required this.refundsCents,
    required this.purchasesPaidCents,
    required this.unpaidCents,
  });

  final int salesCount;
  final int revenueCents;
  final int costOfGoodsSoldCents;
  final int expensesCents;
  final int cashInCents;
  final int refundsCents;
  final int purchasesPaidCents;
  final int unpaidCents;

  int get grossProfitCents => revenueCents - costOfGoodsSoldCents;

  int get netProfitCents => grossProfitCents - expensesCents;

  int get netCashFlowCents =>
      cashInCents - refundsCents - purchasesPaidCents - expensesCents;

  double get revenue => fromCents(revenueCents);
  double get costOfGoodsSold => fromCents(costOfGoodsSoldCents);
  double get grossProfit => fromCents(grossProfitCents);
  double get expenses => fromCents(expensesCents);
  double get netProfit => fromCents(netProfitCents);
  double get cashIn => fromCents(cashInCents);
  double get netCashFlow => fromCents(netCashFlowCents);
  double get unpaid => fromCents(unpaidCents);
}

class FinancialCalculator {
  const FinancialCalculator();

  FinancialSummary summarize({
    required DateTime from,
    required DateTime to,
    Iterable<SaleFigures> sales = const [],
    Iterable<ReturnFigures> returns = const [],
    Iterable<CashFlow> cashFlows = const [],
    Iterable<ExpenseFigures> expenses = const [],
  }) {
    // Même règle qu'avant (jour calendaire de la date, bornes incluses),
    // comparée par clé entière : construire une date locale par élément
    // coûtait plusieurs secondes avec un historique important.
    final fromKey = _dayKey(from);
    final toKey = _dayKey(to);
    bool inPeriod(DateTime date) {
      final key = _dayKey(date);
      return key >= fromKey && key <= toKey;
    }

    final periodSales = sales.where((s) => !s.isCancelled && inPeriod(s.date));
    final periodReturns = returns.where((r) => inPeriod(r.date));
    final periodFlows = cashFlows.where((f) => inPeriod(f.date));

    var revenue = 0;
    var cost = 0;
    var unpaid = 0;
    var count = 0;
    for (final sale in periodSales) {
      count++;
      revenue += toCents(sale.totalAmount);
      unpaid += toCents(sale.balanceDue);
      for (final line in sale.lines) {
        cost += line.costCents;
      }
    }
    for (final saleReturn in periodReturns) {
      revenue -= toCents(saleReturn.amount);
      cost -= toCents(saleReturn.restockedCost);
    }

    int flows(CashFlowKind kind) => periodFlows
        .where((flow) => flow.kind == kind)
        .fold(0, (sum, flow) => sum + toCents(flow.amount));

    return FinancialSummary(
      salesCount: count,
      revenueCents: revenue,
      costOfGoodsSoldCents: cost,
      expensesCents: expenses
          .where((e) => !e.isCancelled && inPeriod(e.date))
          .fold(0, (sum, e) => sum + toCents(e.amount)),
      cashInCents: flows(CashFlowKind.customerReceipt),
      refundsCents: flows(CashFlowKind.refund),
      purchasesPaidCents: flows(CashFlowKind.purchasePayment),
      unpaidCents: unpaid,
    );
  }

  static int _dayKey(DateTime value) =>
      value.year * 10000 + value.month * 100 + value.day;
}
