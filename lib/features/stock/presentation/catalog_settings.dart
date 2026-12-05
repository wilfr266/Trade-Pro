import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_dialog.dart';
import '../../../core/widgets/app_empty_state.dart';
import '../../../core/widgets/app_feedback.dart';
import '../../../core/widgets/app_text_field.dart';
import '../../../shared/data/shop_snapshot.dart';
import '../../../shared/models/shop_models.dart';
import '../../../shared/providers/shop_providers.dart';
import '../../../shared/sync/business_operations.dart';
import '../../../shared/widgets/operation_submit.dart';
import '../../../shared/widgets/page_layout.dart';

/// Suggestions d'unités : simples raccourcis de saisie, jamais imposés.
/// (nom, abréviation, décimales autorisées)
const unitSuggestions = <(String, String, int)>[
  ('Pièce', 'pc', 0),
  ('Unité', 'u', 0),
  ('Bouteille', 'btl', 0),
  ('Carton', 'ctn', 0),
  ('Pack', 'pack', 0),
  ('Caisse', 'cs', 0),
  ('Sac', 'sac', 0),
  ('Paire', 'paire', 0),
  ('Douzaine', 'dz', 0),
  ('Kilogramme', 'kg', 3),
  ('Gramme', 'g', 0),
  ('Litre', 'L', 3),
  ('Millilitre', 'mL', 0),
  ('Mètre', 'm', 2),
  ('Centimètre', 'cm', 0),
];

/// Produits (actifs ou non) rattachés à une catégorie / une unité.
int productsInCategory(ShopSnapshot snapshot, String categoryId) =>
    snapshot.products.values.where((p) => p.categoryId == categoryId).length;

int productsWithUnit(ShopSnapshot snapshot, String unitId) =>
    snapshot.products.values.where((p) => p.unitId == unitId).length;

/// Crée (ou renomme) une catégorie. Retourne (identifiant, nom) si enregistrée.
Future<(String, String)?> editCategory(
  BuildContext context,
  WidgetRef ref,
  ShopSnapshot snapshot, {
  ProductCategory? category,
}) async {
  final name = await showDialog<String>(
    context: context,
    builder: (_) => _NameDialog(
      title: category == null ? 'Nouvelle catégorie' : 'Renommer la catégorie',
      label: 'Nom de la catégorie',
      hint: 'Ex. : Boissons, Outillage, Téléphones…',
      initial: category?.name,
      taken: {
        for (final c in snapshot.categories.values)
          if (c.id != category?.id && c.isActive) c.name.toLowerCase(),
      },
    ),
  );
  if (name == null || !context.mounted) return null;
  final operation = BusinessOperations.upsertCategory(
    id: category?.id,
    name: name,
    isActive: category == null ? true : null,
  );
  final saved = await submitOperation(
    context,
    ref,
    operation,
    successMessage: category == null
        ? 'Catégorie « $name » créée.'
        : 'Catégorie renommée.',
  );
  return saved ? (operation.entityId, name) : null;
}

