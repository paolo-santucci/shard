// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:shard_core/reconnect_gate.dart';

ConnectivityHint _hint(List<ConnectivityResult> values) {
  if (values.isEmpty) return ConnectivityHint.unknown;
  return values.every((value) => value == ConnectivityResult.none)
      ? ConnectivityHint.offline : ConnectivityHint.available;
}

/// Observe the platform's existing network signals; no external reachability
/// probe, poll timer, subprocess or daemon. A missing NetworkManager/DBus
/// connection is unknown, not offline. The initial snapshot cannot replace a
/// newer stream event.
Stream<ConnectivityHint> platformConnectivityHints() {
  StreamSubscription<List<ConnectivityResult>>? subscription;
  var sawEvent = false;
  var stopped = false;
  late final StreamController<ConnectivityHint> controller;
  void publish(ConnectivityHint value) {
    if (!stopped) controller.add(value);
  }
  Future<void> start() async {
    try {
      final connectivity = Connectivity();
      subscription = connectivity.onConnectivityChanged.listen((values) {
        sawEvent = true;
        publish(_hint(values));
      }, onError: (Object error, StackTrace stack) {
        sawEvent = true;
        publish(ConnectivityHint.unknown);
      });
      final initial = await connectivity.checkConnectivity();
      if (!sawEvent) publish(_hint(initial));
    } catch (_) {
      if (!sawEvent) publish(ConnectivityHint.unknown);
    }
  }
  controller = StreamController<ConnectivityHint>(
    onListen: () => unawaited(start()),
    onCancel: () async {
      stopped = true;
      try {
        await subscription?.cancel();
      } finally {
        // A cancelled listener does not need to drain the controller. Do not
        // await close here: its completion can depend on cancellation itself.
        unawaited(controller.close());
      }
    },
  );
  return controller.stream;
}
