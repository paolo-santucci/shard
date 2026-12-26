// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shard_core/shard_core.dart';
import 'package:shard_source_instagram/shard_source_instagram.dart';

/// Where the session is kept. The only production implementation is the
/// desktop keyring: without one, connecting fails instead of writing a file.
abstract interface class SessionStore {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> delete();
}

final class KeyringSessionStore implements SessionStore {
  const KeyringSessionStore();
  static const _key = 'shard.instagram.session';
  static const _secrets = FlutterSecureStorage();

  @override
  Future<String?> read() => _secrets.read(key: _key);
  @override
  Future<void> write(String value) => _secrets.write(key: _key, value: value);
  @override
  Future<void> delete() => _secrets.delete(key: _key);
}

enum InstagramStatus { disconnected, connected, expired }

/// Owns the single Instagram session and its in-memory stories. Disconnected
/// is the default: no request is made before the user connects an account.
class InstagramController extends ChangeNotifier {
  InstagramController({
    InstagramApiClient? api,
    SessionStore store = const KeyringSessionStore(),
    DateTime Function()? clock,
  }) : _api = api ?? InstagramApiClient(),
       _store = store,
       _clock = clock ?? DateTime.now;

  static const _storyInterval = Duration(minutes: 15);

  final InstagramApiClient _api;
  final SessionStore _store;
  final DateTime Function() _clock;
  InstagramSession? _session;
  bool _expired = false;
  bool _disposed = false;
  List<InstagramStory> _stories = const [];
  DateTime? _storiesCheckedAt;

  InstagramStatus get status => _session == null
      ? InstagramStatus.disconnected
      : _expired
      ? InstagramStatus.expired
      : InstagramStatus.connected;

  InstagramAccess? get access => _session?.access;
  String? get username => _session?.username;

  List<InstagramStory> get stories {
    final now = _clock();
    return _stories.where((s) => s.expiresAt.isAfter(now)).toList();
  }

  /// Whether posts of [profile] can be requested now.
  bool canFetch(Uri profile) =>
      status == InstagramStatus.connected && _session!.covers(profile);

  /// Stories follow ordinary refreshes, not more often than every 15 minutes
  /// unless the user refreshes by hand.
  bool storiesDue({required bool manual}) =>
      status == InstagramStatus.connected &&
      (manual ||
          _storiesCheckedAt == null ||
          _clock().difference(_storiesCheckedAt!) >= _storyInterval);

  Future<void> initialize() async {
    try {
      final raw = await _store.read();
      if (raw != null) _session = InstagramSession.fromJson(jsonDecode(raw));
    } catch (_) {
      // A locked or missing keyring leaves profiles as manual bookmarks.
      _session = null;
    }
    _changed();
  }

  Future<List<InstagramSession>> accounts(
    InstagramAccess access,
    String token,
    CancelToken cancel,
  ) => _api.connect(access, token.trim(), cancel);

  /// The session is used only after the keyring has accepted it.
  Future<void> connect(InstagramSession session) async {
    await _store.write(jsonEncode(session.toJson()));
    _replace(session);
  }

  /// Forget the session locally, even when the keyring cannot be reached.
  /// Downloaded posts stay until the user removes the profile.
  Future<void> disconnect() async {
    _replace(null);
    await _store.delete();
  }

  void _replace(InstagramSession? session) {
    _session = session;
    _expired = false;
    _stories = const [];
    _storiesCheckedAt = null;
    _changed();
  }

  Future<FeedPage> fetchPosts(Uri profile, CancelToken cancel) =>
      _authorized((session) => _api.fetchPosts(session, profile, cancel));

  Future<void> refreshStories(CancelToken cancel) async {
    final session = _session;
    _storiesCheckedAt = _clock();
    final stories = await _authorized(
      (session) => _api.fetchStories(session, cancel),
    );
    // The account may have been changed while the request was running.
    if (!identical(session, _session)) return;
    _stories = stories;
    _changed();
  }

  Future<T> _authorized<T>(
    Future<T> Function(InstagramSession session) request,
  ) async {
    final session = _session;
    if (session == null || _expired) {
      throw const SourceFailure(FailureType.sessionExpired);
    }
    try {
      return await request(session);
    } on SourceFailure catch (failure) {
      if (failure.type == FailureType.sessionExpired &&
          identical(session, _session)) {
        _expired = true;
        _changed();
      }
      rethrow;
    }
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _api.close();
    super.dispose();
  }
}
