// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:shard_core/shard_core.dart' show webUri;

const defaultCacheLimit = 500 * 1000 * 1000;
const maxImageBytes = 20 * 1000 * 1000;

class CachedImage {
  const CachedImage(this.bytes, this.extension);
  final Uint8List bytes;
  final String extension;
}

/// Raster formats only. No SVG, remote HTML, or executable content.
String? rasterExtension(List<int> b) {
  if (b.length < 12) return null;
  bool starts(List<int> prefix) {
    for (var i = 0; i < prefix.length; i++) {
      if (b[i] != prefix[i]) return false;
    }
    return true;
  }
  if (starts([137,80,78,71,13,10,26,10])) return 'png';
  if (starts([255,216,255])) return 'jpg';
  if (starts([71,73,70,56,55,97]) || starts([71,73,70,56,57,97])) return 'gif';
  if (starts([82,73,70,70]) && b[8]==87 && b[9]==69 && b[10]==66 && b[11]==80) return 'webp';
  return null;
}

/// Instagram signs file addresses again at every refresh and moves them among
/// hosts. The path alone names the file, so a cached image stays available
/// offline and for export. Every other address is compared in full.
String cacheIdentity(Uri uri) =>
    uri.scheme == 'https' &&
        (uri.host.endsWith('.cdninstagram.com') ||
            uri.host.endsWith('.fbcdn.net'))
    ? 'instagram:' + uri.path
    : uri.toString();

/// Dedicated disposable cache; never pass a vault or data directory as root.
/// Returned bytes own their memory, so eviction cannot invalidate an open image.
class MediaCache {
  MediaCache(this.root, {this.limitBytes = defaultCacheLimit}) {
    if (limitBytes < 0) throw ArgumentError('Negative cache limit');
  }
  final Directory root;
  int limitBytes;
  Future<void> _tail = Future.value();

  Future<T> _locked<T>(Future<T> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  String _key(Uri uri) =>
      sha256.convert(utf8.encode(cacheIdentity(uri))).toString();
  final _managed = RegExp(r'^[a-f0-9]{64}\.(png|jpg|gif|webp)$');

  Future<void> _ensureRoot() async {
    await root.create(recursive: true);
    if (await FileSystemEntity.type(root.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw FileSystemException('Cache root is not a real directory');
    }
  }

  Future<CachedImage?> read(Uri uri) => _locked(() async {
    if (webUri(uri.toString()) == null) return null;
    await _ensureRoot();
    final key = _key(uri);
    for (final ext in ['png','jpg','gif','webp']) {
      final file = File(p.join(root.path, key + '.' + ext));
      if (await FileSystemEntity.type(file.path, followLinks: false) !=
          FileSystemEntityType.file) continue;
      if (await file.length() > maxImageBytes) {
        await file.delete(); continue;
      }
      final bytes = await file.readAsBytes();
      if (rasterExtension(bytes) != ext) {
        await file.delete(); continue;
      }
      await file.setLastModified(DateTime.now());
      return CachedImage(bytes, ext);
    }
    return null;
  });

  Future<CachedImage?> load(Uri uri, CancelToken token, {bool allowNetwork = true}) async {
    final cached = await read(uri);
    if (cached != null || !allowNetwork || token.isCancelled ||
        webUri(uri.toString()) == null) return cached;
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 15),
      followRedirects: false, responseType: ResponseType.stream,
      validateStatus: (_) => true,
    ));
    try {
      final result = await _download(dio, uri, token).timeout(
        const Duration(seconds: 30),
        onTimeout: () { token.cancel(); return null; },
      );
      if (result == null || token.isCancelled) return null;
      await _locked(() async {
        await _ensureRoot();
        if (result.bytes.length > limitBytes) return;
        final name = _key(uri) + '.' + result.extension;
        final staging = await root.createTemp('.shard-image-');
        try {
          final temp = File(p.join(staging.path,'image'));
          await temp.writeAsBytes(result.bytes,flush:true);
          final destination = File(p.join(root.path,name));
          if (await FileSystemEntity.type(destination.path,followLinks:false) != FileSystemEntityType.link) {
            await temp.rename(destination.path);
          }
        } finally {
          await staging.delete(recursive:true);
        }
        await _prune();
      });
      return result;
    } catch (_) {
      return null;
    } finally {
      dio.close(force:true);
    }
  }

  Future<CachedImage?> _download(Dio dio, Uri uri, CancelToken token) async {
    var current = uri;
    for (var n=0;n<=4;n++) {
      final response = await dio.getUri<ResponseBody>(current,cancelToken:token,
        options:Options(headers:{'Accept':'image/png,image/jpeg,image/gif,image/webp'}));
      final body = response.data;
      if ([301,302,303,307,308].contains(response.statusCode)) {
        if (body != null) await body.stream.listen((_){}).cancel();
        final next=webUri(response.headers.value('location'),base:current);
        if(next==null || (current.scheme=='https' && next.scheme!='https')) return null;
        current=next;
        continue;
      }
      final type=(response.headers.value('content-type') ?? '').split(';').first.toLowerCase();
      if(response.statusCode!=200 || body==null ||
          !['image/png','image/jpeg','image/gif','image/webp'].contains(type)) {
        if(body!=null) await body.stream.listen((_){}).cancel();
        return null;
      }
      final bytes=BytesBuilder(copy:false);
      await for(final chunk in body.stream.timeout(const Duration(seconds:15))) {
        if(token.isCancelled || bytes.length+chunk.length>maxImageBytes) {
          token.cancel(); return null;
        }
        bytes.add(chunk);
      }
      final data=bytes.takeBytes();
      final ext=rasterExtension(data);
      return ext==null?null:CachedImage(data,ext);
    }
    return null;
  }

  Future<List<(File,FileStat)>> _files() async {
    await _ensureRoot();
    final files=<(File,FileStat)>[];
    await for(final entity in root.list(followLinks:false)) {
      if(entity is File && _managed.hasMatch(p.basename(entity.path))) {
        final stat=await entity.stat();
        files.add((entity,stat));
      }
    }
    return files;
  }

  Future<void> _prune() async {
    final files=await _files();
    files.sort((a,b)=>a.$2.modified.compareTo(b.$2.modified));
    var total=files.fold<int>(0,(n,f)=>n+f.$2.size);
    for(final f in files) {
      if(total<=limitBytes) break;
      await f.$1.delete();
      total-=f.$2.size;
    }
  }

  Future<int> usage() => _locked(() async =>
    (await _files()).fold<int>(0,(n,f)=>n+f.$2.size));

  Future<void> setLimit(int bytes) => _locked(() async {
    if (bytes < 0) throw ArgumentError('Negative cache limit');
    limitBytes = bytes;
    await _prune();
  });

  Future<void> clear() => _locked(() async {
    for(final f in await _files()) {await f.$1.delete();}
  });
}
