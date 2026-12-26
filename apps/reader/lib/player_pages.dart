// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:convert';

import 'package:shard_core/shard_core.dart' show webUri;
import 'package:shard_source_rss/shard_source_rss.dart' show youtubeHosts;

/// Identity sent to YouTube as Referer. It matches the desktop application ID
/// of the generated Linux host, as the embedded player terms require.
const applicationOrigin = 'https://org.shard.reader';

/// Name of the only bridge a player page can write to.
const playerChannel = 'ShardPlayer';

/// A local page for the embedded browser. It reports its state through
/// [playerChannel] using the text protocol read by [parsePlayerMessage].
final class PlayerPage {
  const PlayerPage(this.html, {this.baseUrl});
  final String html;
  final String? baseUrl;
}

sealed class PlayerMessage {
  const PlayerMessage();
}

final class PlayerPosition extends PlayerMessage {
  const PlayerPosition(this.seconds);
  final int seconds;
}

/// [code] is the YouTube error number, or null when nothing could be loaded.
final class PlayerError extends PlayerMessage {
  const PlayerError(this.code);
  final int? code;
}

/// A direct file did not play. WebKit reports an expired address and a missing
/// system decoder with the same code, so the two cannot be told apart.
final class VideoFileError extends PlayerMessage {
  const VideoFileError();
}

const _maxPosition = 864000;

/// The page is untrusted: accept bounded numbers and nothing else.
PlayerMessage? parsePlayerMessage(String raw) {
  if (raw == 'error') return const PlayerError(null);
  if (raw == 'error:file') return const VideoFileError();
  final match = RegExp(r'^(error:)?(\d{1,6})$').firstMatch(raw);
  if (match == null) return null;
  final value = int.parse(match[2]!);
  if (match[1] != null) return PlayerError(value);
  return value <= _maxPosition ? PlayerPosition(value) : null;
}

/// Whether a navigation requested inside the YouTube player opens a page of
/// the site (title, logo, "Watch on YouTube") instead of the player itself.
/// The Linux WebView reports frames and new windows alike, so without this
/// check such a link would replace the player with the whole site.
bool leavesYoutubePlayer(Uri uri) {
  if (uri.host == 'youtu.be') return true;
  if (!youtubeHosts.contains(uri.host)) return false;
  final section = uri.pathSegments.firstOrNull ?? '';
  return const {
        '',
        'watch',
        'shorts',
        'channel',
        'playlist',
        'results',
      }.contains(section) ||
      section.startsWith('@');
}

/// Text safe inside a script element of a local page.
String _script(Object value) => jsonEncode(value).replaceAll('<', r'\u003c');

const _head = '''
<!doctype html>
<html><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>html,body,#player{margin:0;width:100%;height:100%;min-width:200px;min-height:200px;background:#000}</style>
''';

/// Official IFrame Player API only. No raw streams, overlays, hidden controls,
/// ad suppression or automatic playback.
PlayerPage youtubePlayerPage(String videoId, {int startSeconds = 0}) {
  if (!RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(videoId)) {
    throw const FormatException('Invalid video ID');
  }
  return PlayerPage(baseUrl: '$applicationOrigin/', '''
$_head<meta name="referrer" content="strict-origin-when-cross-origin">
</head><body><div id="player"></div>
<script>
let player;
let timer;
function send(message) { $playerChannel.postMessage(String(message)); }
function sendPosition() {
  if (player && typeof player.getCurrentTime === 'function') {
    const seconds = player.getCurrentTime();
    if (Number.isFinite(seconds)) send(Math.floor(seconds));
  }
}
function onYouTubeIframeAPIReady() {
  player = new YT.Player('player', {
    videoId: ${_script(videoId)},
    playerVars: {autoplay:0, controls:1, playsinline:1, fs:1,
      start:${startSeconds.clamp(0, _maxPosition)},
      origin:${_script(applicationOrigin)},
      widget_referrer:${_script(applicationOrigin)}},
    events: {
      onStateChange: function(e) {
        clearInterval(timer);
        // A finished video starts again from the beginning next time.
        if (e.data === YT.PlayerState.ENDED) { send(0); return; }
        // Opening without playing must not replace the saved position.
        if (e.data === YT.PlayerState.PLAYING || e.data === YT.PlayerState.PAUSED) sendPosition();
        if (e.data === YT.PlayerState.PLAYING) timer = setInterval(sendPosition, 5000);
      },
      onError: function(e) { send('error:' + e.data); }
    }
  });
}
</script>
<script src="https://www.youtube.com/iframe_api" onerror="send('error')"></script>
</body></html>
''');
}

/// Authorized direct file, played by WebKitGTK through GStreamer. Nothing is
/// downloaded before the user presses play.
PlayerPage directVideoPage(Uri video, {Uri? poster}) {
  const attribute = HtmlEscape(HtmlEscapeMode.attribute);
  if (webUri(video.toString())?.scheme != 'https') {
    throw const FormatException('Invalid video address');
  }
  final image = poster == null
      ? ''
      : ' poster="${attribute.convert(poster.toString())}"';
  return PlayerPage('''
$_head<meta name="referrer" content="no-referrer">
<style>video{width:100%;height:100%}</style>
</head><body>
<video controls preload="none"$image src="${attribute.convert(video.toString())}"
 onerror="$playerChannel.postMessage('error:file')"></video>
</body></html>
''');
}
