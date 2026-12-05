import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_dialog.dart';
import '../../../core/widgets/app_feedback.dart';
import '../../../core/widgets/app_text_field.dart';
import '../../../shared/data/shop_snapshot.dart';
import '../../../shared/providers/shop_providers.dart';
import '../../../shared/sync/business_operations.dart';
import '../../../shared/widgets/operation_submit.dart';
import '../../../shared/widgets/page_layout.dart';
import '../../stock/domain/stock_rules.dart';
import '../../stock/presentation/product_picker.dart';

/// Pointage : 1. produit, 2. quantité théorique, 3. quantité comptée,
/// 4. écart, 5. confirmation, 6. enregistrement (`inventory.validate`).
class StockCountPage extends ConsumerStatefulWidget {
  const StockCountPage({this.initialProductId, super.key});

  final String? initialProductId;

  @override
  ConsumerState<StockCountPage> createState() => _StockCountPageState();
}

class _StockCountPageState extends ConsumerState<StockCountPage> {
  final _formKey = GlobalKey<FormState>();
  final Map<String, TextEditingController> _counted = {};
  String? _productId;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _productId = widget.initialProductId;
  }

  @override
  void dispose() {
    for (final controller in _counted.values) {
      controller.dispose();
    }
    super.dispose();
  }

  TextEditingController _controller(String variantId) =>
      _counted.putIfAbsent(variantId, TextEditingController.new);

  List<CountLine> _lines(ShopSnapshot snapshot) => [
    for (final variant in snapshot.variantsOf(_productId ?? ''))
      if (variant.isActive)
        if (AppFormat.parseNumber(_controller(variant.id).text) case final c?)
          CountLine(
            variantId: variant.id,
            expected: snapshot.quantityOfVariant(variant.id),
            counted: c,
          ),
  ];

  Future<void> _save(ShopSnapshot snapshot) async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final lines = _lines(snapshot);
    if (lines.isEmpty) {
      AppSnackbar.error(context, 'Saisissez au moins une quantité comptée.');
      return;
    }
    final adjustments = lines.where((line) => line.needsAdjustment).length;
    final confirmed = await showAppConfirmDialog(
      context,
      title: 'Valider le pointage',
      message: adjustments == 0
          ? 'Les quantités comptées correspondent au stock. Le pointage sera '
                'enregistré sans ajustement.'
          : '$adjustments ajustement(s) seront enregistré(s) et tracé(s) dans '
                'les mouvements.',
      confirmLabel: 'Valider',
      details: Column(
        children: [
          for (final line in lines)
            Row(
              children: [
                Expanded(
                  child: Text(snapshot.variants[line.variantId]?.label ?? ''),
                ),
                Text(
                  '${AppFormat.quantity(line.expected)} → '
                  '${AppFormat.quantity(line.counted)} '
                  '(${AppFormat.signedQuantity(line.difference)})',
                ),
              ],
            ),
        ],
      ),
    );
    if (!confirmed || !mounted) return;
    setState(() => _saving = true);
    await submitOperation(
      context,
      ref,
      BusinessOperations.stockCount(
        countedByVariant: {for (final l in lines) l.variantId: l.counted},
        expectedQuantities: {for (final l in lines) l.variantId: l.expected},
      ),
      successMessage: 'Pointage enregistré.',
      thenGo: '/stock/$_productId',
    );
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppAsyncView(
      value: ref.watch(shopSnapshotProvider),
      builder: (snapshot) {
        final sizes = [
          for (final v in snapshot.variantsOf(_productId ?? ''))
            if (v.isActive) v,
        ];
        return PageLayout(
          title: 'Pointage du stock',
          subtitle: 'Comptez les articles puis comparez au stock théorique.',
          backTo: '/mouvements',
          maxWidth: AppSpacing.formMaxWidth,
          children: [
            Form(
              key: _formKey,
              child: AppCard(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: AppSpacing.md,
                  children: [
                    ProductPickerField(
                      snapshot: snapshot,
                      productId: _productId,
                      onChanged: (id) => setState(() => _productId = id),
                    ),
                    for (final variant in sizes)
                      _CountRow(
                        label: variant.isDefault ? 'Quantité' : variant.label,
                        expected: snapshot.quantityOfVariant(variant.id),
                        controller: _controller(variant.id),
                        fieldKey: ValueKey('count-${variant.id}'),
                        onChanged: () => setState(() {}),
                      ),
                    if (sizes.isNotEmpty) ...[
                      Text(
                        'Laissez vide une variante non comptée.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: AppColors.textMuted,
                        ),
                      ),
                      AppButton(
                        key: const ValueKey('save-count'),
                        label: 'Valider le pointage',
                        icon: Icons.fact_check_outlined,
                        isLoading: _saving,
                        onPressed: () => _save(snapshot),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _CountRow extends StatelessWidget {
  const _CountRow({
    required this.label,
    required this.expected,
    required this.controller,
    required this.fieldKey,
    required this.onChanged,
  });

  final String label;
  final num expected;
  final TextEditingController controller;
  final Key fieldKey;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final counted = AppFormat.parseNumber(controller.text);
    final line = counted == null
        ? null
        : CountLine(variantId: '', expected: expected, counted: counted);
    final difference = line?.difference ?? 0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 460;
        final info = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: Theme.of(context).textTheme.titleSmall),
            Text('Théorique : ${AppFormat.quantity(expected)}'),
            if (line != null)
              Text(
                'Écart : ${AppFormat.signedQuantity(difference)}',
                key: ValueKey('diff-$label'),
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: difference == 0
                      ? AppColors.success
                      : difference < 0
                      ? AppColors.danger
                      : AppColors.info,
                ),
              ),
          ],
        );
        final field = AppTextField.quantity(
          key: fieldKey,
          label: 'Compté',
          controller: controller,
          isRequired: false,
          allowZero: true,
          onChanged: (_) => onChanged(),
        );
        if (narrow) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              info,
              const SizedBox(height: AppSpacing.sm),
              field,
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: info),
            const SizedBox(width: AppSpacing.md),
            SizedBox(width: 180, child: field),
          ],
        );
      },
    );
  }
}
