// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:shard_sync/shard_sync.dart';
import 'package:xml/xml.dart';

class WebDavFailure implements Exception {
  const WebDavFailure(this.status);
  final int status;
  @override
  String toString() => 'WebDAV request failed (' + status.toString() + ')';
}

class WebDavCollision implements Exception {
  const WebDavCollision();
}

/// HTTPS-only passive storage. Callers must acquire credentials through secure
/// storage; this adapter retains them in memory only. No redirects, TLS bypass,
/// logging or unconditional overwrite fallback.
class WebDavStorage implements SyncStorage {
  WebDavStorage({
    required this.root,
    required String username,
    required String password,
    Dio? dio,
    CancelToken? cancellation,
  }) : _authorization = 'Basic ' + base64Encode(utf8.encode(username + ':' + password)),
       _dio = dio ?? Dio(BaseOptions(
         connectTimeout: const Duration(seconds: 5),
         receiveTimeout: const Duration(seconds: 15),
       )),
       _token = cancellation ?? CancelToken() {
    if (root.scheme != 'https' || root.host.isEmpty ||
        root.userInfo.isNotEmpty || root.hasQuery || root.hasFragment ||
        username.contains(':') || !root.path.endsWith('/')) {
      throw const FormatException('HTTPS collection root with trailing slash required');
    }
    _validateSegments(root.pathSegments.where((s) => s.isNotEmpty));
  }

  final Uri root;
  final String _authorization;
  final Dio _dio;
  final CancelToken _token;
  static const _maxResponse = 2 * 1024 * 1024;

  static void _validateSegments(Iterable<String> segments) {
    for (final segment in segments) {
      if (segment.isEmpty || segment == '.' || segment == '..' ||
          segment.contains('/') || segment.contains('\\') ||
          segment.contains('\u0000') || segment.contains('%')) {
        throw const FormatException('Unsafe WebDAV path');
      }
    }
  }

  List<String> _segments(String path) {
    if (path.isEmpty) return [];
    final parts = path.split('/');
    _validateSegments(parts);
    return parts;
  }

  Uri urlFor(String path, {bool collection = false}) {
    final parts = root.pathSegments.where((s) => s.isNotEmpty).toList();
    parts.addAll(_segments(path));
    return root.replace(pathSegments: [...parts, if (collection || path.isEmpty) '']);
  }

  Future<(int, Headers, Uint8List)> _request(
    String method, String path, {
    bool collection = false,
    Map<String, String> headers = const {},
    Object? body,
  }) async {
    final response = await _dio.requestUri<ResponseBody>(
      urlFor(path, collection: collection),
      data: body,
      cancelToken: _token,
      options: Options(
        method: method, followRedirects: false, responseType: ResponseType.stream,
        validateStatus: (_) => true,
        headers: {'Authorization': _authorization, ...headers},
      ),
    );
    final buffer = BytesBuilder(copy: false);
    final stream = response.data?.stream;
    if (stream != null) {
      await for (final chunk in stream.timeout(const Duration(seconds: 15))) {
        if (buffer.length + chunk.length > _maxResponse) {
          throw const FormatException('WebDAV response too large');
        }
        buffer.add(chunk);
      }
    }
    return (response.statusCode ?? 0, response.headers, buffer.takeBytes());
  }

  static const _propfind =
      '<?xml version="1.0" encoding="utf-8"?>'
      '<d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/>'
      '<d:getetag/></d:prop></d:propfind>';

  @override
  Future<void> connect() async {
    final result = await _request('PROPFIND', '', collection: true,
      headers: {'Depth': '0', 'Content-Type': 'application/xml'}, body: _propfind);
    if (result.$1 != 207) throw WebDavFailure(result.$1);
  }

  Future<void> ensureCollection(String path) async {
    final parts = _segments(path);
    for (var i = 1; i <= parts.length; i++) {
      final prefix = parts.take(i).join('/');
      final result = await _request('MKCOL', prefix, collection: true);
      if (result.$1 == 201) continue;
      if (result.$1 != 405) throw WebDavFailure(result.$1);
      final check = await _request('PROPFIND', prefix, collection: true,
        headers: {'Depth': '0', 'Content-Type': 'application/xml'}, body: _propfind);
      if (check.$1 != 207 || !_parse(check.$3).any((o) => o.path == prefix && o.collection)) {
        throw WebDavFailure(check.$1);
      }
    }
  }

