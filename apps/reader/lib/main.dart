// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shard_core/shard_core.dart' show webUri;
import 'package:shard_persistence/shard_persistence.dart';
import 'package:shard_source_rss/shard_source_rss.dart';

import 'l10n/generated/app_localizations.dart';

final databaseProvider = Provider<ReaderDatabase>((ref) {
  throw StateError('Database must be provided at the composition root.');
});
final entriesProvider = StreamProvider((ref) {
  return ref.watch(databaseProvider).watchEntries();
});
final statesProvider = StreamProvider((ref) {
  return ref.watch(databaseProvider).watchStates();
});
final subscriptionsProvider = StreamProvider((ref) {
  return ref.watch(databaseProvider).watchSubscriptions();
});
final membershipsProvider = StreamProvider((ref) {
  return ref.watch(databaseProvider).watchMemberships();
});

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final directory = await getApplicationSupportDirectory();
  await directory.create(recursive: true);
  final db = ReaderDatabase.open(File(
    directory.path + Platform.pathSeparator + 'shard.sqlite',
  ));
  runApp(ProviderScope(
    overrides: [databaseProvider.overrideWithValue(db)],
    child: const ShardApp(),
  ));
}

class ShardApp extends StatelessWidget {
  const ShardApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Shard',
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: ThemeData(colorSchemeSeed: Colors.indigo, useMaterial3: true),
      darkTheme: ThemeData(
        colorSchemeSeed: Colors.indigo,
        brightness: Brightness.dark,
        useMaterial3: true,
      ),
      home: const ReaderScreen(),
    );
  }
}

enum FeedFilter { all, unread, saved }

class ReaderScreen extends ConsumerStatefulWidget {
  const ReaderScreen({super.key});

