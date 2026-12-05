import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/core/theme/app_theme.dart';
import 'package:gestion_stock/features/stock/presentation/product_image.dart';
import 'package:gestion_stock/shared/photos/photo_store.dart';
import 'package:gestion_stock/shared/providers/connectivity_service_provider.dart';
import 'package:gestion_stock/shared/providers/photo_providers.dart';
import 'package:gestion_stock/shared/providers/session_provider.dart';
import 'package:gestion_stock/shared/services/connectivity_service.dart';

import '../helpers/pump_app.dart';
import '../helpers/shop_fixtures.dart';

/// Boutique illustrée : la chemise a une photo envoyée, le sac n'en a pas,
/// la casquette est en rupture ; deux catégories.
CacheFixture _illustratedShop() => demoShop()
  ..category('cat-vet', 'Vêtements')
  ..category('cat-acc', 'Accessoires')
  ..product(
    'cap',
    'Casquette sport',
    sku: 'CAS-01',
    categoryId: 'cat-acc',
    standardQuantity: 0,
    minimumStock: 2,
    imagePath: '$ownerId/products/cap/p1.jpg',
  );

/// Photo du produit `cap` servie comme disponible ; les autres chemins
/// (chemise, etc.) aussi, sauf indication contraire.
Override _photos({bool available = true}) => productPhotoProvider.overrideWith(
  (ref, path) async => available
      ? PhotoAvailable(File('${Directory.systemTemp.path}/$path-absent.jpg'))
      : const PhotoUnavailable(),
);

Finder _inCard(String key, Finder matching) =>
    find.descendant(of: find.byKey(ValueKey(key)), matching: matching);

