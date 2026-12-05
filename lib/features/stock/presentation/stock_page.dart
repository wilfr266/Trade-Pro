import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_empty_state.dart';
import '../../../core/widgets/app_feedback.dart';
import '../../../shared/providers/shop_providers.dart';
import '../../../shared/widgets/page_layout.dart';
import '../application/stock_catalog.dart';
import 'product_archive.dart';
import 'product_card.dart';

enum _CatalogView { grid, list }

/// Catalogue illustré : synthèse, recherche, filtres, tri, grille de photos
/// ou liste, construits à la demande.
class StockPage extends ConsumerStatefulWidget {
  const StockPage({super.key});

  @override
  ConsumerState<StockPage> createState() => _StockPageState();
}

class _StockPageState extends ConsumerState<StockPage> {
  String _query = '';
  String? _categoryId;
  StockAvailability _availability = StockAvailability.all;
  StockSort _sort = StockSort.name;
  _CatalogView _view = _CatalogView.grid;

  @override
  Widget build(BuildContext context) {
    return AppAsyncView(
      value: ref.watch(shopSnapshotProvider),
      onRetry: () => ref.invalidate(shopSnapshotProvider),
      builder: (snapshot) {
        final all = stockRows(snapshot);
        final rows = stockRows(
          snapshot,
          query: _query,
          categoryId: _categoryId,
          availability: _availability,
          sort: _sort,
        );
        final categories = [
          for (final category in snapshot.categories.values)
            (category.id, category.name),
        ]..sort((a, b) => a.$2.toLowerCase().compareTo(b.$2.toLowerCase()));
        String? categoryOf(String? id) => snapshot.categories[id]?.name;
        void open(String id) => context.go('/stock/$id');

        final outCount = all.where((r) => r.totalQuantity <= 0).length;
        final lowCount = all
            .where((r) => r.isLowStock && r.totalQuantity > 0)
            .length;
        final value = all.fold<num>(0, (sum, r) => sum + r.stockValue);
        final archivedCount = archivedProducts(snapshot).length;

        Widget? sliver;
        if (all.isNotEmpty && rows.isNotEmpty) {
          sliver = _view == _CatalogView.grid
              ? SliverLayoutBuilder(
                  builder: (context, constraints) {
                    final layout = ProductGridLayout.of(
                      context,
                      constraints.crossAxisExtent,
                    );
                    return SliverGrid.builder(
                      gridDelegate: layout.delegate(),
                      itemCount: rows.length,
                      itemBuilder: (context, index) {
                        final row = rows[index];
                        return ProductGridCard(
                          key: ValueKey('product-${row.product.id}'),
                          row: row,
                          categoryName: categoryOf(row.product.categoryId),
                          onTap: () => open(row.product.id),
                        );
                      },
                    );
                  },
                )
              : DecoratedSliver(
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
                    border: Border.all(color: AppColors.border),
                    boxShadow: AppShadows.card,
                  ),
                  sliver: SliverList.separated(
                    itemCount: rows.length,
                    separatorBuilder: (_, _) =>
                        const Divider(height: 1, indent: 88),
                    itemBuilder: (context, index) {
                      final row = rows[index];
                      return ProductListRow(
                        key: ValueKey('product-${row.product.id}'),
                        row: row,
                        categoryName: categoryOf(row.product.categoryId),
                        onTap: () => open(row.product.id),
                      );
                    },
                  ),
                );
        }

        return PageLayout(
          title: 'Catalogue',
          subtitle: all.isEmpty
              ? null
              : '${rows.length} produit(s) affiché(s) sur ${all.length}',
          actions: [
            AppButton(
              key: const ValueKey('catalog-settings'),
              label: 'Catégories et unités',
              icon: Icons.category_outlined,
              variant: AppButtonVariant.secondary,
              onPressed: () => context.go('/stock/organisation'),
            ),
            if (archivedCount > 0)
              AppButton(
                key: const ValueKey('archived-products'),
                label: 'Produits supprimés ($archivedCount)',
                icon: Icons.inventory_2_outlined,
                variant: AppButtonVariant.secondary,
                onPressed: () => context.go('/stock/supprimes'),
              ),
            AppButton(
              label: 'Ajouter un produit',
              icon: Icons.add,
              onPressed: () => context.go('/stock/nouveau'),
            ),
          ],
          sliver: sliver,
          children: [
            if (all.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: AppSpacing.xxl),
                child: AppEmptyState(
                  icon: Icons.inventory_2_outlined,
                  title: 'Aucun produit',
                  message:
                      'Ajoutez votre premier produit, puis enregistrez une '
                      'entrée de marchandises.',
                ),
              )
            else ...[
              _Summary(
                products: all.length,
                low: lowCount,
                out: outCount,
                value: value,
                onFilter: (availability) =>
                    setState(() => _availability = availability),
              ),
              const SizedBox(height: AppSpacing.lg),
              CatalogFilterBar(
                categories: categories,
                categoryId: _categoryId,
                availability: _availability,
                sort: _sort,
                onQuery: (value) => setState(() => _query = value),
                onCategory: (value) => setState(() => _categoryId = value),
                onAvailability: (value) =>
                    setState(() => _availability = value),
                onSort: (value) => setState(() => _sort = value),
                trailing: _ViewToggle(
                  view: _view,
                  onChanged: (view) => setState(() => _view = view),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              if (rows.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: AppSpacing.xl),
                  child: AppEmptyState(
                    icon: Icons.search_off,
                    title: 'Aucun résultat',
                    message: 'Modifiez la recherche ou les filtres.',
                  ),
                ),
            ],
          ],
        );
      },
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({
    required this.products,
    required this.low,
    required this.out,
    required this.value,
    required this.onFilter,
  });

  final int products;
  final int low;
  final int out;
  final num value;
  final ValueChanged<StockAvailability> onFilter;

  @override
  Widget build(BuildContext context) {
    final items = [
      (
        'Produits',
        '$products',
        Icons.inventory_2_outlined,
        AppTone.brand,
        StockAvailability.all,
      ),
      (
        'Stock faible',
        '$low',
        Icons.warning_amber_rounded,
        low > 0 ? AppTone.warning : AppTone.neutral,
        StockAvailability.low,
      ),
      (
        'En rupture',
        '$out',
        Icons.remove_circle_outline,
        out > 0 ? AppTone.danger : AppTone.neutral,
        StockAvailability.out,
      ),
      (
        'Valeur du stock',
        AppFormat.money(value),
        Icons.account_balance_wallet_outlined,
        AppTone.info,
        null,
      ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth < 600 ? 2 : 4;
        const spacing = AppSpacing.sm + 4;
        final width =
            (constraints.maxWidth - spacing * (columns - 1)) / columns;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final (label, value, icon, tone, filter) in items)
              SizedBox(
                width: width,
                child: _SummaryTile(
                  label: label,
                  value: value,
                  icon: icon,
                  tone: tone,
                  onTap: filter == null ? null : () => onFilter(filter),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _SummaryTile extends StatelessWidget {
  const _SummaryTile({
    required this.label,
    required this.value,
    required this.icon,
    required this.tone,
    this.onTap,
  });

  final String label;
  final String value;
  final IconData icon;
  final AppTone tone;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(AppSpacing.radius),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppSpacing.radius),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppSpacing.radius),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: tone.background,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 20, color: tone.foreground),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        value,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: AppColors.navy,
                        ),
                      ),
                    ),
                    Text(
                      label,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: AppColors.textMuted,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ViewToggle extends StatelessWidget {
  const _ViewToggle({required this.view, required this.onChanged});

  final _CatalogView view;
  final ValueChanged<_CatalogView> onChanged;

  @override
  Widget build(BuildContext context) {
    final grid = view == _CatalogView.grid;
    return IconButton.outlined(
      key: const ValueKey('catalog-view'),
      tooltip: grid ? 'Afficher en liste' : 'Afficher en grille',
      style: IconButton.styleFrom(
        minimumSize: const Size.square(AppSpacing.touchTarget + 8),
        backgroundColor: AppColors.surface,
        side: const BorderSide(color: AppColors.borderStrong),
      ),
      icon: Icon(
        grid ? Icons.view_list_outlined : Icons.grid_view_rounded,
        color: AppColors.navy,
      ),
      onPressed: () => onChanged(grid ? _CatalogView.list : _CatalogView.grid),
    );
  }
}
