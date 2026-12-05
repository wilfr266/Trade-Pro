import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/core/supabase/supabase_client_provider.dart';
import 'package:gestion_stock/routing/stock_app.dart';
import 'package:gestion_stock/shared/photos/photo_store.dart';
import 'package:gestion_stock/shared/providers/auth_service_provider.dart';
import 'package:gestion_stock/shared/providers/photo_providers.dart';
import 'package:gestion_stock/shared/providers/session_provider.dart';
import 'package:gestion_stock/shared/services/auth_service.dart';

import '../helpers/pump_app.dart';
import '../helpers/shop_fixtures.dart';

/// PNG 1×1 valide pour l'aperçu.
final _png = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, //
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, //
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00, //
  0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0xF8, 0xCF, 0xC0, 0xF0, //
  0x1F, 0x00, 0x05, 0x00, 0x01, 0xFF, 0x89, 0x99, 0x3D, 0x1D, 0x00, 0x00, //
  0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

class _FakePicker implements PhotoPicker {
  @override
  Future<PickedPhoto?> pick(PhotoSource source) async =>
      PickedPhoto(bytes: _png, extension: 'png');
}

class _FakeAuth implements AuthActions {
  final calls = <String>[];
  SignUpOutcome outcome = SignUpOutcome.confirmationRequired;
  Object? error;

  Future<void> _record(String call) async {
    calls.add(call);
    if (error != null) throw error!;
  }

  @override
  Future<void> signIn({required String email, required String password}) =>
      _record('signIn:$email');

  @override
  Future<SignUpOutcome> signUp({
    required String fullName,
    required String email,
    required String password,
  }) async {
    await _record('signUp:$fullName:$email');
    return outcome;
  }

  @override
  Future<void> requestPasswordReset(String email) => _record('reset:$email');

  @override
  Future<void> updatePassword(String password) => _record('update');

  @override
  Future<void> signOut() => _record('signOut');
}

Future<void> _pick(WidgetTester tester, Key dropdown, String item) async {
  await tester.ensureVisible(find.byKey(dropdown));
  await tester.tap(find.byKey(dropdown));
  await tester.pumpAndSettle();
  await tester.tap(find.text(item).last);
  await tester.pumpAndSettle();
}

