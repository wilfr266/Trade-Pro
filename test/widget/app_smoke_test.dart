import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/routing/stock_app.dart';

void main() {
  testWidgets('sans configuration Supabase, explique comment compiler', (
    tester,
  ) async {
    await tester.pumpWidget(const ProviderScope(child: StockApp()));
    await tester.pumpAndSettle();

    expect(find.text('Configuration requise'), findsOneWidget);
    expect(find.textContaining('supabase.env.json'), findsOneWidget);
  });
}
