import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_card.dart';
import '../domain/financial_summary.dart';

/// Détail d'une période : bénéfice d'un côté, trésorerie de l'autre, pour ne
/// jamais confondre les deux.
class FinancialPanel extends StatelessWidget {
  const FinancialPanel({required this.summary, super.key});

  final FinancialSummary summary;

  @override
  Widget build(BuildContext context) {
    final profit = _Block(
      title: 'Ventes et bénéfices',
      lines: [
        _Row('Ventes réalisées', summary.revenue, key: 'fin-revenue'),
        _Row('Coût des marchandises vendues', _out(summary.costOfGoodsSold)),
        _Row(
          'Bénéfice brut',
          summary.grossProfit,
          strong: true,
          key: 'fin-gross',
        ),
        _Row('Dépenses', _out(summary.expenses)),
        _Row(
          'Bénéfice net estimé',
          summary.netProfit,
          strong: true,
          key: 'fin-net',
        ),
      ],
    );
    final cash = _Block(
      title: 'Argent encaissé',
      lines: [
        _Row('Montant encaissé', summary.cashIn, key: 'fin-cash-in'),
        _Row('Remboursements', _out(fromCents(summary.refundsCents))),
        _Row(
          'Marchandises payées',
          _out(fromCents(summary.purchasesPaidCents)),
        ),
        _Row('Dépenses payées', _out(summary.expenses)),
        _Row('Trésorerie nette', summary.netCashFlow, strong: true),
        _Row(
          'Reste à encaisser sur ces ventes',
          summary.unpaid,
          key: 'fin-unpaid',
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 800) {
          return Column(
            children: [
              profit,
              const SizedBox(height: AppSpacing.lg),
              cash,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: profit),
            const SizedBox(width: AppSpacing.lg),
            Expanded(child: cash),
          ],
        );
      },
    );
  }
}

/// Montant en sortie affiché négatif, sans « -0 ».
num _out(num amount) => amount == 0 ? 0 : -amount;

class _Row {
  const _Row(this.label, this.amount, {this.strong = false, this.key});

  final String label;
  final num amount;
  final bool strong;
  final String? key;
}

class _Block extends StatelessWidget {
  const _Block({required this.title, required this.lines});

  final String title;
  final List<_Row> lines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppCard(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: theme.textTheme.titleMedium),
          const SizedBox(height: AppSpacing.sm),
          for (final line in lines) ...[
            if (line.strong) const Divider(height: AppSpacing.md),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      line.label,
                      style: line.strong
                          ? theme.textTheme.titleSmall
                          : const TextStyle(color: AppColors.textMuted),
                    ),
                  ),
                  Text(
                    AppFormat.money(line.amount),
                    key: line.key == null ? null : ValueKey<String>(line.key!),
                    style:
                        (line.strong
                                ? theme.textTheme.titleMedium
                                : theme.textTheme.bodyLarge)
                            ?.copyWith(
                              fontWeight: line.strong ? FontWeight.w700 : null,
                              color: line.strong && line.amount < 0
                                  ? AppColors.danger
                                  : null,
                            ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
