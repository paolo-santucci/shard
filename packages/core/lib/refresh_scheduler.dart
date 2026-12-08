// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:async';

enum RefreshProvider { rss, youtube, instagram }

class RefreshJob {
  const RefreshJob(this.uri, this.provider, this.run);
  final Uri uri;
  final RefreshProvider provider;
  final Future<void> Function() run;
}

/// Bounded foreground scheduler. Each queued job is selected at most once;
/// a failed job cannot stop unrelated sources. The owner cancels in-flight I/O.
class RefreshScheduler {
  RefreshScheduler({
    this.rssLimit = 8,
    this.youtubeLimit = 4,
    this.instagramLimit = 1,
    this.perRssHost = 2,
    this.globalLimit = 10,
  }) {
    if ([rssLimit, youtubeLimit, instagramLimit, perRssHost, globalLimit]
        .any((limit) => limit < 1 || limit > 32)) {
      throw ArgumentError('Invalid refresh concurrency');
    }
  }

  final int rssLimit;
  final int youtubeLimit;
  final int instagramLimit;
  final int perRssHost;
  final int globalLimit;

  int _limit(RefreshProvider provider) => switch (provider) {
    RefreshProvider.rss => rssLimit,
    RefreshProvider.youtube => youtubeLimit,
    RefreshProvider.instagram => instagramLimit,
  };

  Future<void> run(
    Iterable<RefreshJob> jobs, {
    required bool Function() active,
    required void Function(RefreshJob, Object) onError,
  }) async {
    final unique = <Uri, RefreshJob>{for (final job in jobs) job.uri: job};
    final pending = unique.values.toList();
    final running = <RefreshJob, Future<void>>{};
    final providers = <RefreshProvider, int>{};
    final hosts = <String, int>{};

    bool canStart(RefreshJob job) =>
        (providers[job.provider] ?? 0) < _limit(job.provider) &&
        (job.provider != RefreshProvider.rss ||
         (hosts[job.uri.host] ?? 0) < perRssHost);

    while (pending.isNotEmpty || running.isNotEmpty) {
      if (!active()) pending.clear();
      while (active() && running.length < globalLimit) {
        final index = pending.indexWhere(canStart);
        if (index < 0) break;
        final job = pending.removeAt(index);
        providers.update(job.provider, (n) => n + 1, ifAbsent: () => 1);
        if (job.provider == RefreshProvider.rss) {
          hosts.update(job.uri.host, (n) => n + 1, ifAbsent: () => 1);
        }
        // Schedule after registration to handle even synchronously completed jobs.
        final task = Future<void>.microtask(() async {
          try {
            if (active()) await job.run();
          } catch (error) {
            onError(job, error);
          } finally {
            providers.update(job.provider, (n) => n - 1);
            if (job.provider == RefreshProvider.rss) {
              hosts.update(job.uri.host, (n) => n - 1);
            }
            // The task is already observed by Future.any below.
            unawaited(running.remove(job));
          }
        });
        running[job] = task;
      }
      if (running.isEmpty) break;
      await Future.any(running.values.toList());
    }
  }
}
