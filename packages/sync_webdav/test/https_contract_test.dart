// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:shard_sync_webdav/shard_sync_webdav.dart';
import 'package:test/test.dart';

/// Real loopback HTTPS traffic with a test-only trust anchor. No certificate
/// validation bypass, external server or real account.
void main() {
  test('HTTPS DAV contract preserves conditional writes and confines requests', () async {
    final directory=await Directory.systemTemp.createTemp('shard-dav-');
    addTearDown(()=>directory.delete(recursive:true));
    final cert=directory.path+'/cert.pem';
    final key=directory.path+'/key.pem';
    final generated=await Process.run('openssl',[
      'req','-x509','-newkey','rsa:2048','-nodes','-days','1',
      '-subj','/CN=127.0.0.1','-addext','subjectAltName=IP:127.0.0.1',
      '-keyout',key,'-out',cert,
    ]);
    if(generated.exitCode!=0) throw StateError('Test certificate generation failed');
    final serverContext=SecurityContext()
      ..useCertificateChain(cert)..usePrivateKey(key);
    final server=await HttpServer.bindSecure(InternetAddress.loopbackIPv4,0,serverContext);
    addTearDown(()=>server.close(force:true));
    final collections=<String>{'/dav/'};
    final objects=<String,List<int>>{};
    final methods=<String>[];
    final expectedAuth='Basic '+base64Encode(utf8.encode('fixture:test'));
    Future<void> handle(HttpRequest request) async {
      final response=request.response;
      final path=request.uri.path;
      final bytes=await request.fold<List<int>>(<int>[],(a,b)=>a..addAll(b));
      methods.add(request.method);
      try {
        if(request.headers.value('authorization')!=expectedAuth) {
          response.statusCode=401;
        } else if(!path.startsWith('/dav/')) {
          response.statusCode=403;
        } else if(request.method=='PROPFIND') {
          if(!collections.contains(path)) {
            response.statusCode=404;
          } else {
            final depth=request.headers.value('depth');
            final children=<String>{path};
            if(depth=='1') {
              for(final candidate in {...collections,...objects.keys}) {
                if(candidate==path || !candidate.startsWith(path)) continue;
                final suffix=candidate.substring(path.length);
                if(suffix.replaceFirst(RegExp(r'/$'),'').contains('/')) continue;
                children.add(candidate);
              }
            }
            response.statusCode=207;
            response.headers.contentType=ContentType('application','xml',charset:'utf-8');
            response.write('<d:multistatus xmlns:d="DAV:">'+
              children.map((p)=>'<d:response><d:href>'+const HtmlEscape().convert(p)+'</d:href>'
                '<d:propstat><d:prop><d:resourcetype>'+(collections.contains(p)?'<d:collection/>':'')+
                '</d:resourcetype><d:getetag>fixture</d:getetag></d:prop>'
                '<d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>').join()+
              '</d:multistatus>');
          }
        } else if(request.method=='MKCOL') {
          response.statusCode=collections.add(path)?201:405;
        } else if(request.method=='PUT') {
          if(request.headers.value('if-none-match')!='*') {
            response.statusCode=400;
          } else if(objects.containsKey(path)) {
            response.statusCode=412;
          } else {
            objects[path]=List.of(bytes);
            response.statusCode=201;
          }
        } else if(request.method=='GET' || request.method=='HEAD') {
          if(path.endsWith('/redirect')) {
            response.statusCode=302;
            response.headers.set('location','/outside');
          } else {
            final object=objects[path];
            response.statusCode=object==null?404:200;
            if(object!=null && request.method=='GET') response.add(object);
          }
        } else {
          response.statusCode=405;
        }
      } finally {
        await response.close();
      }
    }
    final subscription=server.listen((request)=>unawaited(handle(request)));
    addTearDown(subscription.cancel);
    final trust=SecurityContext(withTrustedRoots:false)..setTrustedCertificates(cert);
    final dio=Dio()..httpClientAdapter=IOHttpClientAdapter(
      createHttpClient:()=>HttpClient(context:trust));
    final adapter=WebDavStorage(root:Uri.parse('https://127.0.0.1:'+server.port.toString()+'/dav/'),
      username:'fixture',password:'test',dio:dio);
    addTearDown(adapter.close);
    await adapter.connect();
    expect(await adapter.list(''),isEmpty);
    final first=Uint8List.fromList([1,2,3]);
    await adapter.putIfAbsent('events/writer/first',first);
    await adapter.putIfAbsent('events/writer/first',first);
    await expectLater(adapter.putIfAbsent('events/writer/first',Uint8List.fromList([9])),
      throwsA(isA<WebDavCollision>()));
    expect(await adapter.download('events/writer/first'),first);
    expect((await adapter.list('events')).single.path,'events/writer');
    expect((await adapter.list('events/writer')).single.path,'events/writer/first');
    expect(await adapter.stat('events/writer/first'),isNotNull);
    expect(await adapter.stat('missing'),isNull);
    await expectLater(adapter.download('redirect'),throwsA(isA<WebDavFailure>().having((e)=>e.status,'status',302)));
    expect(methods,containsAll(['PROPFIND','MKCOL','PUT','GET','HEAD']));
    expect(objects.keys,everyElement(startsWith('/dav/')));
  });
}
