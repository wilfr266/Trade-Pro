import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_feedback.dart';
import '../../../core/widgets/app_inputs.dart';
import '../../../shared/providers/clock_provider.dart';
import '../../../shared/providers/shop_providers.dart';
import '../../../shared/widgets/page_layout.dart';
import '../application/monthly_report_pdf.dart';
import '../application/snapshot_financials.dart';
import '../domain/report_period.dart';
import 'financial_panel.dart';

class ReportsPage extends ConsumerStatefulWidget {
  const ReportsPage({super.key});

  @override
  ConsumerState<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends ConsumerState<ReportsPage> {
  late int _year;
  late int _month;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _year = now.year;
    _month = now.month;
  }

  @override
  Widget build(BuildContext context) {
    final now = ref.watch(clockProvider)();
    return AppAsyncView(
      value: ref.watch(shopSnapshotProvider),
      builder: (snapshot) {
        final period = ReportPeriod.month(_year, _month);
        final summary = summarizeSnapshot(snapshot, period);
        final history = monthlyHistory(snapshot, now);
        return PageLayout(
          title: 'Bilans',
          actions: [
            AppButton(
              label: 'Bilan du jour',
              icon: Icons.today,
              variant: AppButtonVariant.secondary,
              onPressed: () => context.go('/bilans/jour'),
            ),
          ],
          children: [
            Row(
              children: [
                SizedBox(
                  width: 120,
                  child: DropdownButtonFormField<int>(
                    key: const ValueKey('report-month'),
                    initialValue: _month,
                    decoration: const InputDecoration(labelText: 'Mois'),
                    items: [
                      for (var month = 1; month <= 12; month++)
                        DropdownMenuItem(
                          value: month,
                          child: Text(
                            AppFormat.shortMonth(
                              ReportPeriod.month(_year, month).from,
                            ),
                          ),
                        ),
                    ],
                    onChanged: (value) =>
                        setState(() => _month = value ?? _month),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                SizedBox(
                  width: 140,
                  child: DropdownButtonFormField<int>(
                    key: const ValueKey('report-year'),
                    initialValue: _year,
                    decoration: const InputDecoration(labelText: 'Année'),
                    items: [
                      for (var year = now.year; year >= now.year - 10; year--)
                        DropdownMenuItem(value: year, child: Text('$year')),
                    ],
                    onChanged: (value) =>
                        setState(() => _year = value ?? _year),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            AppSectionHeader(
              title: 'Bilan du mois — ${AppFormat.monthYear(period.from)}',
            ),
            FinancialPanel(summary: summary),
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                AppButton(
                  key: const ValueKey('generate-monthly-pdf'),
                  label: 'Télécharger le PDF',
                  icon: Icons.picture_as_pdf_outlined,
                  onPressed: () async {
                    final logoFile = snapshot.settings.logoUrl == null
                        ? null
                        : File(snapshot.settings.logoUrl!);
                    final logoBytes = await logoFile?.readAsBytes();
                    final file = await MonthlyReportPdf.generate(
                      snapshot: snapshot,
                      period: period,
                      logoBytes: logoBytes,
                    );
                    if (!context.mounted) return;
                    AppSnackbar.show(
                      context,
                      'PDF enregistré : ${file.path.split(Platform.pathSeparator).last}',
                    );
                  },
                ),
                const SizedBox(width: AppSpacing.sm),
                AppButton(
                  key: const ValueKey('share-monthly-pdf'),
                  label: 'Partager',
                  icon: Icons.share_outlined,
                  variant: AppButtonVariant.secondary,
                  onPressed: () async {
                    final logoFile = snapshot.settings.logoUrl == null
                        ? null
                        : File(snapshot.settings.logoUrl!);
                    final logoBytes = await logoFile?.readAsBytes();
                    final file = await MonthlyReportPdf.generate(
                      snapshot: snapshot,
                      period: period,
                      logoBytes: logoBytes,
                    );
                    await MonthlyReportPdf.share(file);
                  },
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xl),
            const AppSectionHeader(title: 'Mois précédents'),
            AppCard(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
              child: Column(
                children: [
                  for (final month in history.skip(1))
                    ListTile(
                      title: Text(AppFormat.monthYear(month.period.from)),
                      subtitle: Text(
                        'Ventes ${AppFormat.money(month.summary.revenue)} · '
                        'Dépenses ${AppFormat.money(month.summary.expenses)}',
                      ),
                      trailing: Text(
                        AppFormat.money(month.summary.netProfit),
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: month.summary.netProfitCents < 0
                              ? AppColors.danger
                              : AppColors.success,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            const Text(
              'Montant à droite : bénéfice net estimé du mois. '
              'La valeur du stock n’est pas un bénéfice.',
              style: TextStyle(color: AppColors.textMuted),
            ),
          ],
        );
      },
    );
  }
}

/// Gains d'une journée choisie.
class DayReportPage extends ConsumerStatefulWidget {
  const DayReportPage({super.key});

  @override
  ConsumerState<DayReportPage> createState() => _DayReportPageState();
}

class _DayReportPageState extends ConsumerState<DayReportPage> {
  DateTime? _day;

  @override
  Widget build(BuildContext context) {
    final today = ref.watch(clockProvider)();
    final day = _day ?? today;
    return AppAsyncView(
      value: ref.watch(shopSnapshotProvider),
      builder: (snapshot) {
        final summary = summarizeSnapshot(snapshot, ReportPeriod.day(day));
        return PageLayout(
          title: 'Gains de la journée',
          subtitle: AppFormat.longDate(day),
          backTo: '/bilans',
          children: [
            SizedBox(
              width: 320,
              child: AppDatePicker(
                label: 'Date',
                value: day,
                lastDate: today,
                onChanged: (value) => setState(() => _day = value),
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            FinancialPanel(summary: summary),
            const SizedBox(height: AppSpacing.sm),
            Text(
              '${summary.salesCount} vente(s) ce jour-là.',
              style: const TextStyle(color: AppColors.textMuted),
            ),
          ],
        );
      },
    );
  }
}
