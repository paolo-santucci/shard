// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shard_core/shard_core.dart' show webUri;
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_all/webview_all.dart';

import 'l10n/generated/app_localizations.dart';

const _applicationOrigin = 'https://org.shard.reader';

/// Experimental native WebKit renderer. No privileged bridge is installed on
/// ordinary pages. The player bridge accepts only finite playback positions.
class EmbeddedBrowser extends StatefulWidget {
  const EmbeddedBrowser({
    super.key,
    required this.url,
    this.videoId,
    this.startSeconds = 0,
    this.onPosition,
  });

  final Uri url;
  final String? videoId;
  final int startSeconds;
  final Future<void> Function(int)? onPosition;

  @override
  State<EmbeddedBrowser> createState() => _EmbeddedBrowserState();
}

class _EmbeddedBrowserState extends State<EmbeddedBrowser>
    with WidgetsBindingObserver {
  WebViewController? _controller;
  bool _failed = false;
  bool _hidden = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    try {
      final controller = WebViewController();
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await controller.setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (request) {
          if (request.url == 'about:blank' || webUri(request.url) != null) {
            return NavigationDecision.navigate;
          }
          return NavigationDecision.prevent;
        },
        onWebResourceError: (error) {
          if (mounted && !_hidden && error.isForMainFrame != false) {
            setState(() => _failed = true);
          }
        },
      ));
      final videoId = widget.videoId;
      if (videoId != null) {
        if (!RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(videoId)) {
          throw const FormatException('Invalid video ID');
        }
        await controller.addJavaScriptChannel('ShardPlayer',
          onMessageReceived: (message) {
            if (!mounted || _hidden) return;
            final value = int.tryParse(message.message);
            if (value != null && value >= 0 && value <= 864000) {
              final callback = widget.onPosition;
              if (callback != null) {
                unawaited(callback(value).catchError((Object _) {}));
              }
            } else if (message.message == 'error') {
              setState(() => _failed = true);
            }
          },
        );
        await controller.loadHtmlString(_playerHtml(videoId, widget.startSeconds),
          baseUrl: _applicationOrigin + '/');
      } else {
        await controller.loadRequest(widget.url);
      }
      if (!mounted || _hidden) {
        await controller.loadRequest(Uri.parse('about:blank'));
        return;
      }
      setState(() => _controller = controller);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _hidden = true;
      final controller = _controller;
      if (controller != null) {
        unawaited(controller.loadRequest(Uri.parse('about:blank')).catchError((Object _) {}));
      }
      if (mounted) setState(() => _controller = null);
    } else if (state == AppLifecycleState.resumed && _hidden) {
      _hidden = false;
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final controller = _controller;
    if (controller != null) {
      unawaited(controller.loadRequest(Uri.parse('about:blank')).catchError((Object _) {}));
    }
    super.dispose();
  }

  Future<void> _external() async {
    try {
      if (await launchUrl(widget.url, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    if (mounted) setState(() => _failed = true);
  }

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context)!;
    final controller = _controller;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.videoId == null ? labels.original : labels.playVideo),
        actions: [
          IconButton(onPressed: _external,
            tooltip: labels.externalBrowser, icon: const Icon(Icons.open_in_new)),
        ],
      ),
      body: _failed
          ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(labels.mediaUnavailable),
              TextButton(onPressed: _external, child: Text(labels.externalBrowser)),
            ]))
          : controller == null
              ? const Center(child: CircularProgressIndicator())
              : WebViewWidget(controller: controller),
    );
  }
}

/// Official IFrame Player API only. No raw streams, overlays, hidden controls,
/// ad suppression or automatic playback. App ID matches generated Linux host.
String _playerHtml(String id, int start) => '''
<!doctype html>
<html><head><meta charset="utf-8">
<meta name="referrer" content="strict-origin-when-cross-origin">
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>html,body,#player{margin:0;width:100%;height:100%;min-width:200px;min-height:200px;background:#000}</style>
</head><body><div id="player"></div>
<script src="https://www.youtube.com/iframe_api"></script>
<script>
let player;
let timer;
function sendPosition() {
  if (player && typeof player.getCurrentTime === 'function') {
    const seconds = player.getCurrentTime();
    if (Number.isFinite(seconds)) ShardPlayer.postMessage(String(Math.floor(seconds)));
  }
}
function onYouTubeIframeAPIReady() {
  player = new YT.Player('player', {
    videoId: ''' + jsonEncode(id) + ''',
    playerVars: {autoplay:0, controls:1, playsinline:1, fs:1,
      start:''' + start.clamp(0, 864000).toString() + ''',
      origin:''' + jsonEncode(_applicationOrigin) + '''},
    events: {
      onStateChange: function(e) {
        sendPosition();
        clearInterval(timer);
        if (e.data === YT.PlayerState.PLAYING) {
          timer = setInterval(sendPosition, 5000);
        }
      },
      onError: function() { ShardPlayer.postMessage('error'); }
    }
  });
}
</script></body></html>
''';
