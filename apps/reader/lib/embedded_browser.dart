// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shard_core/shard_core.dart' show webUri;
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_all/webview_all.dart';

import 'l10n/generated/app_localizations.dart';
import 'player_pages.dart';

/// Experimental native WebKit renderer. No privileged bridge is installed on
/// ordinary pages. The player bridge accepts only [PlayerMessage] values.
class EmbeddedBrowser extends StatefulWidget {
  const EmbeddedBrowser({
    super.key,
    required this.url,
    this.player,
    this.startSeconds = 0,
    this.onPosition,
  });

  /// The original page: shown when [player] is null, and always offered as
  /// the external fallback.
  final Uri url;

  /// Builds the local player page for a start position.
  final PlayerPage Function(int startSeconds)? player;
  final int startSeconds;
  final Future<void> Function(int)? onPosition;

  @override
  State<EmbeddedBrowser> createState() => _EmbeddedBrowserState();
}

class _EmbeddedBrowserState extends State<EmbeddedBrowser>
    with WidgetsBindingObserver {
  WebViewController? _controller;
  late int _position = widget.startSeconds;
  PlayerMessage? _error;
  bool _stopped = false;
  bool _hidden = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final controller = WebViewController();
      final page = widget.player?.call(_position);
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            final uri = webUri(request.url);
            if (page != null && uri != null && leavesYoutubePlayer(uri)) {
              unawaited(_external(uri));
              return NavigationDecision.prevent;
            }
            return uri != null || request.url == 'about:blank'
                ? NavigationDecision.navigate
                : NavigationDecision.prevent;
          },
          onWebResourceError: (error) {
            if (error.isForMainFrame != false) _fail(const PlayerError(null));
          },
        ),
      );
      if (page == null) {
        await controller.loadRequest(widget.url);
      } else {
        await controller.addJavaScriptChannel(
          playerChannel,
          onMessageReceived: (message) => _receive(message.message),
        );
        await controller.loadHtmlString(page.html, baseUrl: page.baseUrl);
      }
      if (!mounted || _hidden) {
        await controller.loadRequest(Uri.parse('about:blank'));
        return;
      }
      setState(() => _controller = controller);
    } catch (_) {
      _fail(const PlayerError(null));
    }
  }

  void _receive(String raw) {
    if (!mounted || _hidden) return;
    switch (parsePlayerMessage(raw)) {
      case PlayerPosition(:final seconds):
        _position = seconds;
        final callback = widget.onPosition;
        // Losing one position update must not interrupt playback.
        if (callback != null) {
          unawaited(callback(seconds).catchError((Object _) {}));
        }
      case final PlayerError error:
        _fail(error);
      case final VideoFileError error:
        _fail(error);
      case null:
        break;
    }
  }

  void _fail(PlayerMessage error) {
    if (!mounted || _hidden) return;
    _unload();
    setState(() => _error = error);
  }

  /// Leaving the page is what stops audio, video and network activity.
  void _unload() {
    final controller = _controller;
    _controller = null;
    if (controller != null) {
      unawaited(
        controller
            .loadRequest(Uri.parse('about:blank'))
            .catchError((Object _) {}),
      );
    }
  }

  void _reload() {
    setState(() {
      _error = null;
      _stopped = false;
    });
    unawaited(_load());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _hidden = true;
      _unload();
      if (mounted) setState(() => _stopped = true);
    } else if (state == AppLifecycleState.resumed) {
      _hidden = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _unload();
    super.dispose();
  }

  Future<void> _external(Uri url) async {
    try {
      if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // Reported below, as when the desktop refuses the address.
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppLocalizations.of(context)!.externalFailed)),
      );
    }
  }

  String _status(AppLocalizations labels) => switch (_error) {
    null => labels.playerStopped,
    VideoFileError() => labels.videoFileUnplayable,
    PlayerError(code: 100) => labels.playerNotFound,
    PlayerError(code: 101 || 150) => labels.playerNotEmbeddable,
    PlayerError(:final code?) => labels.playerError(code),
    _ => labels.mediaUnavailable,
  };

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context)!;
    final controller = _controller;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.player == null ? labels.original : labels.playVideo),
        actions: [
          IconButton(
            onPressed: () => _external(widget.url),
            tooltip: labels.externalBrowser,
            icon: const Icon(Icons.open_in_new),
          ),
        ],
      ),
      body: _error != null || _stopped
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_status(labels), textAlign: TextAlign.center),
                  TextButton(onPressed: _reload, child: Text(labels.reload)),
                  TextButton(
                    onPressed: () => _external(widget.url),
                    child: Text(labels.externalBrowser),
                  ),
                ],
              ),
            )
          : controller == null
          ? const Center(child: CircularProgressIndicator())
          : WebViewWidget(controller: controller),
    );
  }
}
