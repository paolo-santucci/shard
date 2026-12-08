import 'package:shard_core/reconnect_gate.dart';
import 'package:test/test.dart';

void main() {
  test('only offline to available creates a refresh edge', () {
    final gate = ReconnectGate();
    bool take() => gate.take(active:true,idle:true);
    gate.observe(ConnectivityHint.available);
    expect(take(),isFalse);
    gate.observe(ConnectivityHint.offline);
    gate.observe(ConnectivityHint.unknown);
    expect(take(),isFalse);
    gate.observe(ConnectivityHint.available);
    gate.observe(ConnectivityHint.available);
    expect(take(),isTrue);
    expect(take(),isFalse);
    gate.observe(ConnectivityHint.unknown);
    gate.observe(ConnectivityHint.available);
    expect(take(),isFalse);
  });

  test('hidden and busy states defer one edge; another loss clears it', () {
    final gate = ReconnectGate();
    gate.observe(ConnectivityHint.offline);
    gate.observe(ConnectivityHint.available);
    expect(gate.take(active:false,idle:true),isFalse);
    expect(gate.take(active:true,idle:false),isFalse);
    gate.observe(ConnectivityHint.offline);
    expect(gate.take(active:true,idle:true),isFalse);
    gate.observe(ConnectivityHint.available);
    expect(gate.take(active:true,idle:true),isTrue);
    expect(gate.take(active:true,idle:true),isFalse);
  });
}
