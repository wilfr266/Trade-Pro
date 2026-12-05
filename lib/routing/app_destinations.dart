import 'package:flutter/material.dart';

/// Rubriques principales de la navigation.
class AppDestination {
  const AppDestination(this.label, this.path, this.icon, this.selectedIcon);

  final String label;
  final String path;
  final IconData icon;
  final IconData selectedIcon;
}

const appDestinations = [
  AppDestination('Accueil', '/', Icons.home_outlined, Icons.home),
  AppDestination(
    'Ventes',
    '/ventes',
    Icons.point_of_sale_outlined,
    Icons.point_of_sale,
  ),
  AppDestination(
    'Stock',
    '/stock',
    Icons.inventory_2_outlined,
    Icons.inventory_2,
  ),
  AppDestination(
    'Mouvements',
    '/mouvements',
    Icons.swap_vert,
    Icons.swap_vert_circle,
  ),
  AppDestination(
    'Commandes',
    '/commandes',
    Icons.local_shipping_outlined,
    Icons.local_shipping,
  ),
  AppDestination('Clients', '/clients', Icons.people_outline, Icons.people),
  AppDestination(
    'Fournisseurs',
    '/fournisseurs',
    Icons.local_shipping_outlined,
    Icons.local_shipping,
  ),
  AppDestination(
    'Dépenses',
    '/depenses',
    Icons.receipt_long_outlined,
    Icons.receipt_long,
  ),
  AppDestination('Bilans', '/bilans', Icons.insights_outlined, Icons.insights),
  AppDestination(
    'Paramètres',
    '/parametres',
    Icons.settings_outlined,
    Icons.settings,
  ),
];

/// Rubrique sélectionnée pour un chemin (la synchronisation relève des
/// paramètres).
int destinationIndexFor(String location) {
  if (location.startsWith('/synchronisation')) {
    return appDestinations.indexWhere((d) => d.path == '/parametres');
  }
  for (var index = appDestinations.length - 1; index > 0; index--) {
    if (location.startsWith(appDestinations[index].path)) return index;
  }
  return 0;
}
