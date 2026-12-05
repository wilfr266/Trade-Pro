import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/constants/app_constants.dart';
import '../../database/app_database.dart';

part 'database_provider.g.dart';

@Riverpod(keepAlive: true)
Future<AppDatabase> appDatabase(Ref ref) async {
  final documentsDirectory = await getApplicationDocumentsDirectory();
  final databaseFile = File(
    path.join(documentsDirectory.path, AppConstants.databaseFileName),
  );
  final database = AppDatabase.open(databaseFile);

  ref.onDispose(() => unawaited(database.close()));
  return database;
}
