import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/shared/services/connectivity_service.dart';

void main() {
  test('reports no network interface when connectivity is none', () {
    expect(
      ConnectivityService.hasAnyNetworkInterface([ConnectivityResult.none]),
      isFalse,
    );
  });

  test('reports an available interface for Wi-Fi or mobile data', () {
    expect(
      ConnectivityService.hasAnyNetworkInterface([ConnectivityResult.wifi]),
      isTrue,
    );
    expect(
      ConnectivityService.hasAnyNetworkInterface([ConnectivityResult.mobile]),
      isTrue,
    );
  });
}
