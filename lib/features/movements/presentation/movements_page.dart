import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_empty_state.dart';
import '../../../core/widgets/app_feedback.dart';
import '../../../core/widgets/app_inputs.dart';
import '../../../shared/providers/shop_providers.dart';
import '../../../shared/widgets/page_layout.dart';
import '../../reports/domain/report_period.dart';
import '../application/movement_types.dart';
import 'movement_tile.dart';

class MovementsPage extends ConsumerStatefulWidget {
  const MovementsPage({super.key});

  @override
  ConsumerState<MovementsPage> createState() => _MovementsPageState();
}

class _MovementsPageState extends ConsumerState<MovementsPage> {
  MovementGroup? _group;
  DateTime? _from;
  DateTime? _to;

  @override
  Widget build(BuildContext context) {
    return AppAsyncView(
      value: ref.watch(shopSnapshotProvider),
      builder: (snapshot) {
        final fromKey = _from == null ? null : calendarDayKey(_from!);
        final toKey = _to == null ? null : calendarDayKey(_to!);
        bool inRange(DateTime date) {
          final key = calendarDayKey(date);
          return (fromKey == null || key >= fromKey) &&
              (toKey == null || key <= toKey);
        }

        final movements = snapshot.movements
            .where(
              (m) =>
                  (_group == null ||
                      movementTypeInfo(m.type).group == _group) &&
                  inRange(m.occurredAt),
            )
            .take(200)
            .toList();
        return PageLayout(
          title: 'Mouvements de stock',
          actions: [
            AppButton(
              label: 'Entrée',
              icon: Icons.move_to_inbox_outlined,
              onPressed: () => context.go('/mouvements/entree'),
            ),
            AppButton(
              label: 'Sortie',
              icon: Icons.outbox_outlined,
              variant: AppButtonVariant.secondary,
              onPressed: () => context.go('/mouvements/sortie'),
            ),
            AppButton(
              label: 'Pointage',
              icon: Icons.fact_check_outlined,
              variant: AppButtonVariant.secondary,
              onPressed: () => context.go('/mouvements/pointage'),
            ),
          ],
          children: [
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                ChoiceChip(
                  label: const Text('Tous'),
                  selected: _group == null,
                  onSelected: (_) => setState(() => _group = null),
                ),
                for (final group in MovementGroup.values)
                  ChoiceChip(
                    label: Text(group.label),
                    selected: _group == group,
                    onSelected: (_) => setState(() => _group = group),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            AppResponsiveGrid(
              minItemWidth: 240,
              children: [
                AppDatePicker(
                  label: 'Du',
                  value: _from,
                  onChanged: (date) => setState(() => _from = date),
                ),
                AppDatePicker(
                  label: 'Au',
                  value: _to,
                  onChanged: (date) => setState(() => _to = date),
                ),
                if (_from != null || _to != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: AppButton(
                      label: 'Effacer les dates',
                      variant: AppButtonVariant.text,
                      onPressed: () => setState(() {
                        _from = null;
                        _to = null;
                      }),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            if (movements.isEmpty)
              const AppEmptyState(
                icon: Icons.swap_vert,
                title: 'Aucun mouvement',
                message: 'Aucun mouvement ne correspond à ces critères.',
              )
            else
              AppCard(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                child: Column(
                  children: [
                    for (final movement in movements)
                      MovementTile(movement: movement, snapshot: snapshot),
                  ],
                ),
              ),
            if (snapshot.movements.length > 200)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.sm),
                child: Text(
                  '200 derniers mouvements affichés sur '
                  '${AppFormat.quantity(snapshot.movements.length)}.',
                ),
              ),
          ],
        );
      },
    );
  }
}
