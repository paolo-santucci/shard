// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shard_core/refresh_scheduler.dart';
import 'package:shard_core/reconnect_gate.dart';
import 'package:shard_core/portable_template.dart';
import 'package:shard_core/shard_core.dart'
    show
        webUri,
        SourceFailure,
        FailureType,
        instagramProfile,
        completeSourceInput,
        FeedPage,
        SourceType;
import 'package:shard_persistence/shard_persistence.dart';
import 'package:shard_content_processing/shard_content_processing.dart' show extractArticle, formatFeedContent;
import 'package:shard_content_export/shard_content_export.dart';
import 'package:shard_media/shard_media.dart' show CachedImage;
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:shard_source_rss/shard_source_rss.dart';
import 'package:shard_source_rss/youtube_handle.dart';
import 'package:shard_source_instagram/shard_source_instagram.dart'
    show SocialMedia, decodeSocialContent;

import 'l10n/generated/app_localizations.dart';
import 'embedded_browser.dart';
import 'player_pages.dart';
import 'instagram_controller.dart';
import 'instagram_settings.dart';
import 'social_media_view.dart';
import 'cached_article_image.dart';
import 'sync_controller.dart';
import 'diagnostics.dart';
import 'recovery.dart';
import 'view_preferences.dart';
import 'connectivity_hints.dart';
import 'social_preview.dart';
import 'article_search.dart';
import 'export_history_dialog.dart';
import 'package:shard_persistence/public_sync_domain.dart';

final connectivityHintsProvider = Provider<Stream<ConnectivityHint>>(
  (ref) => const Stream.empty(),
);
final instagramProvider = ChangeNotifierProvider<InstagramController>(
  (ref) => InstagramController(),
);
final diagnosticsProvider = Provider<DiagnosticLog?>((ref) => null);
final recoveryProvider = Provider<RecoveryService?>((ref)=>null);
final recoveryStartupProvider = Provider<RecoveryStartup>((ref)=>RecoveryStartup.none);

final databaseProvider = Provider<ReaderDatabase>((ref) {
  throw StateError('Database must be provided at the composition root.');
});
final feedWindowProvider = StreamProvider.autoDispose.family<FeedWindow,FeedWindowQuery>((ref,query) =>
  ref.watch(databaseProvider).watchFeedWindow(query));
final selectedEntryProvider = StreamProvider.autoDispose.family<FeedRow?,String>((ref,id) =>
  ref.watch(databaseProvider).watchEntryView(id));
final subscriptionsProvider = StreamProvider((ref) {
  return ref.watch(databaseProvider).watchSubscriptions();
});
final itemMembershipsProvider = StreamProvider.autoDispose.family<List<FeedEntrySource>,String>((ref,id) =>
  ref.watch(databaseProvider).watchItemMemberships(id));

final foldersProvider = StreamProvider((ref) => ref.watch(databaseProvider).watchFolders());
final folderMembershipsProvider = StreamProvider((ref) => ref.watch(databaseProvider).watchFolderMemberships());
final articleProvider = StreamProvider.autoDispose.family((ref, String id) {
  return ref.watch(databaseProvider).watchArticle(id);
});

RandomAccessFile? _installationLock;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final directory = await getApplicationSupportDirectory();
  await directory.create(recursive: true);
  final recovery = RecoveryService(directory);
  final startupRecovery = await recovery.restoreAtStartup();
  // Keep the advisory lock alive for the process. The offline recovery
  // adapter refuses to operate while another Shard instance holds it.
  final lock = await File(directory.path + Platform.pathSeparator + '.shard.lock')
      .open(mode: FileMode.append);
  try {
    await lock.lock(FileLock.exclusive);
    _installationLock = lock;
  } catch (_) {
    await lock.close();
    rethrow;
  }
  assert(_installationLock != null);
  final db = ReaderDatabase.open(File(
    directory.path + Platform.pathSeparator + 'shard.sqlite',
  ));
  final cache = await articleMediaCache();
  final cacheMb = int.tryParse(await db.getSetting('cache_limit_mb') ?? '') ?? 500;
  await cache.setLimit(cacheMb.clamp(0, 10000) * 1000000);
  runApp(ProviderScope(
    overrides: [databaseProvider.overrideWithValue(db),
      connectivityHintsProvider.overrideWithValue(platformConnectivityHints()),
      diagnosticsProvider.overrideWithValue(DiagnosticLog(Directory(directory.path + Platform.pathSeparator + 'diagnostics'))),
      recoveryProvider.overrideWithValue(recovery),
      recoveryStartupProvider.overrideWithValue(startupRecovery)],
    child: const ShardApp(),
  ));
}

final themeModeProvider = StateProvider<ThemeMode>((ref)=>ThemeMode.system);

