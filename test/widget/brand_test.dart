import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/core/branding/brand.dart';
import 'package:gestion_stock/core/constants/app_constants.dart';
import 'package:gestion_stock/core/supabase/supabase_client_provider.dart';
import 'package:gestion_stock/routing/stock_app.dart';
import 'package:gestion_stock/shared/providers/auth_service_provider.dart';
import 'package:gestion_stock/shared/providers/session_provider.dart';

import '../helpers/pump_app.dart';

/// Identité TRADE PRO : ressources officielles présentes, non déformées et
/// affichées aux bons endroits.
void main() {
  setUpAll(initTestLocale);

  test('nom commercial centralisé', () {
    expect(AppConstants.appName, 'TRADE PRO');
    expect(Brand.name, 'TRADE PRO');
  });

  test('chaque logo référencé existe, avec ses proportions déclarées', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    for (final kind in BrandLogoKind.values) {
      for (final onDark in [false, true]) {
        final path = Brand.asset(kind, onDark: onDark);
        final file = File(path);
        expect(file.existsSync(), isTrue, reason: path);
        expect(pubspec, contains(path), reason: 'déclaré dans pubspec');
        // Dimensions lues dans l'en-tête PNG (octets 16 à 23).
        final bytes = file.readAsBytesSync();
        int read(int offset) =>
            bytes[offset] << 24 |
            bytes[offset + 1] << 16 |
            bytes[offset + 2] << 8 |
            bytes[offset + 3];
        final ratio = read(16) / read(20);
        expect(
          (ratio - Brand.aspectRatio(kind)).abs() < 0.01,
          isTrue,
          reason: '$path : $ratio',
        );
      }
    }
    // Les SVG sources sont vectoriels purs (aucune image ni police).
    for (final svg in Directory(
      'assets/branding/trade_pro',
    ).listSync(recursive: true).whereType<File>()) {
      if (!svg.path.endsWith('.svg')) continue;
      final text = svg.readAsStringSync();
      expect(text, isNot(contains('<image')), reason: svg.path);
      expect(text, isNot(contains('<text')), reason: svg.path);
    }
  });

  testWidgets('BrandLogo conserve les proportions et passe en compact', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Column(
          children: [
            BrandLogo(key: ValueKey('h'), height: 40),
            BrandLogo(
              key: ValueKey('s'),
              kind: BrandLogoKind.symbol,
              height: 24,
            ),
          ],
        ),
      ),
    );
    final size = tester.getSize(find.byKey(const ValueKey('h')));
    expect(size.height, 40);
    expect(size.width, closeTo(40 * 2400 / 579, 0.01));
    final compact = tester.widget<Image>(
      find.descendant(
        of: find.byKey(const ValueKey('s')),
        matching: find.byType(Image),
      ),
    );
    expect(
      ((compact.image as ResizeImage).imageProvider as AssetImage).assetName,
      contains('symbole_compact'),
    );
  });

  testWidgets('logo affiché : connexion, navigation, paramètres', (
    tester,
  ) async {
    // Tablette : barre latérale bleu nuit (version claire du logo).
    await pumpShopApp(tester, snapshot: demoShop().snapshot());
    expect(find.byKey(const ValueKey('brand-logo')), findsOneWidget);
    final side = tester.widget<BrandLogo>(
      find.byKey(const ValueKey('brand-logo')),
    );
    expect(side.onDark, isTrue);

    // Paramètres : signature de la marque.
    await tester.tap(find.byKey(const ValueKey('nav-/parametres')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('brand-footer')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byKey(const ValueKey('brand-footer')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final size in [const Size(360, 760), landscapeTablet]) {
    testWidgets('connexion et inscription : logo vertical (${size.width})', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            supabaseClientProvider.overrideWithValue(null),
            sessionProvider.overrideWithValue(
              const SessionInfo(SessionStatus.signedOut),
            ),
            authServiceProvider.overrideWithValue(null),
          ],
          child: const StockApp(),
        ),
      );
      await tester.pumpAndSettle();
      final logo = tester.widget<BrandLogo>(
        find.byKey(const ValueKey('brand-logo')),
      );
      expect(logo.kind, BrandLogoKind.vertical);
      expect(find.text(Brand.tagline), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('go-signup')));
      await tester.tap(find.byKey(const ValueKey('go-signup')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('brand-logo')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('téléphone : symbole dans la barre du haut', (tester) async {
    await pumpShopApp(
      tester,
      snapshot: demoShop().snapshot(),
      size: const Size(360, 760),
    );
    final logo = tester.widget<BrandLogo>(
      find.byKey(const ValueKey('brand-logo')),
    );
    expect(logo.kind, BrandLogoKind.symbol);
    expect(logo.onDark, isFalse);
    expect(tester.takeException(), isNull);
  });
}
