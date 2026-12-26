import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:shard_core/shard_core.dart';
import 'package:shard_source_rss/youtube_handle.dart';
import 'package:test/test.dart';

class FixtureAdapter implements HttpClientAdapter {
  FixtureAdapter(this.status,this.body);
  final int status;
  final String body;
  RequestOptions? request;
  @override
  Future<ResponseBody> fetch(RequestOptions options,Stream<Uint8List>? requestStream,
      Future<void>? cancelFuture) async {
    request=options;
    return ResponseBody.fromString(body,status,headers:{
      'content-type':['application/json'],
    });
  }
  @override
  void close({bool force=false}) {}
}

void main() {
  test('handles only from bare input or exact YouTube URL', () {
    expect(youtubeHandle('@Example'), '@Example');
    expect(youtubeHandle('https://www.youtube.com/@Example/'), '@Example');
    for (final value in [
      'https://youtube.com.evil.test/@Example',
      'https://youtube.com/@Example/unknown',
      'https://youtube.com/watch?v=@Example',
      'http://youtube.com/@Example',
      '@a',
    ]) {
      expect(youtubeHandle(value), isNull);
    }
  });

  test('share links and channel tabs resolve to the same handle', () {
    for (final value in [
      'https://youtube.com/@Example?si=abc',
      'https://m.youtube.com/@Example',
      'https://www.youtube.com/@Example/videos',
      'https://www.youtube.com/@Example/shorts?x=1',
    ]) {
      expect(youtubeHandle(value), '@Example');
    }
  });

  test('official lookup uses fixed host and header-only key', () async {
    final fixture=FixtureAdapter(200,'{"items":[{"id":"UC1234567890123456789012"}]}');
    final resolver=YoutubeHandleResolver(dio:Dio()..httpClientAdapter=fixture);
    addTearDown(resolver.close);
    final result=await resolver.resolve('@Example','fixtureKey',CancelToken());
    expect(result.toString(),'https://www.youtube.com/feeds/videos.xml?channel_id=UC1234567890123456789012');
    expect(fixture.request!.uri.host,'youtube.googleapis.com');
    expect(fixture.request!.uri.queryParameters['forHandle'],'@Example');
    expect(fixture.request!.uri.toString(),isNot(contains('fixtureKey')));
    expect(fixture.request!.headers['x-goog-api-key'],'fixtureKey');
    expect(fixture.request!.followRedirects,isFalse);
  });

  test('empty, invalid or redirected responses never guess channel IDs', () async {
    for(final fixture in [FixtureAdapter(200,'{"items":[]}'),
      FixtureAdapter(200,'{"items":[{"id":"not-an-id"}]}'),FixtureAdapter(302,'')]) {
      final resolver=YoutubeHandleResolver(dio:Dio()..httpClientAdapter=fixture);
      try {
        await expectLater(resolver.resolve('@Example','fixtureKey',CancelToken()),throwsA(isA<SourceFailure>()));
      } finally { resolver.close(); }
    }
  });
}