void main() {
  setUpAll(initTestLocale);

  group('sélecteur de produits illustré', () {
    testWidgets('photo, nom, référence, prix, stock et catégorie', (
      tester,
    ) async {
      await pumpShopApp(
        tester,
        path: '/ventes/nouvelle',
        snapshot: _illustratedShop().snapshot(),
        overrides: [_photos()],
      );
      await tester.tap(find.byKey(const ValueKey('product-picker')));
      await tester.pumpAndSettle();

      // Tablette : dialogue de largeur contrôlée.
      expect(find.byType(Dialog), findsOneWidget);
      expect(find.text('3 produit(s)'), findsOneWidget);

      // Casquette : vraie photo (chemin Storage), catégorie, rupture.
      expect(_inCard('pick-cap', find.byType(Image)), findsOneWidget);
      expect(_inCard('pick-cap', find.text('Casquette sport')), findsOneWidget);
      expect(
        _inCard('pick-cap', find.text('Réf. CAS-01 · Accessoires')),
        findsOneWidget,
      );
      expect(_inCard('pick-cap', find.text('Rupture')), findsOneWidget);

      // Sac : aucune photo → initiales, jamais une image présentée comme
      // la vraie photo.
      expect(_inCard('pick-bag', find.byType(Image)), findsNothing);
      expect(
        _inCard('pick-bag', find.byKey(const ValueKey('photo-none'))),
        findsOneWidget,
      );
      expect(_inCard('pick-bag', find.text('SM')), findsOneWidget);
      expect(
        _inCard('pick-bag', findNormalizedText('3 500 FCFA')),
        findsOneWidget,
      );
      expect(
        _inCard('pick-bag', find.text('3 en stock', findRichText: true)),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('sélection d’un produit avec photo puis sans photo', (
      tester,
    ) async {
      await pumpShopApp(
        tester,
        path: '/ventes/nouvelle',
        snapshot: _illustratedShop().snapshot(),
        overrides: [_photos()],
      );
      await tester.tap(find.byKey(const ValueKey('product-picker')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pick-shirt')));
      await tester.pumpAndSettle();

      // Le produit choisi est clairement affiché, avec son stock.
      final field = find.byKey(const ValueKey('product-picker'));
      expect(
        find.descendant(of: field, matching: find.text('Chemise homme')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: field,
          matching: find.textContaining('27 en stock'),
        ),
        findsOneWidget,
      );

      // Changer d'avis : le sac (sans photo) remplace la chemise.
      await tester.tap(field);
      await tester.pumpAndSettle();
      expect(
        _inCard('pick-shirt', find.byIcon(Icons.check)),
        findsOneWidget,
        reason: 'le produit déjà choisi est signalé',
      );
      await tester.tap(find.byKey(const ValueKey('pick-bag')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: field, matching: find.text('Sac à main')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: field,
          matching: find.byKey(const ValueKey('photo-none')),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('revenir au catalogue ne perd pas la saisie en cours', (
      tester,
    ) async {
      await pumpShopApp(
        tester,
        path: '/ventes/nouvelle',
        snapshot: _illustratedShop().snapshot(),
        overrides: [_photos()],
      );
      await tester.tap(find.byKey(const ValueKey('product-picker')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pick-bag')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('cart-quantity')), '2');
      await tester.tap(find.byKey(const ValueKey('cart-add')));
      await tester.pumpAndSettle();
      expect(
        normalizeSpaces(
          tester.widget<Text>(find.byKey(const ValueKey('sale-total'))).data!,
        ),
        '7 000 FCFA',
      );

      // Ouvrir le sélecteur puis revenir sans choisir.
      await tester.tap(find.byKey(const ValueKey('product-picker')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('picker-close')));
      await tester.pumpAndSettle();
      expect(
        normalizeSpaces(
          tester.widget<Text>(find.byKey(const ValueKey('sale-total'))).data!,
        ),
        '7 000 FCFA',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('vente : produit en rupture visible mais non sélectionnable', (
      tester,
    ) async {
      await pumpShopApp(
        tester,
        path: '/ventes/nouvelle',
        snapshot: _illustratedShop().snapshot(),
        overrides: [_photos()],
      );
      await tester.tap(find.byKey(const ValueKey('product-picker')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pick-cap')));
      await tester.pumpAndSettle();
      // Toujours ouvert : la rupture empêche le choix.
      expect(find.byType(Dialog), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('commande : un produit en rupture peut être commandé', (
      tester,
    ) async {
      await pumpShopApp(
        tester,
        path: '/commandes/nouvelle',
        snapshot: _illustratedShop().snapshot(),
        overrides: [_photos()],
      );
      await tester.tap(find.byKey(const ValueKey('product-picker')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pick-cap')));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('product-picker')),
          matching: find.text('Casquette sport'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('recherche, catégorie, disponibilité et tri', (tester) async {
      await pumpShopApp(
        tester,
        path: '/ventes/nouvelle',
        snapshot: _illustratedShop().snapshot(),
        overrides: [_photos()],
      );
      await tester.tap(find.byKey(const ValueKey('product-picker')));
      await tester.pumpAndSettle();

      // Recherche instantanée sur la référence.
      final search = find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(search, 'cas-');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pick-cap')), findsOneWidget);
      expect(find.byKey(const ValueKey('pick-bag')), findsNothing);
      await tester.enterText(search, '');
      await tester.pumpAndSettle();

      // Catégorie.
      await tester.tap(find.byKey(const ValueKey('category-cat-acc')));
      await tester.pumpAndSettle();
      expect(find.text('1 produit(s)'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('category-all')));
      await tester.pumpAndSettle();

      // Disponibles seulement : la casquette (rupture) disparaît.
      await tester.tap(find.byKey(const ValueKey('availability-inStock')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pick-cap')), findsNothing);
      expect(find.byKey(const ValueKey('pick-shirt')), findsOneWidget);

      // Stock faible : le sac (3 ≤ 5).
      await tester.tap(find.byKey(const ValueKey('availability-low')));
      await tester.pumpAndSettle();
      expect(find.text('1 produit(s)'), findsOneWidget);
      expect(find.byKey(const ValueKey('pick-bag')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('availability-all')));
      await tester.pumpAndSettle();

      // Tri par prix décroissant : la chemise (8 000) avant le sac (3 500).
      await tester.tap(find.byKey(const ValueKey('catalog-sort')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Prix décroissant').last);
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('pick-shirt'))).dx,
        lessThan(tester.getTopLeft(find.byKey(const ValueKey('pick-bag'))).dx),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('téléphone : feuille plein écran, grille de deux colonnes', (
      tester,
    ) async {
      await pumpShopApp(
        tester,
        path: '/ventes/nouvelle',
        snapshot: _illustratedShop().snapshot(),
        size: const Size(360, 780),
        overrides: [_photos()],
      );
      await tester.ensureVisible(find.byKey(const ValueKey('product-picker')));
      await tester.tap(find.byKey(const ValueKey('product-picker')));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(find.byType(BottomSheet), findsOneWidget);
      // Tri par nom : Casquette, Chemise (1re rangée), Sac (2e rangée).
      final cap = tester.getTopLeft(find.byKey(const ValueKey('pick-cap')));
      final shirt = tester.getTopLeft(find.byKey(const ValueKey('pick-shirt')));
      expect(shirt.dy, cap.dy, reason: 'même rangée');
      expect(shirt.dx, greaterThan(cap.dx), reason: 'deux colonnes');
      expect(tester.takeException(), isNull);
    });
  });

  group('catalogue', () {
    testWidgets('grille illustrée, synthèse et bascule en liste', (
      tester,
    ) async {
      await pumpShopApp(
        tester,
        path: '/stock',
        snapshot: _illustratedShop().snapshot(),
        overrides: [_photos()],
      );
      expect(find.text('3 produit(s) affiché(s) sur 3'), findsOneWidget);
      expect(_inCard('product-cap', find.byType(Image)), findsOneWidget);
      expect(_inCard('product-cap', find.text('Rupture')), findsOneWidget);
      expect(
        _inCard('product-bag', find.byKey(const ValueKey('photo-none'))),
        findsOneWidget,
      );

      // Synthèse cliquable : « En rupture » filtre le catalogue.
      await tester.tap(find.text('En rupture'));
      await tester.pumpAndSettle();
      expect(find.text('1 produit(s) affiché(s) sur 3'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('availability-all')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('catalog-view')));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Afficher en grille'), findsOneWidget);
      expect(_inCard('product-cap', find.byType(Image)), findsOneWidget);
      expect(find.text('S : 5 · M : 10 · L : 8 · XL : 4'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('product-bag')));
      await tester.pumpAndSettle();
      expect(find.text('Sac à main'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('photo indisponible (hors ligne) : emplacement distinct', (
      tester,
    ) async {
      await pumpShopApp(
        tester,
        path: '/stock',
        snapshot: _illustratedShop().snapshot(),
        overrides: [_photos(available: false)],
      );
      expect(
        _inCard('product-cap', find.byKey(const ValueKey('photo-unavailable'))),
        findsOneWidget,
      );
      expect(_inCard('product-cap', find.byType(Image)), findsNothing);
    });
  });

  testWidgets('photo en attente d’envoi : fichier local et pastille', (
    tester,
  ) async {
    final directory = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('pending_photo'),
    ))!;
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/p.png');
    await tester.runAsync(() => file.writeAsBytes(_onePixelPng));
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildAppTheme(),
          home: Center(
            child: ProductImage(
              path: null,
              localPath: file.path,
              name: 'Chemise',
              size: 120,
            ),
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('photo-pending')), findsOneWidget);
    expect(
      find.bySemanticsLabel('Photo du produit (en attente d’envoi)'),
      findsOneWidget,
    );
  });

  group('cache des photos', () {
    late Directory directory;
    late _FakeRemote remote;
    late _FakeNetwork network;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('photo_cache_test');
      remote = _FakeRemote();
      network = _FakeNetwork();
    });
    tearDown(() async {
      await network.close();
      await directory.delete(recursive: true);
    });

    ProviderContainer container() {
      final c = ProviderContainer(
        overrides: [
          photoStoreProvider.overrideWith((ref) async => PhotoStore(directory)),
          photoRemoteProvider.overrideWithValue(remote),
          connectivityServiceProvider.overrideWithValue(network),
          sessionProvider.overrideWithValue(
            const SessionInfo(SessionStatus.signedIn, ownerId: 'owner-1'),
          ),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    const path = 'owner-1/products/shirt/a.jpg';

    test('hors ligne : la photo déjà en cache s’affiche sans réseau', () async {
      await PhotoStore(directory).writeCache(path, _onePixelPng);
      remote.fail = true;
      final c = container();
      final sub = c.listen(productPhotoProvider(path), (_, _) {});
      addTearDown(sub.close);
      final result = await c.read(productPhotoProvider(path).future);
      expect(result, isA<PhotoAvailable>());
      expect(remote.downloads, 0);
    });

    test('après synchronisation : téléchargée une fois puis servie par le '
        'cache', () async {
      final first = container();
      final sub = first.listen(productPhotoProvider(path), (_, _) {});
      final result = await first.read(productPhotoProvider(path).future);
      expect(result, isA<PhotoAvailable>());
      expect(remote.downloads, 1);
      sub.close();

      // Nouvel écran / redémarrage : aucun téléchargement répété.
      final second = container();
      final sub2 = second.listen(productPhotoProvider(path), (_, _) {});
      addTearDown(sub2.close);
      await second.read(productPhotoProvider(path).future);
      expect(remote.downloads, 1);
    });

    test('échec réseau : indisponible, puis nouvel essai au retour du '
        'réseau', () async {
      remote.fail = true;
      final c = container();
      final sub = c.listen(productPhotoProvider(path), (_, _) {});
      addTearDown(sub.close);
      expect(
        await c.read(productPhotoProvider(path).future),
        isA<PhotoUnavailable>(),
      );

      remote.fail = false;
      network.emit(true);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(
        await c.read(productPhotoProvider(path).future),
        isA<PhotoAvailable>(),
      );
      expect(remote.downloads, 2);
    });
  });
}

class _FakeRemote implements PhotoRemote {
  bool fail = false;
  int downloads = 0;

  @override
  Future<Uint8List> download(String path) async {
    downloads++;
    if (fail) throw const SocketException('hors ligne');
    return _onePixelPng;
  }

  @override
  Future<void> remove(String path) async {}

  @override
  Future<void> upload(String path, Uint8List bytes, String contentType) async {}
}

class _FakeNetwork extends ConnectivityService {
  final _changes = StreamController<bool>.broadcast();

  void emit(bool online) => _changes.add(online);

  Future<void> close() => _changes.close();

  @override
  Stream<bool> get availabilityChanges => _changes.stream;

  @override
  Future<bool> hasNetworkInterface() async => true;
}

/// PNG 1×1 valide.
final _onePixelPng = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, //
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0xF8, 0xCF, 0xC0, 0xF0,
  0x1F, 0x00, 0x05, 0x00, 0x01, 0xFF, 0x89, 0x99, 0x3D, 0x1D, 0x00, 0x00,
  0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);