  @override
  Future<List<RemoteObject>> list(String prefix) async {
    final result = await _request('PROPFIND', prefix, collection: true,
      headers: {'Depth': '1', 'Content-Type': 'application/xml'}, body: _propfind);
    if (result.$1 != 207) throw WebDavFailure(result.$1);
    final depth = _segments(prefix).length;
    return _parse(result.$3).where((o) =>
      (prefix.isEmpty || o.path.startsWith(prefix + '/')) &&
      _segments(o.path).length == depth + 1).toList();
  }

  List<RemoteObject> _parse(Uint8List bytes) {
    final text = utf8.decode(bytes);
    if (RegExp(r'<!DOCTYPE|<!ENTITY', caseSensitive: false).hasMatch(text)) {
      throw const FormatException('Unsafe WebDAV XML');
    }
    final doc = XmlDocument.parse(text);
    final base = root.pathSegments.where((s) => s.isNotEmpty).toList();
    final objects = <RemoteObject>[];
    for (final response in doc.descendants.whereType<XmlElement>()
        .where((e) => e.name.local == 'response')) {
      final hrefs = response.childElements.where((e) => e.name.local == 'href');
      if (hrefs.isEmpty) continue;
      final href = root.resolve(hrefs.first.innerText.trim());
      if (href.origin != root.origin || href.userInfo.isNotEmpty ||
          href.hasQuery || href.hasFragment) {
        throw const FormatException('Foreign WebDAV href');
      }
      final segments = href.pathSegments.where((s) => s.isNotEmpty).toList();
      _validateSegments(segments);
      if (segments.length < base.length ||
          List.generate(base.length, (i) => base[i] == segments[i]).contains(false)) {
        throw const FormatException('WebDAV href outside workspace');
      }
      for (final propstat in response.childElements.where((e) => e.name.local == 'propstat')) {
        final status = propstat.childElements.where((e) => e.name.local == 'status');
        if (status.isEmpty || !RegExp(r'\s200(?:\s|$)').hasMatch(status.first.innerText)) {
          continue;
        }
        final props = propstat.descendants.whereType<XmlElement>().toList();
        final collection = props.any((e) => e.name.local == 'collection');
        final tags = props.where((e) => e.name.local == 'getetag');
        objects.add(RemoteObject(segments.skip(base.length).join('/'),
          collection: collection, etag: tags.isEmpty ? null : tags.first.innerText));
        break;
      }
    }
    return objects;
  }

  @override
  Future<Uint8List> download(String path) async {
    if (path.isEmpty) throw const FormatException('Expected file path');
    final result = await _request('GET', path);
    if (result.$1 != 200) throw WebDavFailure(result.$1);
    return result.$3;
  }

  @override
  Future<void> putIfAbsent(String path, Uint8List bytes) async {
    final parts = _segments(path);
    if (parts.isEmpty || bytes.length > maxBatchBytes) {
      throw const FormatException('Invalid immutable object');
    }
    await ensureCollection(parts.take(parts.length - 1).join('/'));
    final result = await _request('PUT', path,
      headers: {'If-None-Match': '*', 'Content-Type': 'application/octet-stream'},
      body: bytes);
    if (result.$1 != 201 && result.$1 != 412) {
      throw WebDavFailure(result.$1);
    }
    final existing = await download(path);
    if (existing.length != bytes.length) throw const WebDavCollision();
    for (var i = 0; i < bytes.length; i++) {
      if (bytes[i] != existing[i]) throw const WebDavCollision();
    }
  }

  @override
  Future<RemoteObject?> stat(String path) async {
    final result = await _request('HEAD', path);
    if (result.$1 == 404) return null;
    if (result.$1 != 200) throw WebDavFailure(result.$1);
    return RemoteObject(path, collection: false, etag: result.$2.value('etag'));
  }

  void close() {
    _token.cancel();
    _dio.close(force: true);
  }
}
