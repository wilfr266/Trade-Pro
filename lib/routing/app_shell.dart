import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/branding/brand.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_spacing.dart';
import '../core/utils/formatters.dart';
import '../shared/providers/sync_status_provider.dart';
import '../shared/widgets/sync_indicators.dart';
import 'app_destinations.dart';

/// Rubriques de la barre inférieure (téléphone) ; les autres sont dans
/// « Plus ».
const _phonePrimary = ['/', '/ventes', '/stock', '/commandes'];

/// Cadre commun :
/// - téléphone : barre inférieure (4 rubriques + « Plus ») ;
/// - tablette portrait : barre latérale compacte bleu nuit ;
/// - tablette paysage : barre latérale étendue avec libellés.
class AppShell extends ConsumerWidget {
  const AppShell({required this.location, required this.child, super.key});

  final String location;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = destinationIndexFor(location);
    final status = ref.watch(syncStatusProvider);
    void open(int index) => context.go(appDestinations[index].path);

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final phone = width < AppBreakpoints.medium;
        final content = Column(
          children: [
            _TopBar(
              title: appDestinations[selected].label,
              status: AppSyncStatus(
                status: status,
                onTap: () => context.go('/synchronisation'),
              ),
              compact: phone,
            ),
            AppOfflineIndicator(status: status),
            Expanded(child: child),
          ],
        );

        if (phone) {
          return Scaffold(
            body: SafeArea(bottom: false, child: content),
            bottomNavigationBar: _BottomNavigation(
              selected: selected,
              onSelected: open,
            ),
          );
        }
        final extended = width >= AppBreakpoints.expanded;
        return Scaffold(
          body: Row(
            children: [
              _SideNavigation(
                selected: selected,
                extended: extended,
                onSelected: open,
              ),
              Expanded(child: SafeArea(left: false, child: content)),
            ],
          ),
        );
      },
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.title,
    required this.status,
    required this.compact,
  });

  final String title;
  final Widget status;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      constraints: const BoxConstraints(minHeight: 64),
      padding: EdgeInsets.symmetric(
        horizontal: compact ? AppSpacing.md : AppSpacing.lg,
        vertical: AppSpacing.sm,
      ),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          if (compact) ...[
            const BrandLogo(
              key: ValueKey('brand-logo'),
              kind: BrandLogoKind.horizontal,
              height: 32,
            ),
            const SizedBox(width: AppSpacing.sm + 4),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: theme.textTheme.titleLarge?.copyWith(
                    color: AppColors.navy,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                if (!compact)
                  Text(
                    AppFormat.longDate(DateTime.now()),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppColors.textMuted,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          SizedBox(
            width: compact ? 112 : 160,
            child: FittedBox(fit: BoxFit.scaleDown, child: status),
          ),
        ],
      ),
    );
  }
}

class _BottomNavigation extends StatelessWidget {
  const _BottomNavigation({required this.selected, required this.onSelected});

  final int selected;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final primary = [
      for (final path in _phonePrimary)
        appDestinations.indexWhere((d) => d.path == path),
    ];
    final secondary = [
      for (var i = 0; i < appDestinations.length; i++)
        if (!primary.contains(i)) i,
    ];
    final current = primary.indexOf(selected);
    return DecoratedBox(
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: NavigationBar(
        selectedIndex: current < 0 ? primary.length : current,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        onDestinationSelected: (index) async {
          if (index < primary.length) {
            onSelected(primary[index]);
            return;
          }
          final picked = await showModalBottomSheet<int>(
            context: context,
            builder: (context) =>
                _MoreSheet(destinations: secondary, selected: selected),
          );
          if (picked != null) onSelected(picked);
        },
        destinations: [
          for (final index in primary)
            NavigationDestination(
              key: ValueKey('nav-${appDestinations[index].path}'),
              icon: Icon(appDestinations[index].icon),
              selectedIcon: Icon(appDestinations[index].selectedIcon),
              label: appDestinations[index].label,
            ),
          const NavigationDestination(
            key: ValueKey('nav-more'),
            icon: Icon(Icons.apps_outlined),
            selectedIcon: Icon(Icons.apps),
            label: 'Plus',
          ),
        ],
      ),
    );
  }
}

class _MoreSheet extends StatelessWidget {
  const _MoreSheet({required this.destinations, required this.selected});

