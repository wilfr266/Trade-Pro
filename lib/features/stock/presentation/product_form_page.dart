import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_empty_state.dart';
import '../../../core/widgets/app_feedback.dart';
import '../../../core/widgets/app_inputs.dart';
import '../../../core/widgets/app_text_field.dart';
import '../../../shared/data/shop_snapshot.dart';
import '../../../shared/models/shop_models.dart';
import '../../../shared/providers/shop_providers.dart';
import '../../../shared/sync/business_operations.dart';
import '../../../shared/widgets/operation_submit.dart';
import '../../../shared/widgets/page_layout.dart';
import '../application/stock_catalog.dart';
import 'catalog_settings.dart';

/// Quantité de stock initial : obligatoire (0 accepté explicitement),
/// jamais négative, avec au plus [decimals] décimales (celles de l'unité du
/// produit ; 3 au maximum, précision de la base).
String? validateOpeningQuantity(String? value, {int decimals = 3}) {
  final error = AppTextField.validateNumber(
    value,
    isRequired: true,
    allowZero: true,
  );
  if (error != null) return error;
  final normalized = value!.trim().replaceAll(',', '.');
  final separator = normalized.indexOf('.');
  if (separator >= 0 && normalized.length - separator - 1 > decimals) {
    return decimals == 0
        ? 'Quantité entière attendue pour cette unité.'
        : decimals == 1
        ? '1 décimale au maximum.'
        : '$decimals décimales au maximum.';
  }
  return null;
}

class _SizeEdit {
  _SizeEdit({required this.variant, required String label})
    : label = TextEditingController(text: label),
      isActive = variant?.isActive ?? true;

  /// `null` : nouvelle variante.
  final ProductVariant? variant;
  final TextEditingController label;
  bool isActive;
}

/// Création d'un produit avec son stock initial (une seule validation), ou
/// modification d'un produit existant. Après la création, le stock évolue
/// uniquement par les mouvements (entrées, sorties, pointage).
class ProductFormPage extends ConsumerStatefulWidget {
  const ProductFormPage({this.productId, super.key});

  /// `null` : nouveau produit.
  final String? productId;

  @override
  ConsumerState<ProductFormPage> createState() => _ProductFormPageState();
}

class _ProductFormPageState extends ConsumerState<ProductFormPage> {
  final _formKey = GlobalKey<FormState>();
  final _nameAnchor = GlobalKey();
  final _name = TextEditingController();
  final _sku = TextEditingController();
  final _description = TextEditingController();
  final _purchase = TextEditingController();
  final _selling = TextEditingController();
  final _minimum = TextEditingController();
  final _newSizes = TextEditingController();
  final _sizes = <_SizeEdit>[];
  final _barcode = TextEditingController();
  final _brand = TextEditingController();

  /// Caractéristiques facultatives (libellé, valeur).
  final _attributes = <(TextEditingController, TextEditingController)>[];
  String? _unitId;

  /// Catégorie / unité créées depuis ce formulaire, affichées avant que la
  /// vue locale ne les contienne.
  (String, String)? _createdCategory;
  ProductUnit? _createdUnit;

  /// Stock initial d'un produit sans taille.
  final _standardQuantity = TextEditingController();

  /// Stock initial par taille saisie (clé : libellé en minuscules).
  final _sizeQuantities = <String, TextEditingController>{};
  String? _categoryId;
  bool _initialized = false;
  bool _saving = false;

  bool get _isNew => widget.productId == null;

  @override
  void dispose() {
    for (final controller in [
      _name,
      _sku,
      _description,
      _purchase,
      _selling,
      _minimum,
      _newSizes,
      _standardQuantity,
      _barcode,
      _brand,
      ..._sizeQuantities.values,
      for (final (label, value) in _attributes) ...[label, value],
    ]) {
      controller.dispose();
    }
    for (final size in _sizes) {
      size.label.dispose();
    }
    super.dispose();
  }

  /// « S, M, L » → [S, M, L] sans doublon.
  static List<String> parseSizes(String input) {
    final seen = <String>{};
    return [
      for (final raw in input.split(RegExp('[,;]')))
        if (raw.trim().isNotEmpty && seen.add(raw.trim().toLowerCase()))
          raw.trim(),
    ];
  }

