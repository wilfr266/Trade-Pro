import 'package:connectivity_plus/connectivity_plus.dart';

abstract interface class NetworkMonitor {
  Future<bool> hasNetworkInterface();
  Stream<bool> get availabilityChanges;
}

class ConnectivityService implements NetworkMonitor {
  ConnectivityService([Connectivity? connectivity])
    : _connectivity = connectivity ?? Connectivity();

  final Connectivity _connectivity;

  @override
  Stream<bool> get availabilityChanges => _connectivity.onConnectivityChanged
      .map(hasAnyNetworkInterface)
      .distinct();

  @override
  Future<bool> hasNetworkInterface() async =>
      hasAnyNetworkInterface(await _connectivity.checkConnectivity());

  static bool hasAnyNetworkInterface(Iterable<ConnectivityResult> results) =>
      results.any((result) => result != ConnectivityResult.none);
}