  final List<int> destinations;
  final int selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          0,
          AppSpacing.md,
          AppSpacing.md,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: AppSpacing.sm),
              child: Text(
                'Autres rubriques',
                style: theme.textTheme.titleMedium,
              ),
            ),
            GridView.count(
              crossAxisCount: 3,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: AppSpacing.sm,
              crossAxisSpacing: AppSpacing.sm,
              childAspectRatio: 1.1,
              children: [
                for (final index in destinations)
                  _MoreTile(
                    destination: appDestinations[index],
                    isSelected: index == selected,
                    onTap: () => Navigator.of(context).pop(index),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _MoreTile extends StatelessWidget {
  const _MoreTile({
    required this.destination,
    required this.isSelected,
    required this.onTap,
  });

  final AppDestination destination;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = isSelected ? AppColors.primaryDark : AppColors.navy;
    return Material(
      color: isSelected ? AppColors.primarySoft : AppColors.background,
      borderRadius: BorderRadius.circular(AppSpacing.radius),
      child: InkWell(
        key: ValueKey('nav-${destination.path}'),
        borderRadius: BorderRadius.circular(AppSpacing.radius),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.sm),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                isSelected ? destination.selectedIcon : destination.icon,
                color: color,
                size: 28,
              ),
              const SizedBox(height: 6),
              Text(
                destination.label,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(
                  context,
                ).textTheme.labelLarge?.copyWith(color: color, fontSize: 13),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Barre latérale bleu nuit : logo TRADE PRO, rubriques, sélection en vert.
class _SideNavigation extends StatelessWidget {
  const _SideNavigation({
    required this.selected,
    required this.extended,
    required this.onSelected,
  });

  final int selected;
  final bool extended;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: extended ? 240 : 96,
      color: AppColors.navy,
      child: SafeArea(
        right: false,
        child: ListView(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                extended ? AppSpacing.md + 4 : AppSpacing.sm,
                AppSpacing.xs,
                AppSpacing.sm,
                AppSpacing.lg,
              ),
              child: Row(
                mainAxisAlignment: extended
                    ? MainAxisAlignment.start
                    : MainAxisAlignment.center,
                children: [
                  if (extended)
                    const Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: BrandLogo(
                          key: ValueKey('brand-logo'),
                          kind: BrandLogoKind.horizontal,
                          onDark: true,
                          height: 40,
                        ),
                      ),
                    )
                  else
                    const BrandLogo(
                      key: ValueKey('brand-logo'),
                      kind: BrandLogoKind.symbol,
                      onDark: true,
                      height: 44,
                    ),
                ],
              ),
            ),
            for (final (index, destination) in appDestinations.indexed)
              _SideItem(
                destination: destination,
                isSelected: index == selected,
                extended: extended,
                onTap: () => onSelected(index),
              ),
          ],
        ),
      ),
    );
  }
}

class _SideItem extends StatelessWidget {
  const _SideItem({
    required this.destination,
    required this.isSelected,
    required this.extended,
    required this.onTap,
  });

  final AppDestination destination;
  final bool isSelected;
  final bool extended;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = isSelected
        ? Colors.white
        : Colors.white.withValues(alpha: 0.72);
    final icon = Icon(
      isSelected ? destination.selectedIcon : destination.icon,
      color: isSelected ? const Color(0xFF7FD3A8) : color,
    );
    final labelStyle = theme.textTheme.labelLarge?.copyWith(
      color: color,
      fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      child: Semantics(
        selected: isSelected,
        button: true,
        label: destination.label,
        excludeSemantics: true,
        child: Material(
          color: isSelected
              ? Colors.white.withValues(alpha: 0.12)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(AppSpacing.radius),
          child: InkWell(
            key: ValueKey('nav-${destination.path}'),
            borderRadius: BorderRadius.circular(AppSpacing.radius),
            hoverColor: Colors.white.withValues(alpha: 0.06),
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52),
              child: extended
                  ? Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        children: [
                          icon,
                          const SizedBox(width: 14),
                          Expanded(
                            child: Text(destination.label, style: labelStyle),
                          ),
                        ],
                      ),
                    )
                  : Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          icon,
                          const SizedBox(height: 3),
                          Text(
                            destination.label,
                            style: labelStyle?.copyWith(fontSize: 11.5),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