  TextEditingController _quantityOf(String label) => _sizeQuantities
      .putIfAbsent(label.toLowerCase(), TextEditingController.new);

  /// Quantités saisies pour le stock initial, dans l'ordre des tailles
  /// (`null` : champ non renseigné, distinct de 0).
  List<(String label, num? quantity)> _openingLines() {
    final sizes = parseSizes(_newSizes.text);
    if (sizes.isEmpty) {
      return [('', AppFormat.parseNumber(_standardQuantity.text))];
    }
    return [
      for (final label in sizes)
        (label, AppFormat.parseNumber(_quantityOf(label).text)),
    ];
  }

  void _initialize(ShopSnapshot snapshot) {
    if (_initialized) return;
    _initialized = true;
    final product = snapshot.products[widget.productId];
    if (product == null) return;
    _name.text = product.name;
    _sku.text = product.sku ?? '';
    _description.text = product.description ?? '';
    _purchase.text = product.purchasePrice > 0
        ? '${product.purchasePrice.round()}'
        : '';
    _selling.text = product.sellingPrice > 0
        ? '${product.sellingPrice.round()}'
        : '';
    _minimum.text = product.minimumStock > 0
        ? AppFormat.quantity(product.minimumStock)
        : '';
    _categoryId = product.categoryId;
    _unitId = product.unitId;
    _barcode.text = product.barcode ?? '';
    _brand.text = product.brand ?? '';
    for (final attribute in product.attributes) {
      _attributes.add((
        TextEditingController(text: attribute.label),
        TextEditingController(text: attribute.value),
      ));
    }
    for (final variant in snapshot.variantsOf(product.id)) {
      _sizes.add(_SizeEdit(variant: variant, label: variant.label));
    }
  }

  String? _validateSizes(ShopSnapshot snapshot) {
    final labels = <String>{};
    for (final size in _sizes) {
      final label = size.label.text.trim();
      if (label.isEmpty) return 'Chaque variante doit avoir un libellé.';
      if (!labels.add(label.toLowerCase())) {
        return 'Variante « $label » en double.';
      }
    }
    for (final label in parseSizes(_newSizes.text)) {
      if (!labels.add(label.toLowerCase())) {
        return 'Variante « $label » en double.';
      }
    }
    final active =
        _sizes.where((s) => s.isActive).length +
        parseSizes(_newSizes.text).length;
    if (!_isNew && active == 0) return 'Gardez au moins une variante active.';
    for (final (label, value) in _attributes) {
      final hasLabel = label.text.trim().isNotEmpty;
      final hasValue = value.text.trim().isNotEmpty;
      if (hasLabel != hasValue) {
        return 'Chaque caractéristique doit avoir un libellé et une valeur.';
      }
    }
    return null;
  }