Future<void> _addToCart(
  WidgetTester tester, {
  required String productId,
  String? size,
  String quantity = '1',
}) async {
  await tester.ensureVisible(find.byKey(const ValueKey('product-picker')));
  await tester.tap(find.byKey(const ValueKey('product-picker')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey('pick-$productId')));
  await tester.pumpAndSettle();
  if (size != null) await _pick(tester, ValueKey('size-$productId'), size);
  await tester.enterText(find.byKey(const ValueKey('cart-quantity')), quantity);
  await tester.ensureVisible(find.byKey(const ValueKey('cart-add')));
  await tester.tap(find.byKey(const ValueKey('cart-add')));
  await tester.pumpAndSettle();
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(ValueKey(key)));
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(initTestLocale);

  group('commandes', () {
    testWidgets('création : client, plusieurs tailles, avance, récapitulatif', (
      tester,
    ) async {
      final gateway = RecordingGateway();
      await pumpShopApp(
        tester,
        path: '/commandes/nouvelle',
        snapshot: demoShop().snapshot(),
        gateway: gateway,
      );
      await _pick(
        tester,
        const ValueKey('order-customer'),
        'Ali Traoré · 0500000000',
      );
      await _addToCart(
        tester,
        productId: 'shirt',
        size: 'M (10 en stock)',
        quantity: '2',
      );
      await _addToCart(tester, productId: 'shirt', size: 'L (8 en stock)');
      await tester.enterText(
        find.byKey(const ValueKey('order-advance')),
        '10000',
      );
      await tester.pumpAndSettle();
      expect(
        normalizeSpaces(
          tester.widget<Text>(find.byKey(const ValueKey('order-total'))).data!,
        ),
        '24 000 FCFA',
      );
      await _tapKey(tester, 'order-review');
      expect(find.byKey(const ValueKey('order-recap')), findsOneWidget);
      expect(gateway.submitted, isEmpty, reason: 'rien avant validation');
      await tester.tap(
        find.widgetWithText(FilledButton, 'Enregistrer la commande'),
      );
      await tester.pumpAndSettle();

      final order = gateway.submitted.single;
      expect(order.operationType, 'order.upsert');
      expect(order.payload['customer_id'], 'ali');
      expect(order.payload['items'], [
        {'variant_id': 'shirt-M', 'quantity': 2, 'unit_price': 8000},
        {'variant_id': 'shirt-L', 'quantity': 1, 'unit_price': 8000},
      ]);
      expect(order.payload['advance'], {'amount': 10000, 'method': 'cash'});
    });

    testWidgets('nouveau client créé rapidement, envoyé avant la commande', (
      tester,
    ) async {
      final gateway = RecordingGateway();
      await pumpShopApp(
        tester,
        path: '/commandes/nouvelle',
        snapshot: demoShop().snapshot(),
        gateway: gateway,
      );
      await _tapKey(tester, 'order-new-customer');
      await tester.enterText(
        find.byKey(const ValueKey('quick-customer-name')),
        'Fatou Diallo',
      );
      await tester.enterText(
        find.byKey(const ValueKey('quick-customer-phone')),
        '0102030405',
      );
      await _tapKey(tester, 'quick-customer-save');
      expect(find.text('Fatou Diallo'), findsOneWidget);
      await _addToCart(tester, productId: 'bag');
      await _tapKey(tester, 'order-review');
      await tester.tap(
        find.widgetWithText(FilledButton, 'Enregistrer la commande'),
      );
      await tester.pumpAndSettle();

      expect(gateway.submitted.map((o) => o.operationType), [
        'customer.upsert',
        'order.upsert',
      ]);
      expect(
        gateway.submitted.last.payload['customer_id'],
        gateway.submitted.first.entityId,
      );
    });

    testWidgets('livraison : confirmation et une seule opération', (
      tester,
    ) async {
      final gateway = RecordingGateway();
      await pumpShopApp(
        tester,
        path: '/commandes/o-today',
        snapshot: demoShop().snapshot(),
        gateway: gateway,
      );
      expect(find.byKey(const ValueKey('order-confirm')), findsOneWidget);
      await _tapKey(tester, 'order-deliver');
      expect(find.text('Livrer la commande'), findsOneWidget);
      await _tapKey(tester, 'delivery-confirm');
      final deliver = gateway.submitted.single;
      expect(deliver.operationType, 'order.deliver');
      expect(deliver.payload['payments'], [
        {'amount': 16000, 'method': 'cash'},
      ]);
      expect(deliver.payload['sale_id'], isNotEmpty);
    });

    testWidgets('livraison impossible si le stock est insuffisant', (
      tester,
    ) async {
      final gateway = RecordingGateway();
      final cache = demoShop()
        ..order(
          'o-big',
          customerId: 'ali',
          dueDate: DateTime(2026, 11, 20),
          total: 80000,
          items: [
            (
              variantId: 'shirt-XL',
              productId: 'shirt',
              quantity: 10,
              price: 8000,
            ),
          ],
        );
      await pumpShopApp(
        tester,
        path: '/commandes/o-big',
        snapshot: cache.snapshot(),
        gateway: gateway,
      );
      await _tapKey(tester, 'order-deliver');
      expect(find.text('Stock insuffisant'), findsOneWidget);
      expect(find.textContaining('4 en stock pour 10'), findsOneWidget);
      expect(gateway.submitted, isEmpty);
    });

    testWidgets('annulation : avance conservée ou rendue, sur confirmation', (
      tester,
    ) async {
      final gateway = RecordingGateway();
      final cache = demoShop()
        ..order(
          'o-adv',
          customerId: 'ali',
          dueDate: DateTime(2026, 11, 30),
          total: 8000,
          paid: 3000,
          items: [
            (
              variantId: 'shirt-M',
              productId: 'shirt',
              quantity: 1,
              price: 8000,
            ),
          ],
        );
      await pumpShopApp(
        tester,
        path: '/commandes/o-adv',
        snapshot: cache.snapshot(),
        gateway: gateway,
      );
      await _tapKey(tester, 'order-cancel');
      await tester.enterText(
        find.byKey(const ValueKey('refund-amount')),
        '5000',
      );
      await _tapKey(tester, 'order-cancel-confirm');
      expect(
        find.text('Le montant dépasse les avances reçues.'),
        findsOneWidget,
      );
      await tester.enterText(find.byKey(const ValueKey('refund-amount')), '0');
      await tester.pumpAndSettle();
      expect(find.textContaining('Conservé :'), findsOneWidget);
      await _tapKey(tester, 'order-cancel-confirm');
      final cancel = gateway.submitted.single;
      expect(cancel.operationType, 'order.cancel');
      expect(cancel.payload['refund_amount'], 0);
    });

    testWidgets('commande livrée : ni livraison ni annulation proposées', (
      tester,
    ) async {
      await pumpShopApp(
        tester,
        path: '/commandes/o-done',
        snapshot: demoShop().snapshot(),
      );
      expect(find.byKey(const ValueKey('order-deliver')), findsNothing);
      expect(find.byKey(const ValueKey('order-cancel')), findsNothing);
      expect(find.text('Livrée'), findsOneWidget);
    });

    testWidgets('liste : six filtres et recherche', (tester) async {
      await pumpShopApp(
        tester,
        path: '/commandes',
        snapshot: demoShop().snapshot(),
      );
      await _tapKey(tester, 'order-filter-all');
      expect(find.byKey(const ValueKey('order-o-late')), findsOneWidget);
      expect(find.byKey(const ValueKey('order-o-done')), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, '0500');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('order-o-late')), findsOneWidget);
      expect(find.byKey(const ValueKey('order-o-today')), findsNothing);
      await tester.enterText(find.byType(TextField).first, '');
      await _tapKey(tester, 'order-filter-cancelled');
      expect(find.text('Aucune commande'), findsOneWidget);
    });
  });

  group('clients', () {
    testWidgets('création avec détection de doublon et validation du numéro', (
      tester,
    ) async {
      final gateway = RecordingGateway();
      await pumpShopApp(
        tester,
        path: '/clients/nouveau',
        snapshot: demoShop().snapshot(),
        gateway: gateway,
      );
      await tester.enterText(
        find.byKey(const ValueKey('customer-name')),
        'Awa Kone',
      );
      await tester.enterText(
        find.byKey(const ValueKey('customer-phone')),
        'abc',
      );
      await _tapKey(tester, 'customer-save');
      expect(find.text('Utilisez uniquement des chiffres.'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('customer-phone')),
        '07 00 00 00 00',
      );
      await _tapKey(tester, 'customer-save');
      expect(find.text('Doublon possible'), findsOneWidget);
      await tester.tap(find.text('Annuler'));
      await tester.pumpAndSettle();
      expect(gateway.submitted, isEmpty);

      await tester.enterText(
        find.byKey(const ValueKey('customer-phone')),
        '0102030405',
      );
      await _tapKey(tester, 'customer-save');
      expect(gateway.submitted.single.payload, {
        'name': 'Awa Kone',
        'phone': '0102030405',
        'notes': null,
      });
    });

    testWidgets('modification : champs préremplis', (tester) async {
      final gateway = RecordingGateway();
      await pumpShopApp(
        tester,
        path: '/clients/ali/modifier',
        snapshot: demoShop().snapshot(),
        gateway: gateway,
      );
      expect(find.text('Ali Traoré'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('customer-name')),
        'Ali Traoré Junior',
      );
      await _tapKey(tester, 'customer-save');
      expect(gateway.submitted.single.entityId, 'ali');
      expect(gateway.submitted.single.payload['phone'], '0500000000');
    });

    testWidgets('fiche : solde, historique et paiement plafonné', (
      tester,
    ) async {
      final gateway = RecordingGateway();
      await pumpShopApp(
        tester,
        path: '/clients/awa',
        snapshot: demoShop().snapshot(),
        gateway: gateway,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('customer-due')),
          matching: findNormalizedText('11 000 FCFA'),
        ),
        findsOneWidget,
      );
      expect(find.text('Commandes en cours (1)'), findsOneWidget);
      expect(find.text('Historique des achats (1)'), findsOneWidget);
      expect(find.byTooltip('Relancer sur WhatsApp'), findsOneWidget);

      await _tapKey(tester, 'customer-pay');
      await tester.enterText(
        find.byKey(const ValueKey('payment-amount')),
        '20000',
      );
      await _tapKey(tester, 'payment-submit');
      expect(find.text('Le montant dépasse le reste à payer.'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('payment-amount')),
        '5000',
      );
      await _tapKey(tester, 'payment-submit');
      final payment = gateway.submitted.single;
      expect(payment.operationType, 'customer.payment');
      expect(payment.payload['amount'], 5000);
    });
  });

  group('ventes', () {
    testWidgets('historique : filtres par période et statut', (tester) async {
      await pumpShopApp(
        tester,
        path: '/ventes',
        snapshot: demoShop().snapshot(),
      );
      expect(find.byKey(const ValueKey('sale-today')), findsOneWidget);
      expect(find.byKey(const ValueKey('sale-credit')), findsNothing);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Ce mois'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('sale-credit')), findsOneWidget);
      await tester.tap(find.widgetWithText(FilterChip, 'Partiellement payées'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('sale-today')), findsNothing);
      expect(find.byKey(const ValueKey('sale-credit')), findsOneWidget);
      await tester.tap(find.widgetWithText(FilterChip, 'Annulées'));
      await tester.pumpAndSettle();
      expect(find.text('Aucune vente'), findsOneWidget);
    });

    testWidgets('détail : coût historique, paiement et annulation motivée', (
      tester,
    ) async {
      final gateway = RecordingGateway();
      await pumpShopApp(
        tester,
        path: '/ventes/credit',
        snapshot: demoShop().snapshot(),
        gateway: gateway,
      );
      expect(find.textContaining('coût historique 5'), findsOneWidget);
      expect(
        normalizeSpaces(
          tester.widget<Text>(find.byKey(const ValueKey('sale-balance'))).data!,
        ),
        '11 000 FCFA',
      );
      await _tapKey(tester, 'sale-pay');
      await tester.enterText(
        find.byKey(const ValueKey('payment-amount')),
        '3000',
      );
      await _tapKey(tester, 'payment-submit');
      expect(gateway.submitted.single.operationType, 'payment.record');
      expect(gateway.submitted.single.payload['document_id'], 'credit');

      await _tapKey(tester, 'sale-cancel');
      await _tapKey(tester, 'cancel-confirm');
      expect(find.text('Ce champ est obligatoire.'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('cancel-reason')),
        'Erreur de prix',
      );
      await _tapKey(tester, 'cancel-confirm');
      final cancel = gateway.submitted.last;
      expect(cancel.operationType, 'sale.cancel');
      expect(cancel.payload['reason'], 'Erreur de prix');
    });
  });

  group('produits et photos', () {
    testWidgets('modification : champs, désactivation et ajout de tailles', (
      tester,
    ) async {
      final gateway = RecordingGateway();
      await pumpShopApp(
        tester,
        path: '/stock/shirt/modifier',
        snapshot: demoShop().snapshot(),
        gateway: gateway,
      );
      expect(find.text('Chemise homme'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('field-selling')),
        '9000',
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('size-active-shirt-XL')),
      );
      await tester.tap(find.byKey(const ValueKey('size-active-shirt-XL')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('field-sizes')), 'XXL');
      await tester.pumpAndSettle();
      await _tapKey(tester, 'save-product');

      final update = gateway.submitted.single;
      expect(update.entityId, 'shirt');
      expect(update.payload['selling_price'], 9000);
      final variants = (update.payload['variants']! as List)
          .cast<Map<String, Object?>>();
      expect(
        variants.firstWhere((v) => v['id'] == 'shirt-XL')['is_active'],
        isFalse,
      );
      expect(variants.last['label'], 'XXL');
      expect(variants, hasLength(5), reason: 'aucune taille supprimée');
    });

    testWidgets('photo : choix, aperçu, enregistrement local puis file', (
      tester,
    ) async {
      final gateway = RecordingGateway();
      final directory = (await tester.runAsync(
        Directory.systemTemp.createTemp,
      ))!;
      addTearDown(() => directory.delete(recursive: true));
      await pumpShopApp(
        tester,
        path: '/stock/shirt',
        snapshot: demoShop().snapshot(),
        gateway: gateway,
        overrides: [
          photoPickerProvider.overrideWithValue(_FakePicker()),
          photoStoreProvider.overrideWith((ref) async => PhotoStore(directory)),
        ],
      );
      await _tapKey(tester, 'product-photo');
      await tester.tap(find.byKey(const ValueKey('photo-gallery')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('photo-preview')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('photo-confirm')));
      // Écriture réelle du fichier : alterner temps réel et images simulées.
      for (var i = 0; i < 25; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 40)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }

      final photo = gateway.submitted.single;
      expect(photo.operationType, 'product.photo');
      expect(
        photo.payload['storage_path'] as String,
        startsWith('$ownerId/products/shirt/'),
      );
      expect(photo.payload['content_type'], 'image/png');
      expect(
        File(photo.payload['local_path']! as String).existsSync(),
        isTrue,
        reason: 'conservée sur la tablette jusqu’à l’envoi',
      );
    });
  });

  testWidgets('paramètres : modification et synchronisation', (tester) async {
    final gateway = RecordingGateway();
    await pumpShopApp(
      tester,
      path: '/parametres/modifier',
      snapshot: demoShop().snapshot(),
      gateway: gateway,
    );
    await tester.enterText(
      find.byKey(const ValueKey('settings-name')),
      'Boutique Awa',
    );
    await tester.enterText(
      find.byKey(const ValueKey('settings-reminder')),
      '400',
    );
    await _tapKey(tester, 'settings-save');
    expect(find.text('Entre 0 et 365 jours.'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('settings-reminder')),
      '10',
    );
    await _tapKey(tester, 'settings-save');
    final update = gateway.submitted.single;
    expect(update.operationType, 'settings.update');
    expect(update.entityId, ownerId);
    expect(update.payload['business_name'], 'Boutique Awa');
    expect(update.payload['payment_reminder_days'], 10);
    expect(update.payload['allow_negative_stock'], isFalse);
  });

  group('authentification', () {
    Future<_FakeAuth> pumpSignedOut(WidgetTester tester) async {
      final auth = _FakeAuth();
      tester.view.physicalSize = landscapeTablet;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            supabaseClientProvider.overrideWithValue(null),
            sessionProvider.overrideWithValue(
              const SessionInfo(SessionStatus.signedOut),
            ),
            authServiceProvider.overrideWithValue(auth),
          ],
          child: const StockApp(),
        ),
      );
      await tester.pumpAndSettle();
      return auth;
    }

    testWidgets(
      'inscription avec confirmation e-mail : pas de connexion annoncée',
      (tester) async {
        final auth = await pumpSignedOut(tester);
        expect(
          find.text('Connectez-vous pour accéder à votre boutique.'),
          findsOneWidget,
        );
        await _tapKey(tester, 'go-signup');
        await tester.enterText(
          find.byKey(const ValueKey('signup-name')),
          'Awa Koné',
        );
        await tester.enterText(
          find.byKey(const ValueKey('signup-email')),
          'awa@exemple.ci',
        );
        await tester.enterText(
          find.byKey(const ValueKey('signup-password')),
          'boutique2026',
        );
        await tester.enterText(
          find.byKey(const ValueKey('signup-confirmation')),
          'autre2026',
        );
        await _tapKey(tester, 'signup-submit');
        expect(
          find.text('Les mots de passe ne correspondent pas.'),
          findsOneWidget,
        );
        expect(auth.calls, isEmpty);

        await tester.enterText(
          find.byKey(const ValueKey('signup-confirmation')),
          'boutique2026',
        );
        await _tapKey(tester, 'signup-submit');
        expect(auth.calls, ['signUp:Awa Koné:awa@exemple.ci']);
        expect(find.text('Confirmez votre adresse e-mail'), findsOneWidget);
        expect(
          find.textContaining('Vous n’êtes pas encore connecté'),
          findsOneWidget,
        );
      },
    );

    testWidgets('connexion : erreur affichée en français', (tester) async {
      final auth = await pumpSignedOut(tester);
      auth.error = AuthServiceException(
        authErrorMessage('invalid_credentials', ''),
      );
      await tester.enterText(
        find.byKey(const ValueKey('login-email')),
        'awa@exemple.ci',
      );
      await tester.enterText(
        find.byKey(const ValueKey('login-password')),
        'mauvais',
      );
      await _tapKey(tester, 'login-submit');
      expect(
        find.text('Adresse e-mail ou mot de passe incorrect.'),
        findsOneWidget,
      );
    });

    testWidgets('mot de passe oublié : lien envoyé', (tester) async {
      final auth = await pumpSignedOut(tester);
      await tester.tap(find.text('Mot de passe oublié ?'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('reset-email')),
        'awa@exemple.ci',
      );
      await _tapKey(tester, 'reset-submit');
      expect(auth.calls, ['reset:awa@exemple.ci']);
      expect(
        find.textContaining('un e-mail vient d’être envoyé'),
        findsOneWidget,
      );
    });

    testWidgets('déconnexion confirmée depuis les paramètres', (tester) async {
      final auth = _FakeAuth();
      await pumpShopApp(
        tester,
        path: '/parametres',
        snapshot: demoShop().snapshot(),
        overrides: [authServiceProvider.overrideWithValue(auth)],
      );
      await _tapKey(tester, 'sign-out');
      expect(auth.calls, isEmpty);
      await tester.tap(find.widgetWithText(FilledButton, 'Se déconnecter'));
      await tester.pumpAndSettle();
      expect(auth.calls, ['signOut']);
    });
  });
}
