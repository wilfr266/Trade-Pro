import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/core/constants/app_constants.dart';

/// Cohérence de la configuration de livraison : le lien de connexion Supabase
/// doit ouvrir l'application, donc suivre l'identifiant Android.
void main() {
  final gradle = File('android/app/build.gradle.kts').readAsStringSync();
  final manifest = File(
    'android/app/src/main/AndroidManifest.xml',
  ).readAsStringSync();

  test('auth redirect scheme follows the Android application id', () {
    final id = RegExp(
      r'applicationId = "([^"]+)"',
    ).firstMatch(gradle)!.group(1)!;
    expect(AppConstants.authRedirectUrl, '$id://login-callback/');
    expect(manifest, contains(r'android:scheme="${applicationId}"'));
    expect(manifest, contains('android:host="login-callback"'));
  });

  test('release build never ships a committed keystore or secret', () {
    final ignore =
        File('.gitignore').readAsStringSync() +
        File('android/.gitignore').readAsStringSync();
    expect(ignore, contains('key.properties'));
    expect(ignore, contains('*.jks'));
    expect(ignore, contains('supabase.env.json'));
  });

  test('the TRADE PRO launcher icon is provided at every density', () {
    const res = 'android/app/src/main/res';
    expect(manifest, contains('android:icon="@mipmap/ic_launcher"'));
    final adaptive = File(
      '$res/mipmap-anydpi-v26/ic_launcher.xml',
    ).readAsStringSync();
    expect(adaptive, contains('@mipmap/ic_launcher_monochrome'));
    expect(
      File('$res/values/colors.xml').readAsStringSync(),
      contains('#172B4D'),
    );
    for (final density in ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi']) {
      expect(
        File('$res/drawable-$density/splash_logo.png').existsSync(),
        isTrue,
        reason: 'splash $density',
      );
      for (final name in [
        'ic_launcher',
        'ic_launcher_foreground',
        'ic_launcher_monochrome',
      ]) {
        expect(
          File('$res/mipmap-$density/$name.png').existsSync(),
          isTrue,
          reason: '$density/$name',
        );
      }
    }
  });

  test('commercial name TRADE PRO, technical identifiers unchanged', () {
    expect(manifest, contains('android:label="TRADE PRO"'));
    // Changer ces identifiants casserait les mises à jour, la base locale
    // et le lien d'authentification : ils restent ceux d'origine.
    expect(gradle, contains('applicationId = "com.example.gestion_stock"'));
    expect(manifest, contains(r'android:scheme="${applicationId}"'));
    expect(AppConstants.databaseFileName, 'gestion_stock.sqlite');
    expect(
      AppConstants.authRedirectUrl,
      'com.example.gestion_stock://login-callback/',
    );
  });

  test('only the permissions the app needs are declared', () {
    final permissions = RegExp(
      r'uses-permission android:name="([^"]+)"',
    ).allMatches(manifest).map((m) => m.group(1)).toSet();
    expect(permissions, {
      'android.permission.INTERNET',
      'android.permission.ACCESS_NETWORK_STATE',
    });
  });

  test('the client never embeds a service role key', () {
    final offenders = <String>[];
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      // On cherche de vraies valeurs de clé, pas la mention de la règle
      // (le garde-fou de démarrage cite légitimement `sb_secret_`).
      final text = file.readAsStringSync();
      if (_secretKey.hasMatch(text) || _jwt.hasMatch(text)) {
        offenders.add(file.path);
      }
    }
    expect(offenders, isEmpty);
  });
}

final _secretKey = RegExp(r'sb_secret_[A-Za-z0-9_-]{12,}');
final _jwt = RegExp(r'eyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.');