/// Crée (ou modifie) une unité de mesure. Retourne l'unité enregistrée
/// (en attente d'envoi), utilisable immédiatement par l'appelant.
Future<ProductUnit?> editUnit(
  BuildContext context,
  WidgetRef ref,
  ShopSnapshot snapshot, {
  ProductUnit? unit,
}) async {
  final result = await showDialog<(String, String, int)>(
    context: context,
    builder: (_) => _UnitDialog(
      unit: unit,
      taken: {
        for (final u in snapshot.units.values)
          if (u.id != unit?.id && u.isActive) u.name.toLowerCase(),
      },
    ),
  );
  if (result == null || !context.mounted) return null;
  final (name, abbreviation, decimals) = result;
  final operation = BusinessOperations.upsertUnit(
    id: unit?.id,
    name: name,
    abbreviation: abbreviation,
    decimalPlaces: decimals,
    isActive: unit == null ? true : null,
  );
  final saved = await submitOperation(
    context,
    ref,
    operation,
    successMessage: unit == null ? 'Unité « $name » créée.' : 'Unité modifiée.',
  );
  return saved
      ? ProductUnit(
          id: operation.entityId,
          name: name,
          abbreviation: abbreviation,
          decimalPlaces: decimals,
          syncState: SyncState.pending,
        )
      : null;
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({
    required this.title,
    required this.label,
    required this.taken,
    this.hint,
    this.initial,
  });

  final String title;
  final String label;
  final String? hint;
  final String? initial;
  final Set<String> taken;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  final _formKey = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    if (_formKey.currentState?.validate() ?? false) {
      Navigator.of(context).pop(_name.text.trim());
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppDialog(
      title: widget.title,
      content: Form(
        key: _formKey,
        child: AppTextField(
          key: const ValueKey('dialog-name'),
          label: widget.label,
          hint: widget.hint,
          controller: _name,
          isRequired: true,
          autofocus: true,
          validator: (value) {
            final text = value?.trim() ?? '';
            if (text.isEmpty) return 'Ce champ est obligatoire.';
            if (text.length > 60) return '60 caractères au maximum.';
            if (widget.taken.contains(text.toLowerCase())) {
              return 'Ce nom existe déjà.';
            }
            return null;
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Annuler'),
        ),
        AppButton(
          key: const ValueKey('dialog-save'),
          label: 'Enregistrer',
          onPressed: _submit,
        ),
      ],
    );
  }
}

class _UnitDialog extends StatefulWidget {
  const _UnitDialog({required this.taken, this.unit});

  final ProductUnit? unit;
  final Set<String> taken;

  @override
  State<_UnitDialog> createState() => _UnitDialogState();
}

class _UnitDialogState extends State<_UnitDialog> {
  final _formKey = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.unit?.name);
  late final _abbreviation = TextEditingController(
    text: widget.unit?.abbreviation,
  );
  late int _decimals = widget.unit?.decimalPlaces ?? 0;

  @override
  void dispose() {
    _name.dispose();
    _abbreviation.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final name = _name.text.trim();
    final abbreviation = _abbreviation.text.trim().isEmpty
        ? name
        : _abbreviation.text.trim();
    Navigator.of(context).pop((name, abbreviation, _decimals));
  }

  @override
  Widget build(BuildContext context) {
    final suggestions = [
      for (final s in unitSuggestions)
        if (!widget.taken.contains(s.$1.toLowerCase())) s,
    ];
    return AppDialog(
      title: widget.unit == null ? 'Nouvelle unité' : 'Modifier l’unité',
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppSpacing.md,
          children: [
            if (widget.unit == null && suggestions.isNotEmpty) ...[
              const Text(
                'Suggestions (facultatives) :',
                style: TextStyle(color: AppColors.textMuted),
              ),
              Wrap(
                spacing: AppSpacing.xs,
                runSpacing: AppSpacing.xs,
                children: [
                  for (final (name, abbreviation, decimals) in suggestions)
                    ActionChip(
                      key: ValueKey('unit-suggestion-$abbreviation'),
                      label: Text(name),
                      onPressed: () => setState(() {
                        _name.text = name;
                        _abbreviation.text = abbreviation;
                        _decimals = decimals;
                      }),
                    ),
                ],
              ),
            ],
            AppTextField(
              key: const ValueKey('unit-name'),
              label: 'Nom de l’unité',
              hint: 'Ex. : Bouteille, Sac, Mètre',
              controller: _name,
              isRequired: true,
              validator: (value) {
                final text = value?.trim() ?? '';
                if (text.isEmpty) return 'Ce champ est obligatoire.';
                if (text.length > 60) return '60 caractères au maximum.';
                if (widget.taken.contains(text.toLowerCase())) {
                  return 'Cette unité existe déjà.';
                }
                return null;
              },
            ),
            AppTextField(
              key: const ValueKey('unit-abbreviation'),
              label: 'Abréviation',
              hint: 'Ex. : btl, sac, m',
              controller: _abbreviation,
              validator: (value) => (value?.trim().length ?? 0) > 12
                  ? '12 caractères au maximum.'
                  : null,
            ),
            DropdownButtonFormField<int>(
              key: ValueKey('unit-decimals-$_decimals'),
              initialValue: _decimals,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Quantités',
                helperText: 'Ex. : 2,5 m de câble → décimales autorisées.',
              ),
              items: const [
                DropdownMenuItem(value: 0, child: Text('Entières (1, 2, 3…)')),
                DropdownMenuItem(value: 1, child: Text('1 décimale (2,5)')),
                DropdownMenuItem(value: 2, child: Text('2 décimales (2,25)')),
                DropdownMenuItem(value: 3, child: Text('3 décimales (1,250)')),
              ],
              onChanged: (value) => setState(() => _decimals = value ?? 0),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Annuler'),
        ),
        AppButton(
          key: const ValueKey('dialog-save'),
          label: 'Enregistrer',
          onPressed: _submit,
        ),
      ],
    );
  }
}

