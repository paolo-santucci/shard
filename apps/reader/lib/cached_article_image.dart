// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shard_media/shard_media.dart';

Future<MediaCache>? _sharedCache;
Future<MediaCache> articleMediaCache() => _sharedCache ??= _createCache();

Future<MediaCache> _createCache() async {
  final dir=await getApplicationCacheDirectory();
  return MediaCache(Directory(dir.path+Platform.pathSeparator+'shard-images'));
}

class CachedArticleImage extends StatefulWidget {
  const CachedArticleImage({super.key,required this.uri,required this.alt});
  final Uri uri;
  final String alt;
  @override
  State<CachedArticleImage> createState()=>_CachedArticleImageState();
}
class _CachedArticleImageState extends State<CachedArticleImage>
    with WidgetsBindingObserver {
  CancelToken? _token;
  Future<CachedImage?>? _image;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }
  void _load() {
    _token?.cancel();
    final token=CancelToken();
    _token=token;
    final lifecycle=WidgetsBinding.instance.lifecycleState;
    final active=lifecycle==null || lifecycle==AppLifecycleState.resumed ||
        lifecycle==AppLifecycleState.inactive;
    _image=articleMediaCache().then((c)=>c.load(widget.uri,token,allowNetwork:active));
  }
  @override
  void didUpdateWidget(CachedArticleImage old) {
    super.didUpdateWidget(old);
    if(old.uri!=widget.uri) _load();
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if(state==AppLifecycleState.hidden || state==AppLifecycleState.paused ||
        state==AppLifecycleState.detached) {
      _token?.cancel();
    }
  }
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _token?.cancel();
    super.dispose();
  }
  @override
  Widget build(BuildContext context)=>FutureBuilder<CachedImage?>(
    future:_image,
    builder:(context,snapshot) {
      final image=snapshot.data;
      if(image==null) return Text(widget.alt);
      return GestureDetector(
        onTap:()=>showDialog<void>(context:context,builder:(context)=>Dialog(
          child:InteractiveViewer(child:Image.memory(image.bytes,semanticLabel:widget.alt)),
        )),
        child:Image.memory(image.bytes,semanticLabel:widget.alt,
          cacheWidth:1600,errorBuilder:(_,_,_)=>Text(widget.alt)),
      );
    },
  );
}