class ShardApp extends ConsumerWidget {
  const ShardApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp(
      themeMode: ref.watch(themeModeProvider),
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

const _instagramHosts = {'instagram.com', 'www.instagram.com'};
const _instagramKinds = {'image', 'carousel', 'reel'};

enum FeedFilter { all, unread, saved }

class ReaderScreen extends ConsumerStatefulWidget {
  const ReaderScreen({super.key});

  @override
  ConsumerState<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends ConsumerState<ReaderScreen>
    with WidgetsBindingObserver {
  final _client = PublicFeedClient();
  late final SyncController _sync;
  SyncStatus _syncStatus = SyncStatus.disconnected;
  final _requests = <CancelToken>{};
  int _refreshTotal = 0;
  int _refreshDone = 0;
  final _sourceStatus = <String, (DiagnosticEvent, FailureType?)>{};
  final _searchFocus = FocusNode();
  final _listFocus = FocusNode();
  final _listScroll = ScrollController();
  final _feedOrder = FeedOrder();
  Set<String> _hiddenShorts = {};
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  HomeView _home = HomeView.all;
  ListMode _listMode = ListMode.automatic;
  bool _acceptNew = false;
  bool _navigationVisible = true;
  bool _fullDetail = false;
  double _navigationWidth = 220;
  double _listWidth = 320;
  double _readerScale=1;
  double _readerWidth=760;
  String? _lastView;
  int _windowLimit=100;
  int _loadedWindowLimit=0;
  FeedWindow? _previousWindow;
  CancelToken? _articleRequest;
  DateTime? _hiddenAt;
  String _query = '';
  bool _articleLoading = false;
  bool _showFeed = false;
  bool _exporting = false;
  bool _active = true;
  bool _refreshing = false;
  bool _automaticRunning = false;
  bool _initialized = false;
  bool _resumeRequested = false;
  final _reconnect = ReconnectGate();
  StreamSubscription<ConnectivityHint>? _connectivitySubscription;
  bool _cancelled = false;
  String? _selectedId;
  String? _sourceId;
  String? _folderId;
  String? _sourceType;
  FeedFilter _filter = FeedFilter.all;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _listScroll.addListener(_listScrolled);
    _sync = SyncController(ref.read(databaseProvider), (status) {
      if (mounted) {
        setState(() => _syncStatus = status);
        _log(switch (status) {
          SyncStatus.disconnected => DiagnosticEvent.syncDisconnected,
          SyncStatus.ready => DiagnosticEvent.syncReady,
          SyncStatus.running => DiagnosticEvent.syncRunning,
          SyncStatus.success => DiagnosticEvent.syncSuccess,
          SyncStatus.failed => DiagnosticEvent.syncFailure,
          SyncStatus.suspended => DiagnosticEvent.syncSuspended,
        });
      }
    });
    _connectivitySubscription = ref.read(connectivityHintsProvider).listen((hint) {
      _reconnect.observe(hint);
      _drainAutomaticRefresh();
    }, onError: (Object error, StackTrace stack) {
      // A platform signal is advisory; normal startup/manual refresh works.
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_initialize());
    });
  }

  Future<void> _initialize() async {
    final recovery = ref.read(recoveryStartupProvider);
    if (recovery != RecoveryStartup.none && mounted) {
      final labels = AppLocalizations.of(context)!;
      _message(recovery == RecoveryStartup.restored ? labels.recoveryRestored : labels.recoveryFailed);
    }
    await _loadViewPreferences();
    if (!mounted) return;
    await _sync.initialize();
    if (!mounted) return;
    await ref.read(instagramProvider).initialize();
    if (!mounted) return;
    _initialized = true;
    _resumeRequested = true;
    _drainAutomaticRefresh();
  }

  Future<void> _loadViewPreferences() async {
    final db = ref.read(databaseProvider);
    final home = enumPreference(HomeView.values,await db.getSetting('home_view'),HomeView.all);
    final rawShorts = await db.getSetting('hide_shorts');
    Set<String> hiddenShorts = {};
    if(rawShorts!=null) {
      try {
        final decoded=jsonDecode(rawShorts);
        if(decoded is List) hiddenShorts=decoded.whereType<String>().toSet();
      } on FormatException { /* use safe default */ }
    }
    final mode = enumPreference(ListMode.values,await db.getSetting('list_mode'),ListMode.automatic);
    final theme = enumPreference(ThemeMode.values,await db.getSetting('theme_mode'),ThemeMode.system);
    final scale=boundedPreference(await db.getSetting('reader_scale'),1,0.8,1.8);
    final width=boundedPreference(await db.getSetting('reader_width'),760,420,1200);
    if (!mounted) return;
    ref.read(themeModeProvider.notifier).state = theme;
    setState(() {
      _home = home;
      _listMode = mode;
      _hiddenShorts = hiddenShorts;
      _readerScale=scale;
      _readerWidth=width;
      _filter = home == HomeView.unread ? FeedFilter.unread : home == HomeView.saved ? FeedFilter.saved : FeedFilter.all;
      _sourceType = {HomeView.rss,HomeView.youtube,HomeView.instagram}.contains(home) ? home.name : null;
    });
  }

  void _listScrolled() {
    if (mounted && _listScroll.hasClients && _listScroll.offset < 1 && _feedOrder.pending > 0) {
      setState(()=>_acceptNew=true);
    }
  }

  void _toggleNavigation() {
    if (MediaQuery.sizeOf(context).width < 1200) {
      _scaffoldKey.currentState?.openDrawer();
    } else {
      setState(()=>_navigationVisible=!_navigationVisible);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _active = state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    _sync.setActive(_active);
    if (!_active) {
      _hiddenAt ??= DateTime.now();
      _cancelled = true;
      for (final token in _requests) { token.cancel(); }
      _articleRequest?.cancel();
    } else if (state == AppLifecycleState.resumed && _hiddenAt != null) {
      final elapsed = DateTime.now().difference(_hiddenAt!);
      _hiddenAt = null;
      if (elapsed >= const Duration(minutes: 5)) _resumeRequested = true;
    }
    if (_active) _drainAutomaticRefresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_connectivitySubscription?.cancel());
    for (final token in _requests) { token.cancel(); }
    _articleRequest?.cancel();
    _client.close();
    _sync.dispose();
    _searchFocus.dispose();
    _listFocus.dispose();
    _listScroll.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final labels = AppLocalizations.of(context)!;
    String draft = '';
    final input = await showDialog<String>(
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
    if (input == null || !mounted) return;
    final value = completeSourceInput(input);
    final handle = youtubeHandle(value);
    final uri = handle == null
        ? youtubeChannelFeed(value) ?? webUri(value)
        : await _resolveHandle(handle);
    if (!mounted || (handle != null && uri == null)) return;
    if (uri == null) {
      _message(labels.invalidUrl);
      return;
    }
    if (_instagramHosts.contains(uri.host.toLowerCase())) {
      final profile = instagramProfile(value);
      if (profile == null) {
        _message(labels.instagramInvalid);
        return;
      }
      final db = ref.read(databaseProvider);
      await _write(
        () => db.storePage(
          profile,
          FeedPage(
            title: '@' + profile.pathSegments.first,
            sourceType: SourceType.instagram,
            items: [],
          ),
        ),
      );
      if (!mounted) return;
      if (ref.read(instagramProvider).canFetch(profile)) {
        await _refresh([profile]);
      } else {
        _message(_bookmarkReason(labels));
      }
      return;
    }
    await _refresh([uri], discover: true);
  }

  /// Why a profile is only a bookmark in the current connection state.
  String _bookmarkReason(AppLocalizations labels) =>
      switch (ref.read(instagramProvider).status) {
        InstagramStatus.disconnected => labels.instagramManual,
        InstagramStatus.expired => labels.refreshSessionExpired,
        InstagramStatus.connected => labels.instagramNotCovered,
      };

  RefreshProvider _providerOf(Uri uri) {
    final host = uri.host.toLowerCase();
    return _instagramHosts.contains(host)
        ? RefreshProvider.instagram
        : youtubeHosts.contains(host)
        ? RefreshProvider.youtube
        : RefreshProvider.rss;
  }

  String _failureLabel(FailureType? type, AppLocalizations labels) =>
      switch (type) {
        FailureType.rateLimited => labels.refreshRateLimited,
        FailureType.accessDenied => labels.refreshAccessDenied,
        FailureType.resourceNotFound => labels.refreshNotFound,
        FailureType.timeout => labels.refreshTimeout,
        FailureType.networkUnavailable => labels.refreshNoConnection,
        FailureType.unsupportedContent ||
        FailureType.malformedResponse => labels.refreshUnsupported,
        FailureType.sessionExpired => labels.refreshSessionExpired,
        _ => labels.refreshFailed,
      };

  Future<Uri?> _resolveHandle(String handle) async {
    final labels=AppLocalizations.of(context)!;
    var key='';
    final action=await showDialog<String>(
      context:context,
      builder:(context)=>AlertDialog(
        title:Text(labels.resolveHandle+' '+handle),
        content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
          Text(labels.handleExplanation),
          TextField(obscureText:true,autocorrect:false,enableSuggestions:false,
            decoration:InputDecoration(labelText:labels.handleApiKey),
            onChanged:(v)=>key=v.trim()),
        ])),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(context),child:Text(labels.cancel)),
          TextButton(onPressed:()=>Navigator.pop(context,'manual'),child:Text(labels.manualChannelId)),
          FilledButton(onPressed:()=>Navigator.pop(context,'resolve'),child:Text(labels.resolveHandle)),
        ],
      ),
    );
    if(!mounted || action==null) return null;
    if(action=='manual') {
      final id=await _askText(labels.manualChannelId,'');
      if(!mounted || id==null) return null;
      final uri=youtubeChannelFeed(id);
      if(uri==null) _message(labels.invalidUrl);
      return uri;
    }
    if(!_active || key.isEmpty) {
      _message(labels.handleFailed);
      return null;
    }
    final resolver=YoutubeHandleResolver();
    final token=CancelToken();
    _requests.add(token);
    try {
      final uri=await resolver.resolve(handle,key,token);
      return mounted && _active && !token.isCancelled?uri:null;
    } catch (_) {
      if(mounted && _active) _message(labels.handleFailed);
      return null;
    } finally {
      key='';
      _requests.remove(token);
      resolver.close();
    }
  }

  void _log(DiagnosticEvent event, {DiagnosticSource? source, int? elapsedMs, FailureType? failure}) {
    final log = ref.read(diagnosticsProvider);
    if (log != null) {
      unawaited(log.record(event,source:source,elapsedMs:elapsedMs,failureCode:failure?.index)
        .catchError((Object _) {}));
    }
  }

  void _refreshStatus(Uri uri, DiagnosticEvent event, Stopwatch watch, {FailureType? failure}) {
    if (!mounted) return;
    final source = switch (_providerOf(uri)) {
      RefreshProvider.rss => DiagnosticSource.rss,
      RefreshProvider.youtube => DiagnosticSource.youtube,
      RefreshProvider.instagram => DiagnosticSource.instagram,
    };
    setState(() => _sourceStatus[uri.toString()] = (event, failure));
    _log(
      event,
      source: source,
      elapsedMs: watch.elapsedMilliseconds,
      failure: failure,
    );
  }

  String _sourceSubtitle(Subscription source, AppLocalizations labels) {
    if (source.sourceType == 'instagram' &&
        !ref.read(instagramProvider).canFetch(Uri.parse(source.url)))
      return _bookmarkReason(labels);
    final status = _sourceStatus[source.url];
    final parts = <String>[source.sourceType];
    if (source.lastRefresh != null) {
      final local = source.lastRefresh!.toLocal();
      final material = MaterialLocalizations.of(context);
      parts.add(labels.lastSuccess + ': ' + material.formatShortDate(local) + ' ' +
          material.formatTimeOfDay(TimeOfDay.fromDateTime(local)));
    }
    if (status != null) {
      final (event,failure) = status;
      parts.add(switch (event) {
        DiagnosticEvent.refreshSuccess => labels.refreshSuccess,
        DiagnosticEvent.refreshCancelled => labels.refreshCancelled,
        DiagnosticEvent.refreshSkipped => labels.refreshCooldown,
        _ => _failureLabel(failure, labels),
      });
    }
    return parts.join('\n');
  }

  void _message(String value) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  void _drainAutomaticRefresh() {
    if (!mounted || !_initialized || !_active || _refreshing || _automaticRunning) return;
    final reconnected = _reconnect.take(active:true,idle:true);
    if (!_resumeRequested && !reconnected) return;
    _resumeRequested = false;
    unawaited(_autoRefresh());
  }

  Future<void> _autoRefresh() async {
    if (!mounted || !_active || _refreshing || _automaticRunning) return;
    _automaticRunning = true;
    try {
      final db = ref.read(databaseProvider);
      await _sync.run();
      if (!mounted || !_active) return;
      final sources = await db.getSubscriptions();
      if (!mounted || !_active) return;
      final now = DateTime.now().toUtc();
      final rssMinutes = await _settingLimit(db, 'rss_minutes', 5, 1440);
      final youtubeMinutes = await _settingLimit(
        db,
        'youtube_minutes',
        10,
        1440,
      );
      final instagramMinutes = await _settingLimit(
        db,
        'instagram_minutes',
        15,
        1440,
      );
      final due = sources
          .where((s) {
            final minimum = Duration(
              minutes: switch (s.sourceType) {
                'youtube' => youtubeMinutes,
                'instagram' => instagramMinutes,
                _ => rssMinutes,
              },
            );
            return s.enabled &&
                (s.blockedUntil == null || !now.isBefore(s.blockedUntil!)) &&
                (s.lastRefresh == null ||
                    now.difference(s.lastRefresh!) >= minimum);
          })
          .map((s) => Uri.parse(s.url))
          .toList();
      await _refresh(due, automatic: true);
      if (mounted && _active) {
        final configured = int.tryParse(await db.getSetting('retention_days') ?? '') ?? 90;
        await db.applyConfiguredRetention(now, configured);
      }
    } catch (_) {
      if (mounted) _message(AppLocalizations.of(context)!.refreshFailed);
    } finally {
      _automaticRunning = false;
      _drainAutomaticRefresh();
    }
  }

  Future<void> _refresh(
    List<Uri> urls, {
    bool discover = false,
    bool automatic = false,
  }) async {
    final instagram = ref.read(instagramProvider);
    // Profiles the current session cannot read stay manual bookmarks.
    urls = urls
        .where(
          (uri) =>
              _providerOf(uri) != RefreshProvider.instagram ||
              instagram.canFetch(uri),
        )
        .toList();
    final stories = !discover && instagram.storiesDue(manual: !automatic);
    if (_refreshing || !_active || (urls.isEmpty && !stories)) return;
    final labels = AppLocalizations.of(context)!;
    final db = ref.read(databaseProvider);
    _cancelled = false;
    setState(() {
      _refreshing = true;
      _refreshTotal = urls.toSet().length + (stories ? 1 : 0);
      _refreshDone = 0;
    });
    var failures = 0;
    FailureType? lastFailure;
    bool active() => mounted && _active && !_cancelled;
    try {
      final previous = {for (final source in await db.getSubscriptions()) source.url: source};
      final scheduler = RefreshScheduler(
        rssLimit: await _settingLimit(db, 'rss_concurrency', 8, 8),
        youtubeLimit: await _settingLimit(db, 'youtube_concurrency', 4, 4),
        perRssHost: await _settingLimit(db, 'rss_per_host', 2, 2),
      );
      await scheduler.run(
        [
          for (final uri in urls.toSet())
            RefreshJob(
              uri,
              previous[uri.toString()]?.sourceType == 'youtube'
                  ? RefreshProvider.youtube
                  : _providerOf(uri),
              () async {
                final subscription = previous[uri.toString()];
                final now = DateTime.now().toUtc();
                final token = CancelToken();
                final elapsed = Stopwatch()..start();
                _requests.add(token);
                try {
                  if (!active()) return;
                  if (subscription?.blockedUntil != null &&
                      now.isBefore(subscription!.blockedUntil!)) {
                    _refreshStatus(
                      uri,
                      DiagnosticEvent.refreshSkipped,
                      elapsed,
                    );
                    return;
                  }
                  final result = _providerOf(uri) == RefreshProvider.instagram
                      ? FeedFetch(
                          uri,
                          await instagram.fetchPosts(uri, token),
                          null,
                          null,
                        )
                      : await _client.fetchConditional(
                          uri,
                          token,
                          etag: subscription?.etag,
                          lastModified: subscription?.lastModified,
                          discover: discover && subscription == null,
                        );
                  if (!active() || token.isCancelled) {
                    _refreshStatus(
                      uri,
                      DiagnosticEvent.refreshCancelled,
                      elapsed,
                    );
                    return;
                  }
                  if (result.page != null) {
                    await db.storePage(
                      subscription == null ? result.uri : uri,
                      result.page!,
                      etag: result.etag,
                      lastModified: result.lastModified,
                      expectedExistingId: subscription?.id,
                    );
                  } else if (subscription != null) {
                    await db.markRefreshed(subscription.id);
                  }
                  _refreshStatus(uri, DiagnosticEvent.refreshSuccess, elapsed);
                } on SourceFailure catch (failure) {
                  _refreshStatus(
                    uri,
                    token.isCancelled
                        ? DiagnosticEvent.refreshCancelled
                        : DiagnosticEvent.refreshFailure,
                    elapsed,
                    failure: failure.type,
                  );
                  if (subscription != null && active()) {
                    final until =
                        failure.retryAfter ??
                        (failure.type == FailureType.accessDenied ||
                                failure.type == FailureType.resourceNotFound
                            // A missing Instagram permission is fixed by
                            // reconnecting: keep only the provider minimum.
                            ? now.add(
                                _providerOf(uri) == RefreshProvider.instagram
                                    ? const Duration(minutes: 15)
                                    : const Duration(hours: 1),
                              )
                            : null);
                    if (until != null)
                      await db.blockSource(subscription.id, until);
                    if (failure.type == FailureType.accessDenied &&
                        await (_sync.domain?.isSourceAuthorized(
                              subscription.id,
                            ) ??
                            Future.value(false))) {
                      await _sync.suspend();
                    }
                  }
                  if (active()) {
                    failures++;
                    lastFailure = failure.type;
                  }
                } catch (_) {
                  _refreshStatus(uri, DiagnosticEvent.refreshFailure, elapsed);
                  if (active()) failures++;
                } finally {
                  _requests.remove(token);
                  if (mounted) setState(() => _refreshDone++);
                }
              },
            ),
          if (stories)
            RefreshJob(
              Uri.https('www.instagram.com', '/stories/'),
              RefreshProvider.instagram,
              () async {
                final token = CancelToken();
                _requests.add(token);
                try {
                  await instagram.refreshStories(token);
                } on SourceFailure catch (failure) {
                  _log(
                    token.isCancelled
                        ? DiagnosticEvent.refreshCancelled
                        : DiagnosticEvent.refreshFailure,
                    source: DiagnosticSource.instagram,
                    failure: failure.type,
                  );
                  if (active()) {
                    failures++;
                    lastFailure = failure.type;
                  }
                } finally {
                  _requests.remove(token);
                  if (mounted) setState(() => _refreshDone++);
                }
              },
            ),
        ],
        active: active,
        onError: (_, _) {
          failures++;
        },
      );
      if (failures > 0 && active()) {
        _message(
          !discover
              ? labels.refreshFailed
              : _providerOf(urls.single) == RefreshProvider.youtube &&
                    lastFailure != FailureType.networkUnavailable &&
                    lastFailure != FailureType.timeout
              ? labels.youtubeChannelHint
              : labels.addFailed(_failureLabel(lastFailure, labels)),
        );
      }
      if (active()) _sync.schedule();
    } catch (_) {
      if (active()) _message(labels.refreshFailed);
    } finally {
      if (mounted) setState(() => _refreshing = false);
      _drainAutomaticRefresh();
    }
  }

  Future<int> _settingLimit(ReaderDatabase db, String key, int fallback, int ceiling) async {
    final configured = int.tryParse(await db.getSetting(key) ?? '');
    return configured == null ? fallback : configured.clamp(1, ceiling);
  }

  Future<void> _open(FeedEntry entry) async {
    _articleRequest?.cancel();
    setState(() {
      _selectedId = entry.id;
      _articleLoading = false;
      _showFeed = false;
    });
    final db = ref.read(databaseProvider);
    await _write(() => db.setRead(entry.id, true));
    if (!mounted || !_active || entry.kind != 'article' || _selectedId != entry.id) return;
    final uri = webUri(entry.url);
    if (uri == null) return;
    final cached = await db.getArticle(entry.id);
    if (!mounted || !_active || _selectedId != entry.id || cached != null) return;
    final token = CancelToken();
    _articleRequest = token;
    setState(() => _articleLoading = true);
    try {
      final page = await _client.fetchArticle(uri, token);
      final article = extractArticle(page.markup, page.uri);
      if (article != null && !token.isCancelled && _active) {
        await db.storeArticle(entry.id, article.markdown, article.plainText, article.canonicalUrl);
      }
    } catch (_) {
      // The cached feed preview remains readable.
      if (mounted && !token.isCancelled) _log(DiagnosticEvent.articleFailure,source:DiagnosticSource.rss);
    } finally {
      if (mounted && identical(_articleRequest, token)) {
        _articleRequest = null;
        setState(() => _articleLoading = false);
      }
    }
  }

  Future<void> _openExternal(String? raw) async {
    final url = webUri(raw);
    if (url == null ||
        !await launchUrl(url, mode: LaunchMode.externalApplication)) {
      if (mounted) _message(AppLocalizations.of(context)!.externalFailed);
    }
  }

  Future<void> _playSocial(SocialMedia video, Uri? original) async {
    final file = video.url;
    if (file == null || !mounted || !_active) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => EmbeddedBrowser(
          url: original ?? Uri.https('www.instagram.com', '/'),
          player: (_) => directVideoPage(file, poster: video.poster),
        ),
      ),
    );
  }

  Future<void> _instagramSettings() async {
    final instagram = ref.read(instagramProvider);
    final before = instagram.status;
    await showDialog<void>(
      context: context,
      builder: (_) => InstagramSettingsDialog(instagram),
    );
    if (!mounted ||
        before == InstagramStatus.connected ||
        instagram.status != InstagramStatus.connected)
      return;
    // Turn existing bookmarks into feeds at once, without waiting for the
    // next refresh or for their freshness interval.
    final sources = await ref.read(databaseProvider).getSubscriptions();
    if (!mounted) return;
    await _refresh([
      for (final source in sources)
        if (source.enabled && source.sourceType == 'instagram')
          Uri.parse(source.url),
    ]);
  }

  Future<void> _embedded(FeedEntry entry) async {
    final url = webUri(entry.url);
    if (url == null || !mounted || !_active) return;
    final db = ref.read(databaseProvider);
    final isVideo = {'video','shortVideo'}.contains(entry.kind) && entry.id.startsWith('youtube:');
    final videoId = isVideo ? entry.id.substring('youtube:'.length) : null;
    final position = isVideo
        ? int.tryParse(await db.getSetting('playback:' + entry.id) ?? '') ?? 0
        : 0;
    if (!mounted || !_active) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => EmbeddedBrowser(
          url: url,
          player: videoId == null
              ? null
              : (start) => youtubePlayerPage(videoId, startSeconds: start),
          startSeconds: position,
          onPosition: isVideo
              ? (seconds) =>
                    db.setSetting('playback:' + entry.id, seconds.toString())
              : null,
        ),
      ),
    );
  }

  Future<String?> _askText(String title, String initial) {
    var value = initial;
    final labels = AppLocalizations.of(context)!;
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextFormField(initialValue: initial, autofocus: true,
          onChanged: (v) => value = v, onFieldSubmitted: (v) => Navigator.pop(context, v)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(labels.cancel)),
          FilledButton(onPressed: () => Navigator.pop(context, value), child: Text(labels.confirm)),
        ],
      ),
    );
  }

  Future<void> _addFolder() async {
    final db = ref.read(databaseProvider);
    final labels = AppLocalizations.of(context)!;
    final name = await _askText(labels.newFolder, '');
    if (name != null && name.trim().isNotEmpty && mounted) {
      await _write(() async { await db.createFolder(name); });
    }
  }

  Future<void> _folderAction(Folder folder, String action) async {
    final db = ref.read(databaseProvider);
    final labels = AppLocalizations.of(context)!;
    if (action == 'share') {
      final confirmed = await showDialog<bool>(
        context:context,
        builder:(context)=>AlertDialog(
          title:Text(labels.syncFolder),
          content:Text(folder.name+'\n\n'+labels.syncFolderConsent),
          actions:[
            TextButton(onPressed:()=>Navigator.pop(context,false),child:Text(labels.cancel)),
            FilledButton(onPressed:()=>Navigator.pop(context,true),child:Text(labels.confirm)),
          ],
        ),
      );
      if (confirmed == true && mounted) {
        try {
          await _sync.domain!.authorizeFolder(folder.id);
          _sync.schedule();
          if (mounted) _message(labels.syncReady);
        } catch (_) {
          if (mounted) _message(labels.syncFolderFailed);
        }
      }
    } else if (action == 'rename') {
      final shared = await (_sync.domain?.isFolderShared(folder.id) ?? Future.value(false));
      if (!mounted) return;
      final name = await _askText(shared ? labels.syncFolderRename : labels.rename, folder.name);
      if (name != null && mounted) await _write(() => db.renameFolder(folder.id, name));
    } else if (action == 'delete') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(labels.removeFolder), content: Text(folder.name),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(labels.cancel)),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(labels.remove)),
          ],
        ),
      );
      if (confirmed == true && mounted) {
        await _write(() => db.removeFolder(folder.id));
        if (mounted && _folderId == folder.id) setState(() => _folderId = null);
      }
    }
  }

  Future<void> _sourceAction(Subscription source, String action) async {
    final db = ref.read(databaseProvider);
    final labels = AppLocalizations.of(context)!;
    switch (action) {
      case 'sync':
        await _authorizeSource(source);
      case 'shorts':
        final updated = {..._hiddenShorts};
        if(!updated.remove(source.id)) updated.add(source.id);
        await _write(() async {
          await db.setSetting('hide_shorts',jsonEncode(updated.toList()..sort()));
          if(mounted) setState((){_hiddenShorts=updated;_acceptNew=true;});
        });
      case 'openProfile':
        await _openExternal(source.url);
      case 'refresh':
        await _refresh([Uri.parse(source.url)]);
      case 'pause':
        await _write(() => db.setSubscriptionEnabled(source.id, !source.enabled));
      case 'read':
        await _write(() => db.markSubscriptionRead(source.id));
      case 'rename':
        final name = await _askText(labels.rename, source.name);
        if (name != null && mounted) await _write(() => db.renameSubscription(source.id, name));
      case 'retention':
        final value = await _askText(labels.sourceRetention, source.retentionDays?.toString() ?? '');
        if (value != null && mounted) {
          if (value.trim().isEmpty) {
            await _write(() => db.setRetentionOverride(source.id, null));
          } else {
            final days = int.tryParse(value);
            if (days == null || days < 0 || days > 36500) {
              _message(labels.settingsInvalid);
            } else {
              await _write(() => db.setRetentionOverride(source.id, days));
            }
          }
        }
      case 'folders':
        final folders = ref.read(foldersProvider).valueOrNull ?? <Folder>[];
        final memberships = ref.read(folderMembershipsProvider).valueOrNull ?? <FolderSubscription>[];
        final selected = memberships.where((m) => m.subscriptionId == source.id)
            .map((m) => m.folderId).toSet();
        final accepted = await showDialog<bool>(
          context: context,
          builder: (context) => StatefulBuilder(
            builder: (context, update) => AlertDialog(
              title: Text(labels.assignFolders),
              content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min,
                children: [
                  for (final folder in folders)
                    CheckboxListTile(
                      value: selected.contains(folder.id), title: Text(folder.name),
                      onChanged: (checked) => update(() {
                        if (checked == true) { selected.add(folder.id); }
                        else { selected.remove(folder.id); }
                      }),
                    ),
                  if (folders.isEmpty) Text(labels.noFolders),
                ],
              )),
              actions: [
                TextButton(onPressed: () => Navigator.pop(context, false), child: Text(labels.cancel)),
                FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(labels.confirm)),
              ],
            ),
          ),
        );
        if (accepted == true && mounted) await _write(() => db.setFolders(source.id, selected));
      case 'delete':
        final policy = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(labels.removeSubscription),
            content: Text(labels.protectedItems),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context), child: Text(labels.cancel)),
              TextButton(onPressed: () => Navigator.pop(context, true), child: Text(labels.keepItems)),
              FilledButton(onPressed: () => Navigator.pop(context, false), child: Text(labels.removeItems)),
            ],
          ),
        );
        if (policy != null && mounted) {
          await _write(() => db.removeSubscription(source.id, keepItems: policy));
          if (mounted) setState(() { _sourceId = null; _selectedId = null; });
        }
    }
  }

  Future<void> _templates() async {
    final labels=AppLocalizations.of(context)!;
    final db=ref.read(databaseProvider);
    final domain=_sync.domain;
    final canPublish=domain?.includesTemplates==true && domain?.suspended==false;
    final templates=<ExportSource,String>{};
    final originals=<ExportSource,String>{};
    final shared=<ExportSource,String>{};
    final publish=<ExportSource>{};
    final follow=<ExportSource>{};
    for(final source in ExportSource.values) {
      final current=await PublicSyncDomain.effectiveTemplate(db,source.name)??defaultTemplate;
      templates[source]=current;
      originals[source]=current;
      final remote=await db.getSetting('shared_template:'+source.name);
      if(isPortableTemplate(remote)) shared[source]=remote!;
    }
    if(!mounted) return;
    final accepted=await showDialog<bool>(
      context:context,
      builder:(context)=>StatefulBuilder(builder:(context,update)=>AlertDialog(
        title:Text(labels.templates),
        content:SizedBox(width:600,child:SingleChildScrollView(child:Column(
          mainAxisSize:MainAxisSize.min,children:[
            Text(labels.templateHelp),
            if(canPublish) Text(labels.portableTemplateHelp),
            for(final source in ExportSource.values) ...[
              TextFormField(key:ValueKey(source),initialValue:templates[source],
                enabled:!follow.contains(source),minLines:5,maxLines:12,
                decoration:InputDecoration(labelText:source.name),
                onChanged:(v)=>update(()=>templates[source]=v)),
              if(shared.containsKey(source)) CheckboxListTile(
                value:follow.contains(source),
                title:Text(labels.followSharedTemplate),
                subtitle:SelectableText(shared[source]!),
                onChanged:(v)=>update((){
                  if(v==true) { follow.add(source);publish.remove(source); }
                  else { follow.remove(source); }
                }),
              ),
              if(canPublish) CheckboxListTile(
                value:publish.contains(source),
                title:Text(labels.publishTemplate),
                onChanged:follow.contains(source)?null:(v)=>update((){
                  if(v==true) publish.add(source); else publish.remove(source);
                }),
              ),
            ],
          ],
        ))),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(context,false),child:Text(labels.cancel)),
          FilledButton(onPressed:()=>Navigator.pop(context,true),child:Text(labels.confirm)),
        ],
      )),
    );
    if(accepted!=true || !mounted) return;
    try {
      for(final entry in templates.entries) {
        if(follow.contains(entry.key)) continue;
        validateTemplate(entry.value);
        if(publish.contains(entry.key) && !isPortableTemplate(entry.value)) {
          throw const FormatException('Not a portable template');
        }
      }
      await db.transaction(() async {
        for(final entry in templates.entries) {
          final source=entry.key;
          if(follow.contains(source)) {
            await db.setSetting('template_override:'+source.name,'false',emitSync:false);
          } else if(publish.contains(source)) {
            await domain!.publishTemplate(source.name,entry.value);
          } else if(entry.value!=originals[source]) {
            await db.setSetting('template:'+source.name,entry.value);
            await db.setSetting('template_override:'+source.name,'true',emitSync:false);
          }
        }
      });
      if(publish.isNotEmpty) _sync.schedule();
    } catch (_) {
      if(mounted) _message(labels.invalidTemplate);
    }
  }

  String _syncLabel(AppLocalizations labels) => switch (_syncStatus) {
    SyncStatus.disconnected => labels.syncDisconnected,
    SyncStatus.ready => labels.syncReady,
    SyncStatus.running => labels.syncRunning,
    SyncStatus.success => labels.syncSuccess,
    SyncStatus.failed => labels.syncFailed,
    SyncStatus.suspended => labels.syncSuspended,
  };

  Future<void> _syncSettings() async {
    final labels = AppLocalizations.of(context)!;
    final db = ref.read(databaseProvider);
    final sources = (await db.getSubscriptions())
        .where((source)=>PublicSyncDomain.eligibleSource(source,video:_sync.domain?.includesVideo??true)).toList();
    if (!mounted) return;
    var root = '';
    var username = '';
    var password = '';
    var create = true;
    var consent = false;
    final selected = <String>{};
    final existing = _sync.available;
    final action = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(labels.syncSettings),
          content: SizedBox(width: 520, child: SingleChildScrollView(child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_syncLabel(labels)),
              Text(_sync.domain?.protocolMode == PublicSyncDomain.legacyMode ? labels.syncLegacyScope :
                _sync.domain?.protocolMode == PublicSyncDomain.contentMode ? labels.syncScope : labels.syncOrganizationScope),
              if(_sync.domain==null || _sync.domain?.includesTemplates==true)
                Text(labels.syncTemplateScope),
              if(_sync.domain==null || _sync.domain?.includesVideo==true)
                Text(labels.syncVideoScope),
              if(_sync.domain==null || _sync.domain?.includesAliases==true)
                Text(labels.syncAliasScope),
              Text(labels.syncPlaintextWarning),
              if (!existing) SwitchListTile(
                title: Text(create ? labels.syncCreate : labels.syncJoin),
                value: create,
                onChanged: (v) => update(() => create = v),
              ),
              TextFormField(decoration: InputDecoration(labelText: labels.syncRoot),
                onChanged: (v) => update(() => root = v)),
              TextFormField(decoration: InputDecoration(labelText: labels.syncUsername),
                onChanged: (v) => username = v),
              TextFormField(decoration: InputDecoration(labelText: labels.syncPassword),
                obscureText: true, onChanged: (v) => password = v),
              if (!existing && create)
                for (final source in sources)
                  CheckboxListTile(
                    value: selected.contains(source.id),
                    title: Text(source.name),
                    subtitle: Text(source.url),
                    onChanged: (v) => update(() {
                      if (v == true) { selected.add(source.id); }
                      else { selected.remove(source.id); }
                    }),
                  ),
              CheckboxListTile(
                title: Text(labels.syncConsent + '\n' + labels.syncOrganizationConsent + '\n' + labels.syncTemplateConsent + '\n' + labels.syncVideoConsent + '\n' + labels.syncAliasConsent),
                value: consent,
                onChanged: (v) => update(() => consent = v ?? false),
              ),
              if (existing) Wrap(children: [
                TextButton(onPressed: () => Navigator.pop(context,'run'), child: Text(labels.syncNow)),
                TextButton(onPressed: () => Navigator.pop(context,'disconnect'), child: Text(labels.syncDisconnect)),
              ]),
            ],
          ))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: Text(labels.cancel)),
            FilledButton(onPressed: consent && root.trim().isNotEmpty ?
              () => Navigator.pop(context,'configure') : null, child: Text(labels.confirm)),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    try {
      if (action == 'run') {
        await _sync.run();
      } else if (action == 'disconnect') {
        await _sync.disconnect();
      } else {
        await _sync.configure(root:Uri.parse(root.trim()),username:username,
          password:password,create:!existing && create,consent:consent,
          approvedSourceIds:selected);
      }
    } catch (_) {
      if (mounted) _message(labels.syncFailed);
    } finally {
      password = '';
    }
  }

  Future<void> _authorizeSource(Subscription source) async {
    final labels = AppLocalizations.of(context)!;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(labels.syncAuthorize),
        content: Text(source.name + '\n' + (source.sourceType=='youtube'?labels.syncVideoConsent:labels.syncConsent) + '\n' + labels.syncPlaintextWarning),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context,false), child: Text(labels.cancel)),
          FilledButton(onPressed: () => Navigator.pop(context,true), child: Text(labels.confirm)),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    try {
      await _sync.authorize(source.id);
      if (mounted) _message(labels.syncReady);
    } catch (_) {
      if (mounted) _message(labels.syncFailed);
    }
  }

  Future<void> _diagnosticSettings() async {
    final labels = AppLocalizations.of(context)!;
    final log = ref.read(diagnosticsProvider);
    if (log == null) return;
    try {
      final contents = await log.export();
      if (!mounted) return;
      final action = await showDialog<String>(
        context:context,
        builder:(context)=>AlertDialog(
          title:Text(labels.diagnostics),
          content:SizedBox(width:650,child:Column(mainAxisSize:MainAxisSize.min,children:[
            Text(labels.diagnosticsPrivacy),
            const SizedBox(height:12),
            Flexible(child:SingleChildScrollView(child:SelectableText(
              contents.isEmpty ? labels.diagnosticsEmpty : contents))),
          ])),
          actions:[
            TextButton(onPressed:()=>Navigator.pop(context,'clear'),child:Text(labels.clearDiagnostics)),
            TextButton(onPressed:()=>Navigator.pop(context,'copy'),child:Text(labels.copyDiagnostics)),
            FilledButton(onPressed:()=>Navigator.pop(context),child:Text(labels.cancel)),
          ],
        ),
      );
      if (!mounted) return;
      if (action=='copy') {
        await Clipboard.setData(ClipboardData(text:contents));
      } else if (action=='clear') {
        await log.clear();
      }
    } catch (_) {
      if (mounted) _message(labels.refreshFailed);
    }
  }

  Future<void> _recoverySettings() async {
    final service = ref.read(recoveryProvider);
    if (service == null) return;
    final labels = AppLocalizations.of(context)!;
    final pending = await service.pending.exists();
    final processing = await service.processing.exists();
    if (!mounted) return;
    final action = await showDialog<String>(
      context:context,
      builder:(context)=>AlertDialog(
        title:Text(labels.recoveryTitle),
        content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
          Text(labels.recoveryPrivacy),
          const SizedBox(height:8),
          SelectableText(service.directory.path),
          if (pending) Text(labels.recoveryPending),
          if (processing) Text(labels.recoveryFailed),
          TextButton(onPressed:()=>Navigator.pop(context,'backup'),child:Text(labels.recoveryBackup)),
          TextButton(onPressed:()=>Navigator.pop(context,'subscriptions'),child:Text(labels.recoverySubscriptions)),
          if (!pending && !processing)
            TextButton(onPressed:()=>Navigator.pop(context,'restore'),child:Text(labels.recoveryPrepare)),
          if (pending)
            TextButton(onPressed:()=>Navigator.pop(context,'cancelRestore'),child:Text(labels.recoveryCancel)),
        ])),
        actions:[TextButton(onPressed:()=>Navigator.pop(context),child:Text(labels.cancel))],
      ),
    );
    if (!mounted || action == null) return;
    try {
      if (action == 'cancelRestore') {
        await service.cancelRestore();
        if (mounted) _message(labels.recoveryCancelled);
        return;
      }
      final path = await _askText(labels.recoveryAbsolutePath,'');
      if (!mounted || path == null) return;
      if (action == 'restore') {
        final accepted = await showDialog<bool>(
          context:context,
          builder:(context)=>AlertDialog(
            title:Text(labels.recoveryPrepare),
            content:Text(labels.recoveryConfirm),
            actions:[
              TextButton(onPressed:()=>Navigator.pop(context,false),child:Text(labels.cancel)),
              FilledButton(onPressed:()=>Navigator.pop(context,true),child:Text(labels.confirm)),
            ],
          ),
        );
        if (accepted != true || !mounted) return;
        await service.prepareRestore(path.trim());
        if (mounted) _message(labels.recoveryPending);
      } else {
        if (action == 'backup') {
          await service.backup(path.trim());
        } else {
          await service.subscriptions(path.trim());
        }
        if (mounted) _message(labels.recoverySaved);
      }
    } catch (_) {
      if (mounted) _message(labels.recoveryFailed);
    }
  }

  Future<void> _storageSettings() async {
    final db = ref.read(databaseProvider);
    final labels = AppLocalizations.of(context)!;
    final cache = await articleMediaCache();
    final bytes = await cache.usage();
    var mb = (cache.limitBytes ~/ 1000000).toString();
    if (!mounted) return;
    final action = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(labels.storageSettings),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min,
          children: [
            Text(labels.cacheUsage + ': ' + (bytes / 1000000).toStringAsFixed(1) + ' MB'),
            TextFormField(initialValue: mb, keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: labels.cacheLimit),
              onChanged: (v) => mb = v),
            TextButton(onPressed: () => Navigator.pop(context, 'clear'), child: Text(labels.clearCache)),
            TextButton(onPressed: () => Navigator.pop(context, 'retention'), child: Text(labels.runRetention)),
            TextButton(onPressed: () => Navigator.pop(context, 'optimize'), child: Text(labels.optimizeDatabase)),
            TextButton(onPressed:()=>Navigator.pop(context,'recovery'),child:Text(labels.recoveryTitle)),
          ],
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(labels.cancel)),
          FilledButton(onPressed: () => Navigator.pop(context, 'save'), child: Text(labels.confirm)),
        ],
      ),
    );
    if (action == null || !mounted) return;
    if (action=='recovery') { await _recoverySettings(); return; }
    await _write(() async {
      if (action == 'clear') {
        await cache.clear();
      } else if (action == 'retention') {
        final days = int.tryParse(await db.getSetting('retention_days') ?? '') ?? 90;
        await db.applyConfiguredRetention(DateTime.now().toUtc(), days);
      } else if (action == 'optimize') {
        await db.customStatement('PRAGMA optimize');
      } else {
        final size = int.tryParse(mb);
        if (size == null || size < 0 || size > 10000) {
          if (mounted) _message(labels.settingsInvalid);
          return;
        }
        await cache.setLimit(size * 1000000);
        await db.setSetting('cache_limit_mb', size.toString());
      }
    });
  }

  Future<void> _advancedSettings() async {
    final db = ref.read(databaseProvider);
    final labels = AppLocalizations.of(context)!;
    final options = <String, (String, int, int)>{
      'rss_minutes': (labels.rssMinutes, 5, 1440),
      'youtube_minutes': (labels.youtubeMinutes, 10, 1440),
      'instagram_minutes': (labels.instagramMinutes, 15, 1440),
      'rss_concurrency': (labels.rssConcurrency, 8, 8),
      'youtube_concurrency': (labels.youtubeConcurrency, 4, 4),
      'rss_per_host': (labels.perHost, 2, 2),
    };
    final values = <String, String>{};
    for (final option in options.entries) {
      values[option.key] = await db.getSetting(option.key) ?? option.value.$2.toString();
    }
    if (!mounted) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(labels.advancedRefresh),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min,
          children: [
            for (final option in options.entries)
              TextFormField(initialValue: values[option.key],
                decoration: InputDecoration(labelText: option.value.$1),
                keyboardType: TextInputType.number,
                onChanged: (v) => values[option.key] = v),
          ],
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(labels.cancel)),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(labels.confirm)),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    for (final entry in options.entries) {
      final n = int.tryParse(values[entry.key] ?? '');
      if (n == null || n < 1 || n > entry.value.$3) {
        _message(labels.settingsInvalid);
        return;
      }
    }
    await _write(() async {
      for (final entry in values.entries) {
        await db.setSetting(entry.key, entry.value);
      }
    });
  }

  Future<void> _viewSettings() async {
    final labels = AppLocalizations.of(context)!;
    final db = ref.read(databaseProvider);
    var home = _home;
    var mode = _listMode;
    var theme = ref.read(themeModeProvider);
    var scale=_readerScale;
    var width=_readerWidth;
    final accepted = await showDialog<bool>(
      context:context,
      builder:(context)=>StatefulBuilder(builder:(context,update)=>AlertDialog(
        title:Text(labels.viewSettings),
        content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
          DropdownButtonFormField<HomeView>(
            initialValue:home,decoration:InputDecoration(labelText:labels.homeView),
            items:[for(final value in HomeView.values) DropdownMenuItem(value:value,
              child:Text(switch(value){
                HomeView.all=>labels.all,
                HomeView.rss=>'RSS / Atom',
                HomeView.youtube=>'YouTube',
                HomeView.instagram=>'Instagram',
                HomeView.unread=>labels.unread,
                HomeView.saved=>labels.saved,
              }))],
            onChanged:(v)=>update(()=>home=v??HomeView.all),
          ),
          DropdownButtonFormField<ListMode>(
            initialValue:mode,decoration:InputDecoration(labelText:labels.listMode),
            items:[for(final value in ListMode.values) DropdownMenuItem(value:value,
              child:Text(switch(value){
                ListMode.automatic=>labels.automatic,
                ListMode.compact=>labels.compact,
                ListMode.cards=>labels.cards,
              }))],
            onChanged:(v)=>update(()=>mode=v??ListMode.automatic),
          ),
          DropdownButtonFormField<ThemeMode>(
            initialValue:theme,decoration:InputDecoration(labelText:labels.themeMode),
            items:[for(final value in ThemeMode.values) DropdownMenuItem(value:value,
              child:Text(switch(value){
                ThemeMode.system=>labels.automatic,
                ThemeMode.light=>labels.light,
                ThemeMode.dark=>labels.dark,
              }))],
            onChanged:(v)=>update(()=>theme=v??ThemeMode.system),
          ),
          Text(labels.readerTextSize+' '+(scale*100).round().toString()+'%'),
          Slider(value:scale,min:0.8,max:1.8,divisions:10,onChanged:(v)=>update(()=>scale=v)),
          Text(labels.readerTextWidth+' '+width.round().toString()+' px'),
          Slider(value:width,min:420,max:1200,divisions:13,onChanged:(v)=>update(()=>width=v)),
        ])),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(context,false),child:Text(labels.cancel)),
          FilledButton(onPressed:()=>Navigator.pop(context,true),child:Text(labels.confirm)),
        ],
      )),
    );
    if (accepted!=true || !mounted) return;
    await _write(() async {
      await db.setSetting('home_view',home.name);
      await db.setSetting('list_mode',mode.name);
      await db.setSetting('theme_mode',theme.name);
      await db.setSetting('reader_scale',scale.toString());
      await db.setSetting('reader_width',width.toString());
      if (!mounted) return;
      ref.read(themeModeProvider.notifier).state=theme;
      setState(() {
        _home=home;
        _listMode=mode;
        _readerScale=scale;
        _readerWidth=width;
        _acceptNew=true;
      });
    });
  }

  Future<void> _settings() async {
    final labels = AppLocalizations.of(context)!;
    final db = ref.read(databaseProvider);
    var path = await db.getSetting('vault_path') ?? '';
    var retention = await db.getSetting('retention_days') ?? '90';
    var attachmentFolder = await db.getSetting('attachment_folder') ?? 'Attachments';
    if (!mounted) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(labels.settings),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton(
                onPressed: _viewSettings,
                child: Text(labels.viewSettings),
              ),
              TextButton(
                onPressed: () async {
                  await _templates();
                },
                child: Text(labels.templates),
              ),
              TextButton(
                onPressed: _advancedSettings,
                child: Text(labels.advancedRefresh),
              ),
              TextButton(
                onPressed: _storageSettings,
                child: Text(labels.storageSettings),
              ),
              TextButton(
                onPressed: _instagramSettings,
                child: Text(labels.instagramSettings),
              ),
              TextButton(
                onPressed: _syncSettings,
                child: Text(labels.syncSettings),
              ),
              TextButton(
                onPressed: _diagnosticSettings,
                child: Text(labels.diagnostics),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const SocialPreview(),
                  ),
                ),
                child: Text(labels.mockSocial),
              ),
              TextFormField(
                initialValue: path,
                decoration: InputDecoration(labelText: labels.vaultPath),
                onChanged: (v) => path = v,
              ),
              TextFormField(
                initialValue: attachmentFolder,
                decoration: InputDecoration(labelText: labels.attachmentFolder),
                onChanged: (v) => attachmentFolder = v,
              ),
              TextFormField(
                initialValue: retention,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: labels.retention),
                onChanged: (v) => retention = v,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(labels.cancel)),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(labels.confirm)),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    final days = int.tryParse(retention);
    if (days == null || days < 0 || days > 36500 ||
        (path.trim().isNotEmpty && !await Directory(path.trim()).exists())) {
      _message(labels.settingsInvalid);
      return;
    }
    await _write(() async {
      await db.setSetting('vault_path', path.trim());
      await db.setSetting('retention_days', days.toString());
      await db.setSetting('attachment_folder', attachmentFolder.trim());
    });
  }

  Future<void> _export(FeedEntry entry, String sourceName, {bool quick = false}) async {
    if (_exporting) return;
    final labels = AppLocalizations.of(context)!;
    final db = ref.read(databaseProvider);
    setState(() => _exporting = true);
    try {
      final vault = await db.getSetting('vault_path');
      if (!mounted) return;
      if (vault == null || vault.isEmpty) {
        _message(labels.chooseVault);
        return;
      }
      // Pin the configured destination before any export/history dialog.
      // A retargeted vault alias must not redirect a later confirmation.
      final directory = Directory(vault);
      final vaultRoot = await directory.resolveSymbolicLinks();
      final exporter = VaultExporter(directory, expectedRoot: vaultRoot);
      final article = await db.getArticle(entry.id);
      if (!mounted) return;
      final url = webUri(entry.url);
      final source = {'video', 'shortVideo'}.contains(entry.kind)
          ? ExportSource.youtube
          : _instagramKinds.contains(entry.kind)
          ? ExportSource.instagram
          : ExportSource.rss;
      final fallback = formatFeedContent(
        entry.feedContent,
        url ?? Uri.parse('https://invalid.invalid/'),
      ).markdown;
      final memberships = await db.watchItemMemberships(entry.id).first;
      final folderMemberships = await db.watchFolderMemberships().first;
      final folders = await db.watchFolders().first;
      final sources = memberships.where((m) => m.itemId == entry.id)
          .map((m) => m.subscriptionId).toSet();
      final folderIds = folderMemberships.where((m) => sources.contains(m.subscriptionId))
          .map((m) => m.folderId).toSet();
      var tags = folders.where((f) => folderIds.contains(f.id)).map((f) => f.name).join(', ');
      final template = await PublicSyncDomain.effectiveTemplate(db,source.name) ?? defaultTemplate;
      var includeNotes = (await db.getSetting('notes:' + source.name)) == 'true';
      var includeImages = false;
      final attachmentFolder = await db.getSetting('attachment_folder') ?? 'Attachments';
      if (!mounted) return;
      var openAfter = (await db.getSetting('export_open_after')) == 'true';
      if (!mounted) return;
      var title = entry.title;
      final accepted = quick ? true : await showDialog<bool>(
        context: context,
        builder: (context) => StatefulBuilder(
          builder: (context, update) => AlertDialog(
            title: Text(labels.export),
            content: SingleChildScrollView(child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (article == null) Text(labels.partialExport),
                TextFormField(initialValue: title,
                  decoration: InputDecoration(labelText: labels.noteTitle),
                  onChanged: (v) => title = v),
                TextFormField(initialValue: tags, decoration: InputDecoration(labelText: labels.tags),
                  onChanged: (v) => tags = v),
                CheckboxListTile(
                  title: Text(labels.copyAuthorizedImages),
                  value: includeImages,
                  onChanged: (v) => update(() => includeImages = v ?? false),
                ),
                CheckboxListTile(
                  title: Text(labels.personalNotes),
                  value: includeNotes,
                  onChanged: (v) => update(() => includeNotes = v ?? false),
                ),
                CheckboxListTile(
                  title: Text(labels.openAfter),
                  value: openAfter,
                  onChanged: (v) => update(() => openAfter = v ?? false),
                ),
              ],
            )),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: Text(labels.cancel)),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(labels.export)),
            ],
          ),
        ),
      );
      if (accepted != true || !mounted || title.trim().isEmpty) return;
      final document = ExportDocument(
        id: entry.id,
        title: title.trim(),
        sourceName: sourceName,
        source: source,
        markdown: (article?.markdown ?? fallback) +
            (url == null ? '' : '\n\n' + url.toString()),
        status: article == null ? 'partial' : 'extracted',
        url: url,
        publishedAt: entry.publishedAt,
        author: entry.author,
        tags: tags.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList(),
      );
      final authorizedImages = <Uri, CachedImage>{};
      if (includeImages) {
        final cache = await articleMediaCache();
        for (final uri in exportImageUris(document.markdown)) {
          final image = await cache.read(uri);
          if (image != null) authorizedImages[uri] = image;
        }
      }
      if (!mounted) return;
      if (includeImages &&
          missingExportImageUris(document.markdown, authorizedImages.keys)
              .isNotEmpty) {
        final keepAvailable = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(labels.missingExportImages),
            content: Text(labels.missingExportImagesExplanation),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(labels.cancel),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(labels.exportTextOnly),
              ),
              if (authorizedImages.isNotEmpty)
                FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: Text(labels.exportAvailableImages),
                ),
            ],
          ),
        );
        if (!mounted || keepAvailable == null) return;
        if (!keepAvailable) authorizedImages.clear();
      }
      var initialPolicy = ExistingNotePolicy.refuse;
      var scopedHistory = await db.currentDestinationExports(entry.id, vaultRoot);
      if (!mounted) return;
      var history = await db.recentLocalExports(entry.id);
      if (!mounted) return;
      var useScopedHistory = scopedHistory.records.isNotEmpty;
      if (useScopedHistory && history.records.isNotEmpty) {
        final scope = await selectExportHistoryScope(context, vaultRoot);
        if (!mounted || scope == null) return;
        useScopedHistory = scope;
      }
      ({String relativePath, String contentHash})? selectedRecord;
      if (useScopedHistory) {
        DestinationExportRecord? record;
        if (scopedHistory.records.length == 1 && !scopedHistory.hasOlder) {
          record = scopedHistory.records.single;
        }
        while (record == null) {
          final selection = await selectExportHistoryRecord(
            context,
            scopedHistory.records.map((record) => record.relativePath).toList(),
            hasOlder: scopedHistory.hasOlder,
          );
          if (!mounted || selection == null) return;
          if (selection.older) {
            scopedHistory = await db.currentDestinationExports(
              entry.id, vaultRoot, after: scopedHistory.records.last,
            );
            if (!mounted) return;
            if (scopedHistory.records.isEmpty) {
              _message(labels.exportHistoryUnavailable);
              return;
            }
            continue;
          }
          final index = selection.index;
          if (index == null) return;
          record = scopedHistory.records[index];
        }
        selectedRecord = (
          relativePath: record.relativePath,
          contentHash: record.contentHash,
        );
      } else if (history.records.isNotEmpty) {
        ExportRecord? record;
        if (history.records.length == 1 && !history.hasOlder) {
          record = history.records.single;
        }
        // Each explicit older action reads only the next page. Keep the
        // selected record/hash together and never open or write while paging.
        while (record == null) {
          final selection = await selectExportHistoryRecord(
            context,
            history.records.map((record) => record.relativePath).toList(),
            hasOlder: history.hasOlder,
          );
          if (!mounted || selection == null) return;
          if (selection.older) {
            history = await db.recentLocalExports(
              entry.id, after: history.records.last,
            );
            if (!mounted) return;
            if (history.records.isEmpty) {
              _message(labels.exportHistoryUnavailable);
              return;
            }
            continue;
          }
          final index = selection.index;
          if (index == null) return;
          record = history.records[index];
        }
        selectedRecord = (
          relativePath: record.relativePath,
          contentHash: record.contentHash,
        );
      }
      if (selectedRecord != null) {
        final decision = await showExportHistoryDialog(
          context, exporter, selectedRecord.relativePath, selectedRecord.contentHash,
          vaultRoot: vaultRoot,
          destinationScoped: useScopedHistory,
        );
        if (!mounted || decision.action == ExportHistoryAction.cancel) return;
        if (decision.action == ExportHistoryAction.unavailable) {
          _message(labels.exportHistoryUnavailable);
          return;
        }
        if (decision.action == ExportHistoryAction.open) {
          await _openNote(decision.path!);
          return;
        }
        if (decision.action == ExportHistoryAction.copy) {
          initialPolicy = ExistingNotePolicy.copy;
        }
      }
      ExportResult result;
      try {
        result = await exporter.write(document, personalNotes: includeNotes, template: template,
          attachmentFolder: attachmentFolder, authorizedImages: authorizedImages,
          policy: initialPolicy);
      } on ExistingNote catch (existing) {
        if (!mounted) return;
        final policy = await showDialog<String>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(labels.noteExists),
            content: Text(existing.path),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, 'open'), child: Text(labels.openExisting)),
              TextButton(onPressed: () => Navigator.pop(context, 'copy'), child: Text(labels.createCopy)),
              TextButton(onPressed: () => Navigator.pop(context, 'overwrite'), child: Text(labels.overwrite)),
              TextButton(onPressed: () => Navigator.pop(context), child: Text(labels.cancel)),
            ],
          ),
        );
        if (policy == null || !mounted) return;
        if (policy == 'open') {
          await exporter.resolveRoot();
          await _openNote(existing.path);
          return;
        }
        result = await exporter.write(document,
          personalNotes: includeNotes, template: template,
          attachmentFolder: attachmentFolder, authorizedImages: authorizedImages,
          policy: policy == 'copy' ? ExistingNotePolicy.copy : ExistingNotePolicy.overwrite);
      }
      await db.recordExport(entry.id, result.relativePath, result.sha256,
        canonicalVaultRoot: vaultRoot);
      await db.setSetting('notes:' + source.name, includeNotes.toString());
      await db.setSetting('export_open_after', openAfter.toString());
      if (mounted) _message(labels.exportSuccess);
      if (openAfter) {
        final inspection = await exporter.inspectRecordedNote(
          result.relativePath, result.sha256,
        );
        final path = inspection.verifiedPath;
        if (path != null) {
          await _openNote(path);
        } else if (mounted) {
          _message(labels.exportHistoryUnavailable);
        }
      }
    } catch (_) {
      if (mounted) _message(labels.exportFailed);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _openNote(String path) async {
    final uri = Uri(scheme: 'obsidian', host: 'open', queryParameters: {'path': path});
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      if (mounted) _message(AppLocalizations.of(context)!.unavailable);
    }
  }

  Future<void> _write(Future<void> Function() action) async {
    final labels = AppLocalizations.of(context)!;
    try {
      await action();
    } catch (_) {
      if (mounted) _log(DiagnosticEvent.localWriteFailure);
      _message(labels.refreshFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context)!;
    final instagram = ref.watch(instagramProvider);
    final subscriptions =
        ref.watch(subscriptionsProvider).valueOrNull ?? <Subscription>[];
    final folders = ref.watch(foldersProvider).valueOrNull ?? <Folder>[];
    final cards =
        _listMode == ListMode.cards ||
        (_listMode == ListMode.automatic &&
            {'youtube', 'instagram'}.contains(
              _sourceType ??
                  subscriptions
                      .where((s) => s.id == _sourceId)
                      .firstOrNull
                      ?.sourceType,
            ));
    final extent = cards ? 146.0 : 80.0;
    final view = [
      _filter.name,
      _sourceType,
      _sourceId,
      _folderId,
      _query,
      cards,
    ].join('|');
    final changedView = _lastView != view;
    _lastView = view;
    if (changedView) {
      _windowLimit = 100;
      _loadedWindowLimit = 0;
      _previousWindow = null;
    }
    final entries=ref.watch(feedWindowProvider((
      sourceId:_sourceId,folderId:_folderId,sourceType:_sourceType,
      filter:_filter.name,search:_query,
      hiddenShorts:jsonEncode(_hiddenShorts.toList()..sort()),limit:_windowLimit,after:null,
    )));
    final freshWindow=entries.valueOrNull;
    final expanded=freshWindow!=null && _loadedWindowLimit!=_windowLimit;
    if(freshWindow!=null) {
      _previousWindow=freshWindow;
      _loadedWindowLimit=_windowLimit;
    }
    final window=freshWindow??_previousWindow;
    final rows=window?.rows??<FeedRow>[];
    final filtered=rows.map((r)=>r.entry).toList();
    final selectedRow=_selectedId==null?null:ref.watch(selectedEntryProvider(_selectedId!)).valueOrNull;
    final selectedEntry=selectedRow?.entry;
    final memberships=_selectedId==null?<FeedEntrySource>[]:
      ref.watch(itemMembershipsProvider(_selectedId!)).valueOrNull??<FeedEntrySource>[];
    final byId={for(final row in rows) row.entry.id:row.state,
      if(selectedRow!=null) selectedRow.entry.id:selectedRow.state};
    final db=ref.read(databaseProvider);

    Widget navigation() => ListView(
      children: [
        for (final filter in FeedFilter.values)
          ListTile(
            title: Text(switch (filter) {
              FeedFilter.all => labels.all,
              FeedFilter.unread => labels.unread,
              FeedFilter.saved => labels.saved,
            }),
            selected: _filter == filter && _sourceId == null && _folderId == null && _sourceType == null,
            onTap: () => setState(() {
              _filter = filter;
              _sourceId = null;
              _folderId = null;
              _sourceType = null;
              _selectedId = null;
            }),
          ),
        const Divider(),
        for (final type in ['rss','youtube','instagram'])
          ListTile(
            title: Text(type == 'rss' ? 'RSS / Atom' : type == 'youtube' ? 'YouTube' : 'Instagram'),
            selected: _sourceType == type,
            onTap: () => setState(() {
              _sourceType = type; _folderId = null; _sourceId = null;
              _filter = FeedFilter.all; _selectedId = null;
            }),
          ),
        ListTile(title:Text(labels.stories),selected:_sourceType=='stories',onTap:()=>setState((){
          _sourceType='stories';_sourceId=null;_folderId=null;_filter=FeedFilter.all;_selectedId=null;
        })),
        const Divider(),
        ListTile(title: Text(labels.folders), trailing: IconButton(
          tooltip: labels.newFolder, onPressed: _addFolder, icon: const Icon(Icons.create_new_folder_outlined),
        )),
        for (final folder in folders)
          ListTile(
            title: Text(folder.name), selected: _folderId == folder.id,
            trailing: PopupMenuButton<String>(
              onSelected: (action) => unawaited(_folderAction(folder, action)),
              itemBuilder: (_) => [
                if (_sync.domain?.includesOrganization == true)
                  PopupMenuItem(value:'share',child:Text(labels.syncFolder)),
                PopupMenuItem(value:'rename',child:Text(labels.rename)),
                PopupMenuItem(value:'delete',child:Text(labels.remove)),
              ],
            ),
            onTap: () => setState(() {
              _folderId = folder.id; _sourceId = null; _sourceType = null;
              _filter = FeedFilter.all; _selectedId = null;
            }),
          ),
        const Divider(),
        for (final source in subscriptions)
          ListTile(
            selected: _sourceId == source.id,
            title: Text(source.name),
            subtitle: Text(_sourceSubtitle(source,labels)),
            isThreeLine: source.lastRefresh != null && _sourceStatus.containsKey(source.url),
            trailing: PopupMenuButton<String>(
              onSelected: (action) => unawaited(_sourceAction(source, action)),
              itemBuilder: (_) => [
                if (_sync.available && PublicSyncDomain.eligibleSource(source,video:_sync.domain?.includesVideo??false))
                  PopupMenuItem(value:'sync',child:Text(labels.syncAuthorize)),
                if (source.sourceType == 'youtube')
                  PopupMenuItem(
                    value: 'shorts',
                    child: Text(
                      _hiddenShorts.contains(source.id)
                          ? labels.showShorts
                          : labels.hideShorts,
                    ),
                  ),
                if (source.sourceType == 'instagram') ...[
                  PopupMenuItem(
                    value: 'openProfile',
                    child: Text(labels.instagramOpen),
                  ),
                  PopupMenuItem(
                    value: 'shorts',
                    child: Text(
                      _hiddenShorts.contains(source.id)
                          ? labels.showReels
                          : labels.hideReels,
                    ),
                  ),
                ],
                if (source.sourceType != 'instagram' ||
                    instagram.canFetch(Uri.parse(source.url)))
                  PopupMenuItem(value: 'refresh', child: Text(labels.refresh)),
                PopupMenuItem(
                  value: 'pause',
                  child: Text(source.enabled ? labels.pause : labels.resume),
                ),
                PopupMenuItem(value: 'rename', child: Text(labels.rename)),
                PopupMenuItem(value: 'read', child: Text(labels.markAllRead)),
                PopupMenuItem(
                  value: 'folders',
                  child: Text(labels.assignFolders),
                ),
                PopupMenuItem(
                  value: 'retention',
                  child: Text(labels.sourceRetention),
                ),
                PopupMenuItem(value: 'delete', child: Text(labels.remove)),
              ],
            ),
            onTap: () => setState(() {
              _sourceId = source.id;
              _folderId = null;
              _sourceType = null;
              _filter = FeedFilter.all;
              _selectedId = null;
            }),
          ),
      ],
    );

    final acceptNew = _acceptNew || changedView || expanded || !_listScroll.hasClients || _listScroll.offset < extent;
    _acceptNew = false;
    final itemsById = {for(final entry in filtered) entry.id:entry};
    final displayed = _feedOrder.update(view,filtered.map((e)=>e.id).toList(),acceptNew:acceptNew)
        .map((id)=>itemsById[id]!).toList();
    if (changedView) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _listScroll.hasClients) _listScroll.jumpTo(0);
      });
    }

    void navigate(int direction) {
      if (displayed.isEmpty) return;
      final index = displayed.indexWhere((e)=>e.id==selectedEntry?.id);
      final next = (index < 0 ? 0 : index+direction).clamp(0,displayed.length-1);
      final entry = displayed[next];
      unawaited(_open(entry));
      if (_listScroll.hasClients) {
        final start = next*extent;
        final end = start+extent;
        final position = _listScroll.position;
        if (start < position.pixels || end > position.pixels+position.viewportDimension) {
          _listScroll.jumpTo(start.clamp(0.0,position.maxScrollExtent));
        }
      }
    }

    Widget stories() => instagram.status != InstagramStatus.connected
        ? Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  instagram.status == InstagramStatus.expired
                      ? labels.refreshSessionExpired
                      : labels.storiesUnavailable,
                  textAlign: TextAlign.center,
                ),
                TextButton(
                  onPressed: _instagramSettings,
                  child: Text(labels.instagramSettings),
                ),
                TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const SocialPreview(),
                    ),
                  ),
                  child: Text(labels.mockSocial),
                ),
              ],
            ),
          )
        : SocialStoriesView(
            stories: instagram.stories,
            onPlay: (story) =>
                unawaited(_playSocial(story.media, story.permalink)),
          );

    Widget listing() {
      if (entries.isLoading && window==null) {
        return const Center(child: CircularProgressIndicator());
      }
      if (entries.hasError) {
        return Center(child: Text(labels.refreshFailed));
      }
      if (filtered.isEmpty) {
        final social =
            _sourceType == 'instagram' ||
            subscriptions.any(
              (s) => s.id == _sourceId && s.sourceType == 'instagram',
            );
        return Center(
          child: Text(
            social && instagram.status != InstagramStatus.connected
                ? _bookmarkReason(labels)
                : labels.empty,
          ),
        );
      }
      return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyJ): () => navigate(1),
          const SingleActivator(LogicalKeyboardKey.keyK): () => navigate(-1),
          const SingleActivator(LogicalKeyboardKey.enter): () => navigate(0),
          const SingleActivator(LogicalKeyboardKey.keyM): () {
            if (selectedEntry != null)
              unawaited(
                _write(
                  () => db.setRead(
                    selectedEntry.id,
                    byId[selectedEntry.id]?.isRead != true,
                  ),
                ),
              );
          },
          const SingleActivator(LogicalKeyboardKey.keyS): () {
            if (selectedEntry != null)
              unawaited(
                _write(
                  () => db.setSaved(
                    selectedEntry.id,
                    byId[selectedEntry.id]?.saved != true,
                  ),
                ),
              );
          },
        },
        child: Focus(
          focusNode: _listFocus,
          child: Column(
            children: [
              if (_feedOrder.pending > 0)
                TextButton.icon(
                  onPressed: () => setState(() => _acceptNew = true),
                  icon: const Icon(Icons.arrow_upward),
                  label: Text(labels.newItems + ' (${_feedOrder.pending})'),
                ),
              Expanded(
                child: ListView.builder(
                  controller: _listScroll,
                  itemExtent: extent,
                  itemCount:
                      displayed.length +
                      (window?.hasMore == true && _windowLimit < 100000
                          ? 1
                          : 0),
                  itemBuilder: (context, index) {
                    if (index == displayed.length) {
                      return Center(
                        child: TextButton(
                          onPressed: entries.isLoading
                              ? null
                              : () => setState(() {
                                  _windowLimit = (_windowLimit + 100).clamp(
                                    100,
                                    100000,
                                  );
                                }),
                          child: Text(labels.loadMore),
                        ),
                      );
                    }
                    final entry = displayed[index];
                    final state = byId[entry.id];
                    final date = entry.publishedAt ?? entry.fetchedAt;
                    final dateLabel = MaterialLocalizations.of(
                      context,
                    ).formatShortDate(date.toLocal());
                    final tile = ListTile(
                      key: ValueKey(entry.id),
                      selected: entry.id == selectedEntry?.id,
                      leading: Icon(switch (entry.kind) {
                        'video' ||
                        'shortVideo' ||
                        'reel' => Icons.play_circle_outline,
                        'image' => Icons.image_outlined,
                        'carousel' => Icons.collections_outlined,
                        _ => Icons.article_outlined,
                      }),
                      title: Text(
                        entry.title,
                        maxLines: cards ? 3 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: byId[entry.id]?.isRead == true
                              ? FontWeight.normal
                              : FontWeight.bold,
                        ),
                      ),
                      subtitle: Text(dateLabel, maxLines: 1),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (state?.saved == true)
                            const Icon(Icons.bookmark, size: 18),
                          if (state?.exported == true)
                            const Icon(Icons.file_present, size: 18),
                        ],
                      ),
                      onTap: () {
                        _listFocus.requestFocus();
                        unawaited(_open(entry));
                      },
                    );
                    if (!cards) return tile;
                    return Card(
                      key: ValueKey('card:' + entry.id),
                      margin: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 5,
                      ),
                      child: Center(child: tile),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      );
    }

    Widget detail() {
      if (selectedEntry == null) {
        return Center(child: Text(labels.selectItem));
      }
      final state = byId[selectedEntry.id];
      final article = ref.watch(articleProvider(selectedEntry.id)).valueOrNull;
      final itemSources = memberships.where((m) => m.itemId == selectedEntry.id).map((m) => m.subscriptionId).toSet();
      final sourceNames = subscriptions.where((s) => itemSources.contains(s.id)).map((s) => s.name).toList()..sort();
      final sourceName = sourceNames.isEmpty ? 'Shard' : sourceNames.first;
      final url = webUri(selectedEntry.url);
      final formatted = formatFeedContent(
        selectedEntry.feedContent,
        url ?? Uri.parse('https://invalid.invalid/'),
      );
      final social = _instagramKinds.contains(selectedEntry.kind)
          ? decodeSocialContent(selectedEntry.feedContent)
          : null;
      final plain = _showFeed
          ? formatted.plainText
          : article?.plainText ?? formatted.plainText;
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
          Wrap(
            children: [
              if (selectedEntry.kind == 'article') ...[
                TextButton(
                  onPressed: () => setState(() => _showFeed = false),
                  child: Text(labels.reader),
                ),
                TextButton(
                  onPressed: () => setState(() => _showFeed = true),
                  child: Text(labels.feedContent),
                ),
              ],
              if (url != null)
                TextButton(
                  onPressed: () => _embedded(selectedEntry),
                  child: Text(
                    {'video', 'shortVideo'}.contains(selectedEntry.kind)
                        ? labels.playVideo
                        : labels.original,
                  ),
                ),
              if (url != null)
                TextButton(
                  onPressed: () => _openExternal(url.toString()),
                  child: Text(labels.externalBrowser),
                ),
              TextButton(
                onPressed: _exporting
                    ? null
                    : () => _export(selectedEntry, sourceName),
                child: Text(labels.export),
              ),
              TextButton(
                onPressed: _exporting
                    ? null
                    : () => _export(selectedEntry, sourceName, quick: true),
                child: Text(labels.quickExport),
              ),
              if (state?.exported == true) const Icon(Icons.file_present),
            ],
          ),
          if (_articleLoading) const LinearProgressIndicator(),
          if (plain.isNotEmpty && selectedEntry.kind == 'article')
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  labels.readingTime +
                      ' ~ ' +
                      readingMinutes(plain).toString() +
                      ' min',
                ),
                TextButton.icon(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => ArticleSearchDialog(plain),
                  ),
                  icon: const Icon(Icons.search),
                  label: Text(labels.articleSearch),
                ),
              ],
            ),
          if (selectedEntry.kind == 'article')
            Text(
              article == null || _showFeed ? labels.partial : labels.extracted,
              style: Theme.of(context).textTheme.labelMedium,
            ),
          const SizedBox(height: 12),
          Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: _readerWidth),
              child: Theme(
                data: Theme.of(context).copyWith(
                  textTheme: Theme.of(
                    context,
                  ).textTheme.apply(fontSizeFactor: _readerScale),
                ),
                child: social != null
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Center(
                            child: SocialMediaView(
                              key: ValueKey('media:' + selectedEntry.id),
                              media: social.media,
                              onPlay: (video) =>
                                  unawaited(_playSocial(video, url)),
                            ),
                          ),
                          const SizedBox(height: 12),
                          SelectableText(
                            social.caption,
                            textScaler: TextScaler.linear(_readerScale),
                          ),
                        ],
                      )
                    : MarkdownBody(
                        softLineBreak: true,
                        data: _showFeed
                            ? formatted.markdown
                            : article?.markdown ?? formatted.markdown,
                        selectable: true,
                        onTapLink: (_, href, _) =>
                            unawaited(_openExternal(href)),
                        sizedImageBuilder: (image) => CachedArticleImage(
                          key: ValueKey(image.uri),
                          uri: image.uri,
                          alt: image.alt ?? '',
                        ),
                      ),
              ),
            ),
          ),
          if ({'video','shortVideo'}.contains(selectedEntry.kind))
            Text(selectedEntry.kind=='shortVideo'?labels.confirmedShort:labels.unknownVideoKind),
          if ({'video','shortVideo'}.contains(selectedEntry.kind))
            TextButton(onPressed: () => _message(labels.transcriptUnavailable), child: Text(labels.transcript)),
          if (selectedEntry.url != null) SelectableText(selectedEntry.url!),
        ],
      );
    }

    Widget handle(void Function(double) resize)=>MouseRegion(cursor:SystemMouseCursors.resizeColumn,child:GestureDetector(
      behavior:HitTestBehavior.opaque,onHorizontalDragUpdate:(event)=>resize(event.delta.dx),
      child:const SizedBox(width:8,child:VerticalDivider(width:8)),
    ));

    return CallbackShortcuts(bindings: {
      const SingleActivator(LogicalKeyboardKey.keyB,control:true):_toggleNavigation,
      const SingleActivator(LogicalKeyboardKey.f11):(){if(selectedEntry!=null) setState(()=>_fullDetail=!_fullDetail);},
      const SingleActivator(LogicalKeyboardKey.escape):(){if(_fullDetail || _selectedId!=null) setState((){_fullDetail=false;_selectedId=null;});},
      const SingleActivator(LogicalKeyboardKey.keyF, control: true): _searchFocus.requestFocus,
      const SingleActivator(LogicalKeyboardKey.keyN, control: true): () { if (!_refreshing) unawaited(_add()); },
      const SingleActivator(LogicalKeyboardKey.keyE, control: true): () {
        if (selectedEntry != null && !_exporting) {
          final ids = memberships.where((m)=>m.itemId==selectedEntry.id).map((m)=>m.subscriptionId).toSet();
          final names = subscriptions.where((s)=>ids.contains(s.id)).map((s)=>s.name).toList()..sort();
          unawaited(_export(selectedEntry,names.isEmpty?'Shard':names.first));
        }
      },
      const SingleActivator(LogicalKeyboardKey.keyR, control: true): () {
        if (!_refreshing) unawaited(_refresh(subscriptions.where((s) => s.enabled).map((s) => Uri.parse(s.url)).toList()));
      },
    }, child: Focus(autofocus: true, child: Scaffold(
      key:_scaffoldKey,
      appBar: AppBar(
        title: Text(labels.appTitle),
        actions: [
          if (MediaQuery.sizeOf(context).width>=1200) IconButton(onPressed:_toggleNavigation,tooltip:labels.toggleNavigation,icon:const Icon(Icons.view_sidebar)),
          if(selectedEntry!=null) IconButton(onPressed:()=>setState(()=>_fullDetail=!_fullDetail),tooltip:labels.fullDetail,icon:Icon(_fullDetail?Icons.fullscreen_exit:Icons.fullscreen)),
          SizedBox(width: MediaQuery.sizeOf(context).width<600?100:180, child: TextField(
            focusNode: _searchFocus,
            decoration: InputDecoration(hintText: labels.search, prefixIcon: const Icon(Icons.search)),
            onChanged: (value) => setState(() => _query = value),
          )),
          IconButton(tooltip: _syncLabel(labels), onPressed: _syncSettings,
            icon: Icon(_syncStatus == SyncStatus.success ? Icons.cloud_done :
                _syncStatus == SyncStatus.failed || _syncStatus == SyncStatus.suspended ?
                Icons.cloud_off : Icons.cloud_sync)),
          IconButton(tooltip: labels.settings, onPressed: _settings, icon: const Icon(Icons.settings)),
          if (_refreshing)
            IconButton(
              tooltip: labels.cancel,
              onPressed: () {
                _cancelled = true;
                for (final token in _requests) { token.cancel(); }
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
                  child: LinearProgressIndicator(value: _refreshTotal == 0 ? null : _refreshDone / _refreshTotal),
                ),
              )
            : null,
      ),
      drawer: MediaQuery.sizeOf(context).width < 1200
          ? Drawer(child: SafeArea(child: navigation()))
          : null,
      body: LayoutBuilder(
        builder: (context, constraints) {
          if (_fullDetail && selectedEntry!=null) return detail();
          if (constraints.maxWidth < 600) {
            if (_sourceType == 'stories') return stories();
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
              if (constraints.maxWidth >= 1200 && _navigationVisible) ...[
                SizedBox(width: _navigationWidth.clamp(160.0,340.0), child: navigation()),
                handle((delta)=>setState(()=>_navigationWidth=(_navigationWidth+delta).clamp(160.0,340.0))),
              ],
              if (_sourceType == 'stories')
                Expanded(child: stories())
              else ...[
                SizedBox(width: _listWidth.clamp(220.0,constraints.maxWidth>=1200?540.0:constraints.maxWidth*0.55), child: listing()),
                handle((delta)=>setState(()=>_listWidth=(_listWidth+delta).clamp(220.0,540.0))),
                Expanded(child: detail()),
              ],
            ],
          );
        },
      ),
    )));
  }
}
