import 'dart:async';
import 'package:shard_core/refresh_scheduler.dart';
import 'package:test/test.dart';

void main() {
  test('bounds concurrency per RSS host and globally, continues after failure', () async {
    var running = 0;
    var peak = 0;
    var same = 0;
    var samePeak = 0;
    var finished = 0;
    var failed = 0;
    final jobs = [
      for (var i = 0; i < 12; i++)
        RefreshJob(Uri.parse('https://' + (i < 6 ? 'same' : 'other') + '.test/$i'),
          RefreshProvider.rss, () async {
            running++;
            if (running > peak) peak = running;
            if (i < 6) {
              same++;
              if (same > samePeak) samePeak = same;
            }
            try {
              await Future<void>.delayed(const Duration(milliseconds: 2));
              if (i == 0) throw StateError('fixture');
              finished++;
            } finally {
              running--;
              if (i < 6) same--;
            }
          }),
    ];
    await RefreshScheduler(globalLimit: 3, perRssHost: 2).run(
      jobs, active: () => true, onError: (_, _) => failed++);
    expect(peak, 3);
    expect(samePeak, 2);
    expect(finished, 11);
    expect(failed, 1);
  });

  test('cancellation stops queued jobs', () async {
    var active = true;
    var calls = 0;
    final gate = Completer<void>();
    final jobs = [
      for (var i = 0; i < 4; i++)
        RefreshJob(Uri.parse('https://same.test/$i'), RefreshProvider.rss,
          () async { calls++; await gate.future; }),
    ];
    final run = RefreshScheduler(globalLimit: 1).run(
      jobs, active: () => active, onError: (_, _) {});
    await Future<void>.delayed(Duration.zero);
    active = false;
    gate.complete();
    await run;
    expect(calls, 1);
  });
}
