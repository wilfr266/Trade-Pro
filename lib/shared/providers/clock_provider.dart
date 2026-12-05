import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Horloge de l'application (remplaçable dans les tests).
final clockProvider = Provider<DateTime Function()>((ref) => DateTime.now);