  @override
  ConsumerState<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends ConsumerState<ReaderScreen>
    with WidgetsBindingObserver {
  final _client = PublicFeedClient();
  CancelToken? _request;
  bool _active = true;
  bool _refreshing = false;
  bool _cancelled = false;
  String? _selectedId;
  String? _sourceId;
  FeedFilter _filter = FeedFilter.all;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _active = state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    if (!_active) {
      _cancelled = true;
      _request?.cancel();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _request?.cancel();
    _client.close();
    super.dispose();
  }

  Future<void> _add() async {
    final labels = AppLocalizations.of(context)!;
    String draft = '';
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(labels.add),
        content: TextField(
          onChanged: (value) => draft = value,
          decoration: InputDecoration(labelText: labels.feedUrl),
          autofocus: true,
          onSubmitted: (value) => Navigator.pop(context, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(labels.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, draft),
            child: Text(labels.confirm),
          ),
        ],
      ),
    );
    if (value == null || !mounted) return;
    final uri = youtubeChannelFeed(value) ?? webUri(value);
    if (uri == null) {
      _message(labels.invalidUrl);
      return;
    }
    await _refresh([uri]);
  }

  void _message(String value) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  Future<void> _refresh(List<Uri> urls) async {
    if (_refreshing || !_active || urls.isEmpty) return;
    final labels = AppLocalizations.of(context)!;
    final db = ref.read(databaseProvider);
    _cancelled = false;
    setState(() => _refreshing = true);
    try {
      // Deliberately serial during the initial foreground spike.
      for (final uri in urls) {
        if (!_active || !mounted || _cancelled) break;
        final token = CancelToken();
        _request = token;
        try {
          final page = await _client.fetch(uri, token);
          if (_active && !token.isCancelled) await db.storePage(uri, page);
        } catch (_) {
          if (!token.isCancelled) _message(labels.refreshFailed);
        }
      }
    } finally {
      _request = null;
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _open(FeedEntry entry) async {
    setState(() => _selectedId = entry.id);
    await _write(() => ref.read(databaseProvider).setRead(entry.id, true));
  }

  Future<void> _write(Future<void> Function() action) async {
    final labels = AppLocalizations.of(context)!;
    try {
      await action();
    } catch (_) {
      _message(labels.refreshFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context)!;
    final entries = ref.watch(entriesProvider);
    final states = ref.watch(statesProvider).valueOrNull ?? <ItemState>[];
    final subscriptions =
        ref.watch(subscriptionsProvider).valueOrNull ?? <Subscription>[];
    final memberships =
        ref.watch(membershipsProvider).valueOrNull ?? <FeedEntrySource>[];
    final byId = {for (final state in states) state.itemId: state};
    final sourceEntries = memberships
        .where((m) => m.subscriptionId == _sourceId)
        .map((m) => m.itemId)
        .toSet();
    final all = entries.valueOrNull ?? <FeedEntry>[];
    final filtered = all.where((entry) {
      if (_sourceId != null && !sourceEntries.contains(entry.id)) return false;
      final state = byId[entry.id];
      return switch (_filter) {
        FeedFilter.all => true,
        FeedFilter.unread => state?.isRead != true,
        FeedFilter.saved => state?.saved == true,
      };
    }).toList();
    FeedEntry? selected;
    for (final entry in all) {
      if (entry.id == _selectedId) selected = entry;
    }
    final selectedEntry = selected;
    final db = ref.read(databaseProvider);

    Widget navigation() => ListView(
      children: [
        for (final filter in FeedFilter.values)
          ListTile(
            title: Text(switch (filter) {
              FeedFilter.all => labels.all,
              FeedFilter.unread => labels.unread,
              FeedFilter.saved => labels.saved,
            }),
            selected: _filter == filter && _sourceId == null,
            onTap: () => setState(() {
              _filter = filter;
              _sourceId = null;
              _selectedId = null;
            }),
          ),
        const Divider(),
        for (final source in subscriptions)
          ListTile(
            selected: _sourceId == source.id,
            title: Text(source.name),
            subtitle: Text(source.sourceType),
            onTap: () => setState(() {
              _sourceId = source.id;
              _filter = FeedFilter.all;
              _selectedId = null;
            }),
          ),
      ],
    );

    Widget listing() {
      if (entries.isLoading) {
        return const Center(child: CircularProgressIndicator());
      }
      if (entries.hasError) {
        return Center(child: Text(labels.refreshFailed));
      }
      if (filtered.isEmpty) return Center(child: Text(labels.empty));
      return ListView.builder(
        itemCount: filtered.length,
        itemBuilder: (context, index) {
          final entry = filtered[index];
          return ListTile(
            selected: entry.id == _selectedId,
            leading: Icon(entry.kind == 'video'
                ? Icons.play_circle_outline
                : Icons.article_outlined),
            title: Text(entry.title,
                style: TextStyle(
                  fontWeight: byId[entry.id]?.isRead == true
                      ? FontWeight.normal
                      : FontWeight.bold,
                )),
            trailing: byId[entry.id]?.saved == true
                ? const Icon(Icons.bookmark)
                : null,
            onTap: () => _open(entry),
          );
        },
      );
    }

    Widget detail() {
      if (selectedEntry == null) {
        return Center(child: Text(labels.selectItem));
      }
      final state = byId[selectedEntry.id];
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(selectedEntry.title,
              style: Theme.of(context).textTheme.headlineSmall),
          Wrap(
            children: [
              TextButton(
                onPressed: () => _write(
                    () => db.setRead(selectedEntry.id, state?.isRead != true)),
                child: Text(state?.isRead == true
                    ? labels.markUnread
                    : labels.markRead),
              ),
              TextButton(
                onPressed: () => _write(
                    () => db.setSaved(selectedEntry.id, state?.saved != true)),
                child: Text(state?.saved == true ? labels.unsave : labels.save),
              ),
            ],
          ),
          Text(labels.partial, style: Theme.of(context).textTheme.labelMedium),
          const SizedBox(height: 12),
          SelectableText(plainFeedText(selectedEntry.feedContent)),
          if (selectedEntry.url != null) SelectableText(selectedEntry.url!),
        ],
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(labels.appTitle),
        actions: [
          if (_refreshing)
            IconButton(
              tooltip: labels.cancel,
              onPressed: () {
                _cancelled = true;
                _request?.cancel();
              },
              icon: const Icon(Icons.close),
            ),
          IconButton(
            tooltip: labels.add,
            onPressed: _refreshing ? null : _add,
            icon: const Icon(Icons.add),
          ),
          IconButton(
            tooltip: labels.refresh,
            onPressed: _refreshing
                ? null
                : () => _refresh(
                      subscriptions
                          .where((source) => source.enabled)
                          .map((source) => Uri.parse(source.url))
                          .toList(),
                    ),
            icon: const Icon(Icons.refresh),
          ),
        ],
        bottom: _refreshing
            ? PreferredSize(
                preferredSize: const Size.fromHeight(4),
                child: Semantics(
                  label: labels.loading,
                  child: const LinearProgressIndicator(),
                ),
              )
            : null,
      ),
      drawer: MediaQuery.sizeOf(context).width < 1200
          ? Drawer(child: SafeArea(child: navigation()))
          : null,
      body: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 600) {
            return selectedEntry == null
                ? listing()
                : Column(
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: IconButton(
                          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                          onPressed: () => setState(() => _selectedId = null),
                          icon: const Icon(Icons.arrow_back),
                        ),
                      ),
                      Expanded(child: detail()),
                    ],
                  );
          }
          return Row(
            children: [
              if (constraints.maxWidth >= 1200) ...[
                SizedBox(width: 220, child: navigation()),
                const VerticalDivider(width: 1),
              ],
              SizedBox(width: 320, child: listing()),
              const VerticalDivider(width: 1),
              Expanded(child: detail()),
            ],
          );
        },
      ),
    );
  }
}
