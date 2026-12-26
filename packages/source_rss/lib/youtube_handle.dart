// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:shard_core/shard_core.dart';
import 'shard_source_rss.dart';

final _handlePattern=RegExp(r'^@[A-Za-z0-9._-]{3,30}$');

const _channelTabs = {
  'featured',
  'videos',
  'shorts',
  'streams',
  'playlists',
  'community',
  'about',
};

/// Conservative ASCII handle subset. Other handles use manual channel ID.
/// Share links carry tracking parameters and may point at a channel tab.
String? youtubeHandle(String raw) {
  final input = raw.trim();
  if (_handlePattern.hasMatch(input)) return input;
  final uri = webUri(input);
  if (uri == null ||
      uri.scheme != 'https' ||
      !youtubeHosts.contains(uri.host) ||
      uri.hasPort)
    return null;
  final segments = uri.pathSegments.where((p) => p.isNotEmpty).toList();
  if (segments.isEmpty ||
      segments.length > 2 ||
      !_handlePattern.hasMatch(segments.first) ||
      (segments.length == 2 && !_channelTabs.contains(segments.last)))
    return null;
  return segments.first;
}

/// Optional, explicit one-shot official API lookup. No scraping, retries,
/// credentials in URLs, redirects, persistent API responses or OAuth login.
class YoutubeHandleResolver {
  YoutubeHandleResolver({Dio? dio}):_dio=dio??Dio();
  final Dio _dio;

  Future<Uri> resolve(String handle,String apiKey,CancelToken token) async {
    if(!_handlePattern.hasMatch(handle) || apiKey.isEmpty || apiKey.length>256 ||
        !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(apiKey)) {
      throw const SourceFailure(FailureType.unsupportedContent);
    }
    final uri=Uri.https('youtube.googleapis.com','/youtube/v3/channels',{
      'part':'id','forHandle':handle,'fields':'items(id)',
    });
    try {
      return await _lookup(uri,apiKey,token).timeout(const Duration(seconds:15),
        onTimeout:(){
          token.cancel();
          throw const SourceFailure(FailureType.timeout);
        });
    } on DioException catch(error) {
      if(CancelToken.isCancel(error)) throw const SourceFailure(FailureType.cancelled);
      if(error.type==DioExceptionType.connectionTimeout ||
          error.type==DioExceptionType.receiveTimeout ||
          error.type==DioExceptionType.sendTimeout) throw const SourceFailure(FailureType.timeout);
      throw const SourceFailure(FailureType.networkUnavailable);
    } on FormatException {
      throw const SourceFailure(FailureType.malformedResponse);
    }
  }

  Future<Uri> _lookup(Uri uri,String key,CancelToken token) async {
    final response=await _dio.getUri<ResponseBody>(uri,cancelToken:token,
      options:Options(headers:{'x-goog-api-key':key,'Accept':'application/json'},
        followRedirects:false,maxRedirects:0,responseType:ResponseType.stream,
        receiveTimeout:const Duration(seconds:10),validateStatus:(_)=>true));
    final status=response.statusCode;
    if(status!=200) {
      token.cancel();
      throw SourceFailure(status==429?FailureType.rateLimited:
        status==401 || status==403?FailureType.accessDenied:
        status==404?FailureType.resourceNotFound:FailureType.unsupportedContent);
    }
    final body=response.data;
    if(body==null) throw const SourceFailure(FailureType.malformedResponse);
    final bytes=BytesBuilder(copy:false);
    await for(final chunk in body.stream) {
      if(bytes.length+chunk.length>65536) {
        token.cancel();
        throw const SourceFailure(FailureType.malformedResponse);
      }
      bytes.add(chunk);
    }
    final data=jsonDecode(utf8.decode(bytes.takeBytes()));
    if(data is! Map || data['items'] is! List) {
      throw const SourceFailure(FailureType.malformedResponse);
    }
    final items=data['items'] as List;
    if(items.isEmpty) throw const SourceFailure(FailureType.resourceNotFound);
    if(items.length!=1 || items.single is! Map || items.single['id'] is! String) {
      throw const SourceFailure(FailureType.malformedResponse);
    }
    final result=youtubeChannelFeed(items.single['id'] as String);
    if(result==null) throw const SourceFailure(FailureType.malformedResponse);
    return result;
  }

  void close()=>_dio.close(force:true);
}