  Future<void> _save(ShopSnapshot snapshot, {bool addAnother = false}) async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final sizeError = _validateSizes(snapshot);
    if (sizeError != null) {
      AppSnackbar.error(context, sizeError);
      return;
    }
    setState(() => _saving = true);
    String? text(TextEditingController c) =>
        c.text.trim().isEmpty ? null : c.text.trim();
    final attributes = [
      for (final (label, value) in _attributes)
        if (label.text.trim().isNotEmpty && value.text.trim().isNotEmpty)
          ProductAttribute(label.text.trim(), value.text.trim()),
    ];
    final PendingOperation operation;
    num openingTotal = 0;
    if (_isNew) {
      final lines = _openingLines();
      openingTotal = lines.fold<num>(0, (sum, line) => sum + (line.$2 ?? 0));
      final hasSizes = parseSizes(_newSizes.text).isNotEmpty;
      operation = BusinessOperations.createProduct(
        name: _name.text.trim(),
        sku: text(_sku),
        description: text(_description),
        categoryId: _categoryId,
        purchasePrice: AppFormat.parseNumber(_purchase.text),
        sellingPrice: AppFormat.parseNumber(_selling.text),
        minimumStock: AppFormat.parseNumber(_minimum.text),
        barcode: text(_barcode),
        unitId: _unitId,
        brand: text(_brand),
        attributes: attributes,
        sizes: [
          if (hasSizes)
            for (final (label, quantity) in lines)
              VariantDraft(label: label, openingQuantity: quantity),
        ],
        standardOpeningQuantity: hasSizes ? null : lines.single.$2,
      );
    } else {
      final existing = snapshot.variantsOf(widget.productId!).length;
      operation = BusinessOperations.updateProduct(
        productId: widget.productId!,
        fields: {
          'name': _name.text.trim(),
          'sku': text(_sku),
          'description': text(_description),
          'category_id': _categoryId,
          'purchase_price': AppFormat.parseNumber(_purchase.text) ?? 0,
          'selling_price': AppFormat.parseNumber(_selling.text) ?? 0,
          'minimum_stock': AppFormat.parseNumber(_minimum.text) ?? 0,
          'barcode': text(_barcode),
          'unit_id': _unitId,
          'brand': text(_brand),
          'attributes': [for (final a in attributes) a.toJson()],
        },
        sizes: [
          for (final (index, size) in _sizes.indexed)
            VariantDraft(
              id: size.variant!.id,
              label: size.label.text.trim(),
              isActive: size.isActive,
              sortOrder: index,
            ),
          for (final (index, label) in parseSizes(_newSizes.text).indexed)
            VariantDraft(label: label, sortOrder: existing + index),
        ],
      );
    }
    final saved = await submitOperation(
      context,
      ref,
      operation,
      successMessage: !_isNew
          ? 'Produit modifié.'
          : openingTotal > 0
          ? 'Produit enregistré avec '
                '${quantityWithUnit(openingTotal, _unit(snapshot), AppFormat.quantity)} '
                'en stock.'
          : 'Produit enregistré, stock à 0.',
      thenGo: addAnother ? null : '/stock/${operation.entityId}',
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (saved && addAnother) _resetForNext();
    });
  }

  ProductUnit? _unit(ShopSnapshot snapshot) =>
      snapshot.units[_unitId] ??
      (_createdUnit?.id == _unitId ? _createdUnit : null);

  /// Formulaire vidé pour saisir le produit suivant (catégorie et unité
  /// conservées : les produits sont souvent saisis par famille).
  void _resetForNext() {
    for (final (label, value) in _attributes) {
      label.dispose();
      value.dispose();
    }
    _attributes.clear();
    for (final controller in [
      _barcode,
      _brand,
      _name,
      _sku,
      _description,
      _purchase,
      _selling,
      _minimum,
      _newSizes,
      _standardQuantity,
      ..._sizeQuantities.values,
    ]) {
      controller.clear();
    }
    _formKey.currentState?.reset();
    // Retour en haut du formulaire, sur le nom du produit suivant.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final anchor = _nameAnchor.currentContext;
      if (anchor != null && anchor.mounted) {
        Scrollable.ensureVisible(
          anchor,
          duration: const Duration(milliseconds: 250),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppAsyncView(
      value: ref.watch(shopSnapshotProvider),
      builder: (snapshot) {
        if (!_isNew && snapshot.products[widget.productId] == null) {
          return const PageLayout(
            title: 'Produit',
            backTo: '/stock',
            children: [
              AppEmptyState(
                icon: Icons.search_off,
                title: 'Produit introuvable',
                message: 'Ce produit n’existe pas sur cette tablette.',
              ),
            ],
          );
        }
        _initialize(snapshot);
        return PageLayout(
          title: _isNew ? 'Nouveau produit' : 'Modifier le produit',
          subtitle: 'Les champs marqués * sont obligatoires.',
          backTo: _isNew ? '/stock' : '/stock/${widget.productId}',
          maxWidth: AppSpacing.formMaxWidth,
          children: [
            Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: AppSpacing.md,
                children: [
                  AppCard(
                    padding: const EdgeInsets.all(AppSpacing.lg),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: AppSpacing.md,
                      children: [
                        KeyedSubtree(
                          key: _nameAnchor,
                          child: AppTextField(
                            key: const ValueKey('field-name'),
                            label: 'Nom du produit',
                            controller: _name,
                            isRequired: true,
                            autofocus: _isNew,
                          ),
                        ),
                        AppTextField(
                          key: const ValueKey('field-sku'),
                          label: 'Référence interne (SKU)',
                          controller: _sku,
                        ),
                        AppResponsiveGrid(
                          minItemWidth: 240,
                          children: [
                            _categoryField(snapshot),
                            _unitField(snapshot),
                          ],
                        ),
                        AppResponsiveGrid(
                          minItemWidth: 200,
                          children: [
                            AppTextField.amount(
                              key: const ValueKey('field-purchase'),
                              label: 'Prix d’achat',
                              controller: _purchase,
                              onChanged: _isNew ? (_) => setState(() {}) : null,
                              helper: _isNew
                                  ? null
                                  : 'Pour les prochaines entrées uniquement.',
                            ),
                            AppTextField.amount(
                              key: const ValueKey('field-selling'),
                              label: 'Prix de vente',
                              controller: _selling,
                            ),
                          ],
                        ),
                        AppTextField.quantity(
                          label: _unit(snapshot) == null
                              ? 'Seuil d’alerte'
                              : 'Seuil d’alerte (${_unit(snapshot)!.abbreviation})',
                          controller: _minimum,
                          isRequired: false,
                          allowZero: true,
                          helper:
                              'Alerte « stock faible » à partir de cette quantité.',
                        ),
                        if (_sizes.isNotEmpty) ...[
                          Text(
                            'Variantes existantes',
                            style: theme.textTheme.titleSmall,
                          ),
                          const Text(
                            'Une variante utilisée n’est jamais supprimée : désactivez-la. '
                            'Les ventes passées gardent leur libellé d’origine.',
                            style: TextStyle(color: AppColors.textMuted),
                          ),
                          for (final size in _sizes)
                            Row(
                              children: [
                                Expanded(
                                  child: AppTextField(
                                    key: ValueKey(
                                      'size-label-${size.variant!.id}',
                                    ),
                                    label: 'Libellé',
                                    controller: size.label,
                                  ),
                                ),
                                const SizedBox(width: AppSpacing.sm),
                                Text(
                                  '${AppFormat.quantity(snapshot.quantityOfVariant(size.variant!.id))} en stock',
                                ),
                                Switch(
                                  key: ValueKey(
                                    'size-active-${size.variant!.id}',
                                  ),
                                  value: size.isActive,
                                  onChanged: (value) =>
                                      setState(() => size.isActive = value),
                                ),
                              ],
                            ),
                        ],
                        AppTextField(
                          key: const ValueKey('field-sizes'),
                          label: _isNew
                              ? 'Variantes (facultatif)'
                              : 'Ajouter des variantes',
                          controller: _newSizes,
                          hint: 'Ex. : S, M, L · 33 cl, 1 L · Rouge, Bleu',
                          helper: _isNew
                              ? 'Taille, couleur, format, capacité… avec un stock '
                                    'distinct, séparées par des virgules. Laisser vide '
                                    'pour un produit simple (un seul stock).'
                              : 'Séparées par des virgules.',
                          onChanged: _isNew ? (_) => setState(() {}) : null,
                        ),
                      ],
                    ),
                  ),
                  _optionalCard(theme),
                  if (_isNew) _openingStockCard(theme, snapshot),
                  AppButton(
                    key: const ValueKey('save-product'),
                    label: _isNew
                        ? 'Enregistrer le produit'
                        : 'Enregistrer les modifications',
                    icon: Icons.check,
                    isLoading: _saving,
                    onPressed: () => _save(snapshot),
                  ),
                  if (_isNew)
                    AppButton(
                      key: const ValueKey('save-product-next'),
                      label: 'Enregistrer et ajouter un autre',
                      icon: Icons.add,
                      variant: AppButtonVariant.secondary,
                      onPressed: _saving
                          ? null
                          : () => _save(snapshot, addAnother: true),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  /// Section « STOCK INITIAL » : une quantité par taille, ou une seule
  /// quantité pour un produit sans taille. Récapitulatif avant validation.
  Widget _openingStockCard(ThemeData theme, ShopSnapshot snapshot) {
    final unit = _unit(snapshot);
    final decimals = unit?.decimalPlaces ?? 3;
    final sizes = parseSizes(_newSizes.text);
    final lines = _openingLines();
    final filled = lines.every((line) => line.$2 != null);
    final total = lines.fold<num>(0, (sum, line) => sum + (line.$2 ?? 0));
    final cost = AppFormat.parseNumber(_purchase.text);
    void refresh(String _) => setState(() {});
    AppTextField field(Key key, String label, TextEditingController c) =>
        AppTextField(
          key: key,
          label: label,
          controller: c,
          isRequired: true,
          keyboardType: TextInputType.numberWithOptions(decimal: decimals > 0),
          inputFormatters: [
            FilteringTextInputFormatter.allow(
              RegExp(decimals > 0 ? '[0-9,.]' : '[0-9]'),
            ),
          ],
          suffixText: unit?.abbreviation,
          validator: (value) =>
              validateOpeningQuantity(value, decimals: decimals),
          onChanged: refresh,
        );
    return AppCard(
      key: const ValueKey('initial-stock-section'),
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacing.md,
        children: [
          AppSectionHeader(
            title: 'STOCK INITIAL',
            subtitle: sizes.isEmpty
                ? 'Quantité disponible aujourd’hui. Saisissez 0 si vous '
                      'n’avez pas encore ce produit.'
                : 'Quantité disponible pour chaque variante. Saisissez 0 pour '
                      'une variante absente.',
          ),
          if (sizes.isEmpty)
            field(
              const ValueKey('initial-qty'),
              'Quantité initiale',
              _standardQuantity,
            )
          else
            AppResponsiveGrid(
              minItemWidth: 140,
              children: [
                for (final label in sizes)
                  field(
                    ValueKey('initial-qty-${label.toLowerCase()}'),
                    label,
                    _quantityOf(label),
                  ),
              ],
            ),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                filled
                    ? 'Stock initial : ${quantityWithUnit(total, unit, AppFormat.quantity)}'
                          '${cost != null && cost > 0 ? ' · valeur ${AppFormat.money(total * cost)}' : ''}'
                    : 'Quantité à renseigner',
                key: const ValueKey('initial-total'),
                style: theme.textTheme.titleSmall?.copyWith(
                  color: filled ? AppColors.navy : AppColors.textMuted,
                ),
              ),
              TextButton(
                key: const ValueKey('initial-zero'),
                onPressed: () => setState(() {
                  for (final controller in [
                    if (sizes.isEmpty) _standardQuantity,
                    for (final label in sizes) _quantityOf(label),
                  ]) {
                    if (controller.text.trim().isEmpty) controller.text = '0';
                  }
                }),
                child: const Text('Aucun stock pour l’instant'),
              ),
            ],
          ),
          const Text(
            'Enregistré comme mouvement « Stock initial » dans l’historique. '
            'Ensuite, utilisez Entrée, Sortie ou Pointage.',
            style: TextStyle(color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }

  Widget _categoryField(ShopSnapshot snapshot) {
    final created = _createdCategory;
    final items = <AppDropdownItem<String?>>[
      const AppDropdownItem(null, 'Sans catégorie'),
      for (final category in snapshot.activeCategories)
        AppDropdownItem(category.id, category.name),
      // Catégorie supprimée encore portée par ce produit : conservée.
      if (_categoryId != null &&
          snapshot.categories[_categoryId]?.isActive == false)
        AppDropdownItem(
          _categoryId,
          '${snapshot.categories[_categoryId]!.name} (supprimée)',
        ),
      if (created != null && !snapshot.categories.containsKey(created.$1))
        AppDropdownItem(created.$1, created.$2),
    ];
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: AppDropdown<String?>(
            key: ValueKey('field-category-$_categoryId-${items.length}'),
            label: 'Catégorie',
            value: _categoryId,
            items: items,
            onChanged: (value) => setState(() => _categoryId = value),
          ),
        ),
        IconButton(
          key: const ValueKey('new-category'),
          tooltip: 'Nouvelle catégorie',
          icon: const Icon(Icons.add_circle_outline),
          onPressed: () async {
            final created = await editCategory(context, ref, snapshot);
            if (created == null || !mounted) return;
            setState(() {
              _createdCategory = created;
              _categoryId = created.$1;
            });
          },
        ),
      ],
    );
  }

  Widget _unitField(ShopSnapshot snapshot) {
    final created = _createdUnit;
    final items = <AppDropdownItem<String?>>[
      const AppDropdownItem(null, 'Sans unité (à la pièce)'),
      for (final unit in snapshot.activeUnits)
        AppDropdownItem(unit.id, '${unit.name} (${unit.abbreviation})'),
      if (_unitId != null && snapshot.units[_unitId]?.isActive == false)
        AppDropdownItem(
          _unitId,
          '${snapshot.units[_unitId]!.name} (supprimée)',
        ),
      if (created != null && !snapshot.units.containsKey(created.id))
        AppDropdownItem(
          created.id,
          '${created.name} (${created.abbreviation})',
        ),
    ];
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: AppDropdown<String?>(
            key: ValueKey('field-unit-$_unitId-${items.length}'),
            label: 'Unité de mesure',
            value: _unitId,
            items: items,
            onChanged: (value) => setState(() => _unitId = value),
          ),
        ),
        IconButton(
          key: const ValueKey('new-unit'),
          tooltip: 'Nouvelle unité',
          icon: const Icon(Icons.add_circle_outline),
          onPressed: () async {
            final created = await editUnit(context, ref, snapshot);
            if (created == null || !mounted) return;
            setState(() {
              _createdUnit = created;
              _unitId = created.id;
            });
          },
        ),
      ],
    );
  }

  /// Informations facultatives, repliées par défaut à la création.
  Widget _optionalCard(ThemeData theme) {
    final hasData =
        _barcode.text.isNotEmpty ||
        _brand.text.isNotEmpty ||
        _description.text.isNotEmpty ||
        _attributes.isNotEmpty;
    const suggestions = [
      'Modèle',
      'Garantie',
      'Contenance',
      'Couleur',
      'Dimensions',
      'Poids',
      'Numéro de lot',
      'Date de péremption',
      'Origine',
    ];
    return AppCard(
      key: const ValueKey('optional-section'),
      padding: EdgeInsets.zero,
      child: Theme(
        data: theme.copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          key: const ValueKey('optional-toggle'),
          initiallyExpanded: hasData,
          tilePadding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          childrenPadding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            0,
            AppSpacing.lg,
            AppSpacing.lg,
          ),
          title: Text(
            'Informations complémentaires',
            style: theme.textTheme.titleSmall,
          ),
          subtitle: const Text(
            'Facultatif : code-barres, marque, description, caractéristiques.',
            style: TextStyle(color: AppColors.textMuted),
          ),
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: AppSpacing.md,
              children: [
                AppResponsiveGrid(
                  minItemWidth: 220,
                  children: [
                    AppTextField(
                      key: const ValueKey('field-barcode'),
                      label: 'Code-barres',
                      controller: _barcode,
                      keyboardType: TextInputType.number,
                    ),
                    AppTextField(
                      key: const ValueKey('field-brand'),
                      label: 'Marque ou fabricant',
                      controller: _brand,
                    ),
                  ],
                ),
                AppTextField(
                  label: 'Description',
                  controller: _description,
                  maxLines: 3,
                ),
                Text('Caractéristiques', style: theme.textTheme.titleSmall),
                for (final (index, (label, value)) in _attributes.indexed)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: AppSpacing.sm,
                    children: [
                      Expanded(
                        child: AppTextField(
                          key: ValueKey('attribute-label-$index'),
                          label: 'Libellé',
                          controller: label,
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: AppTextField(
                          key: ValueKey('attribute-value-$index'),
                          label: 'Valeur',
                          controller: value,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Retirer',
                        icon: const Icon(Icons.close),
                        onPressed: () => setState(() {
                          final removed = _attributes.removeAt(index);
                          removed.$1.dispose();
                          removed.$2.dispose();
                        }),
                      ),
                    ],
                  ),
                if (_attributes.length < 20)
                  Wrap(
                    spacing: AppSpacing.xs,
                    runSpacing: AppSpacing.xs,
                    children: [
                      ActionChip(
                        key: const ValueKey('add-attribute'),
                        avatar: const Icon(Icons.add, size: 18),
                        label: const Text('Ajouter'),
                        onPressed: () => setState(
                          () => _attributes.add((
                            TextEditingController(),
                            TextEditingController(),
                          )),
                        ),
                      ),
                      for (final suggestion in suggestions)
                        if (!_attributes.any(
                          (a) =>
                              a.$1.text.trim().toLowerCase() ==
                              suggestion.toLowerCase(),
                        ))
                          ActionChip(
                            label: Text(suggestion),
                            onPressed: () => setState(
                              () => _attributes.add((
                                TextEditingController(text: suggestion),
                                TextEditingController(),
                              )),
                            ),
                          ),
                    ],
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