/// Catégories et unités du commerçant : création, renommage, suppression
/// (masquage) des éléments qu'aucun produit n'utilise.
class CatalogSettingsPage extends ConsumerWidget {
  const CatalogSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return AppAsyncView(
      value: ref.watch(shopSnapshotProvider),
      builder: (snapshot) {
        final categories = snapshot.activeCategories;
        final units = snapshot.activeUnits;
        return PageLayout(
          title: 'Catégories et unités',
          subtitle: 'Organisez votre catalogue selon votre commerce.',
          backTo: '/stock',
          children: [
            _Section(
              key: const ValueKey('categories-section'),
              title: 'Catégories',
              addKey: 'add-category',
              addLabel: 'Nouvelle catégorie',
              onAdd: () => editCategory(context, ref, snapshot),
              empty: const AppEmptyState(
                icon: Icons.category_outlined,
                title: 'Aucune catégorie',
                message:
                    'Créez les familles de produits de votre commerce '
                    '(ex. : Boissons, Outillage, Téléphones).',
              ),
              rows: [
                for (final category in categories)
                  _Row(
                    key: ValueKey('category-row-${category.id}'),
                    title: category.name,
                    subtitle:
                        '${productsInCategory(snapshot, category.id)} produit(s)',
                    pending: category.syncState == SyncState.pending,
                    onEdit: () => editCategory(
                      context,
                      ref,
                      snapshot,
                      category: category,
                    ),
                    deleteKey: 'delete-category-${category.id}',
                    usedBy: productsInCategory(snapshot, category.id),
                    onDelete: () => _delete(
                      context,
                      ref,
                      name: category.name,
                      operation: BusinessOperations.upsertCategory(
                        id: category.id,
                        isActive: false,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            _Section(
              key: const ValueKey('units-section'),
              title: 'Unités de mesure',
              addKey: 'add-unit',
              addLabel: 'Nouvelle unité',
              onAdd: () => editUnit(context, ref, snapshot),
              empty: const AppEmptyState(
                icon: Icons.straighten,
                title: 'Aucune unité',
                message:
                    'Sans unité, les quantités sont comptées à la pièce. '
                    'Ajoutez celles de votre commerce (bouteille, sac, mètre…).',
              ),
              rows: [
                for (final unit in units)
                  _Row(
                    key: ValueKey('unit-row-${unit.id}'),
                    title: '${unit.name} (${unit.abbreviation})',
                    subtitle:
                        '${unit.decimalPlaces == 0 ? 'Quantités entières' : '${unit.decimalPlaces} décimale(s)'}'
                        ' · ${productsWithUnit(snapshot, unit.id)} produit(s)',
                    pending: unit.syncState == SyncState.pending,
                    onEdit: () => editUnit(context, ref, snapshot, unit: unit),
                    deleteKey: 'delete-unit-${unit.id}',
                    usedBy: productsWithUnit(snapshot, unit.id),
                    onDelete: () => _delete(
                      context,
                      ref,
                      name: unit.name,
                      operation: BusinessOperations.upsertUnit(
                        id: unit.id,
                        isActive: false,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref, {
    required String name,
    required PendingOperation operation,
  }) async {
    final confirmed = await showAppConfirmDialog(
      context,
      title: 'Supprimer « $name » ?',
      message:
          'Elle ne sera plus proposée. Aucun produit ne l’utilise ; '
          'l’historique reste intact.',
      confirmLabel: 'Supprimer',
      isDestructive: true,
    );
    if (!confirmed || !context.mounted) return;
    await submitOperation(
      context,
      ref,
      operation,
      successMessage: '« $name » supprimée.',
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.addKey,
    required this.addLabel,
    required this.onAdd,
    required this.rows,
    required this.empty,
    super.key,
  });

  final String title;
  final String addKey;
  final String addLabel;
  final VoidCallback onAdd;
  final List<Widget> rows;
  final Widget empty;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppSectionHeader(
            title: title,
            action: AppButton(
              key: ValueKey(addKey),
              label: addLabel,
              icon: Icons.add,
              variant: AppButtonVariant.secondary,
              onPressed: onAdd,
            ),
          ),
          if (rows.isEmpty)
            empty
          else
            for (final (index, row) in rows.indexed) ...[
              if (index > 0) const Divider(height: 1),
              row,
            ],
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.title,
    required this.subtitle,
    required this.onEdit,
    required this.onDelete,
    required this.deleteKey,
    required this.usedBy,
    this.pending = false,
    super.key,
  });

  final String title;
  final String subtitle;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final String deleteKey;
  final int usedBy;
  final bool pending;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.titleSmall,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  pending ? '$subtitle · en attente d’envoi' : subtitle,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: pending ? AppColors.warning : AppColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Modifier',
            icon: const Icon(Icons.edit_outlined),
            onPressed: onEdit,
          ),
          IconButton(
            key: ValueKey(deleteKey),
            tooltip: usedBy > 0
                ? 'Utilisée par $usedBy produit(s) : suppression impossible'
                : 'Supprimer',
            icon: const Icon(Icons.delete_outline),
            color: AppColors.danger,
            onPressed: usedBy > 0
                ? () => AppSnackbar.error(
                    context,
                    'Utilisée par $usedBy produit(s) : changez d’abord '
                    'leur catégorie ou leur unité.',
                  )
                : onDelete,
          ),
        ],
      ),
    );
  }
}
