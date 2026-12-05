import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_badge.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_empty_state.dart';
import '../../../core/widgets/app_feedback.dart';
import '../../../shared/providers/clock_provider.dart';
import '../../../shared/providers/shop_providers.dart';
import '../../../shared/widgets/page_layout.dart';
import '../../../shared/widgets/sync_indicators.dart';
import '../../reports/application/snapshot_financials.dart';
import '../../reports/domain/report_period.dart';

class ExpensesPage extends ConsumerWidget {
  const ExpensesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(clockProvider)();
    return AppAsyncView(
      value: ref.watch(shopSnapshotProvider),
      builder: (snapshot) {
        final expenses = snapshot.expenses.values.toList()
          ..sort((a, b) => b.date.compareTo(a.date));
        final month = summarizeSnapshot(
          snapshot,
          ReportPeriod.currentMonth(now),
        );
        return PageLayout(
          title: 'Dépenses',
          subtitle: 'Ce mois-ci : ${AppFormat.money(month.expenses)}',
          actions: [
            AppButton(
              label: 'Ajouter une dépense',
              icon: Icons.add,
              onPressed: () => context.go('/depenses/nouvelle'),
            ),
          ],
          children: [
            if (expenses.isEmpty)
              const AppEmptyState(
                icon: Icons.receipt_long_outlined,
                title: 'Aucune dépense',
                message:
                    'Enregistrez transport, loyer, électricité… pour obtenir '
                    'votre bénéfice net.',
              )
            else
              AppCard(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                child: Column(
                  children: [
                    for (final expense in expenses.take(200))
                      ListTile(
                        title: Text(
                          expense.label,
                          style: expense.isCancelled
                              ? const TextStyle(
                                  decoration: TextDecoration.lineThrough,
                                  color: AppColors.textMuted,
                                )
                              : null,
                        ),
                        subtitle: Text(
                          [
                            snapshot
                                    .expenseCategories[expense.categoryId]
                                    ?.name ??
                                'Autres',
                            AppFormat.date(expense.date),
                          ].join(' · '),
                        ),
                        trailing: Wrap(
                          spacing: AppSpacing.sm,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            PendingBadge(state: expense.syncState),
                            if (expense.isCancelled)
                              const AppBadge(label: 'Annulée'),
                            Text(
                              AppFormat.money(expense.amount),
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}
