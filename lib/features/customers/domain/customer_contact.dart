/// Liens d'appel et de relance WhatsApp. Aucune messagerie n'est intégrée :
/// l'interface ouvrira ces URI avec l'application du téléphone.
library;

/// Normalise un numéro ivoirien ou international au format E.164 sans « + ».
/// Les numéros locaux à 10 chiffres reçoivent l'indicatif 225.
String? normalizePhone(String? raw, {String defaultCountryCode = '225'}) {
  if (raw == null) return null;
  var digits = raw.replaceAll(RegExp(r'[^0-9+]'), '');
  if (digits.startsWith('+')) {
    digits = digits.substring(1);
  } else if (digits.startsWith('00')) {
    digits = digits.substring(2);
  } else if (digits.length == 10) {
    digits = '$defaultCountryCode$digits';
  }
  digits = digits.replaceAll('+', '');
  return digits.length < 8 ? null : digits;
}

Uri? callUri(String? phone) {
  final normalized = normalizePhone(phone);
  return normalized == null ? null : Uri(scheme: 'tel', path: '+$normalized');
}

Uri? whatsappUri(String? phone, {String? message}) {
  final normalized = normalizePhone(phone);
  if (normalized == null) return null;
  return Uri.https('wa.me', '/$normalized', {
    if (message != null && message.isNotEmpty) 'text': message,
  });
}

/// Message de relance par défaut, montant formaté par l'appelant.
String reminderMessage({
  required String customerName,
  required String formattedAmount,
  String? shopName,
}) {
  final from = shopName == null || shopName.isEmpty ? '' : ' de $shopName';
  return 'Bonjour $customerName, petit rappel$from : il reste '
      '$formattedAmount à régler. Merci !';
}
