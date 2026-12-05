import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_spacing.dart';

/// Contenu d'une page dans le shell : largeur plafonnée, marges adaptées,
/// défilement vertical, en-tête facultatif avec retour.
class PageLayout extends StatelessWidget {
  const PageLayout({
    required this.children,
    this.title,
    this.subtitle,
    this.actions = const [],
    this.backTo,
    this.maxWidth = AppSpacing.contentMaxWidth,
    this.sliver,
    super.key,
  });

  final String? title;
  final String? subtitle;
  final List<Widget> actions;

  /// Route de retour (pages secondaires).
  final String? backTo;
  final double maxWidth;
  final List<Widget> children;

  /// Contenu long construit à la demande (grille ou liste `builder`), placé
  /// après [children] : seuls les éléments visibles sont construits.
  final Widget? sliver;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final gutter = constraints.maxWidth >= AppBreakpoints.medium
            ? AppSpacing.lg
            : AppSpacing.md;
        // Contenu centré et plafonné à [maxWidth].
        final side = ((constraints.maxWidth - maxWidth) / 2).clamp(
          gutter,
          double.infinity,
        );
        final sliver = this.sliver;
        final column = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title != null) ...[
              _Header(
                title: title!,
                subtitle: subtitle,
                actions: actions,
                backTo: backTo,
              ),
              const SizedBox(height: AppSpacing.lg),
            ],
            ...children,
          ],
        );
        if (sliver == null) {
          return SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              side,
              AppSpacing.lg,
              side,
              AppSpacing.xl,
            ),
            child: column,
          );
        }
        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                side,
                AppSpacing.lg,
                side,
                AppSpacing.md,
              ),
              sliver: SliverToBoxAdapter(child: column),
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(side, 0, side, AppSpacing.xl),
              sliver: sliver,
            ),
          ],
        );
      },
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.title,
    required this.subtitle,
    required this.actions,
    required this.backTo,
  });

  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final String? backTo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final heading = Row(
      children: [
        if (backTo != null) ...[
          IconButton(
            tooltip: 'Retour',
            icon: const Icon(Icons.arrow_back),
            onPressed: () =>
                context.canPop() ? context.pop() : context.go(backTo!),
          ),
          const SizedBox(width: AppSpacing.xs),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(title, style: theme.textTheme.headlineSmall),
              ),
              if (subtitle != null)
                Text(
                  subtitle!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
    if (actions.isEmpty) return heading;
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 240, maxWidth: 720),
          child: heading,
        ),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: actions,
        ),
      ],
    );
  }
}
