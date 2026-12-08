// SPDX-License-Identifier: AGPL-3.0-only

/// Transport availability is a hint, not proof of Internet access.
enum ConnectivityHint { unknown, offline, available }

/// Coalesces link-restoration edges. No timers, probes or retries on its own.
/// A hidden/busy app may retain one pending edge until it can safely act.
class ReconnectGate {
  ConnectivityHint _lastKnown = ConnectivityHint.unknown;
  bool _pending = false;

  void observe(ConnectivityHint hint) {
    if (hint == ConnectivityHint.unknown) return;
    if (hint == ConnectivityHint.offline) {
      _pending = false;
    } else if (_lastKnown == ConnectivityHint.offline) {
      _pending = true;
    }
    _lastKnown = hint;
  }

  bool take({required bool active, required bool idle}) {
    if (!active || !idle || !_pending) return false;
    _pending = false;
    return true;
  }
}
