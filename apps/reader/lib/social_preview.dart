// SPDX-License-Identifier: AGPL-3.0-only
import 'package:flutter/material.dart';
import 'package:shard_core/social_fixture.dart';
import 'l10n/generated/app_localizations.dart';

/// Explicit in-memory fixture gallery, isolated from normal feed state,
/// persistence, sync, vault export, media loading and credentials.
class SocialPreview extends StatefulWidget {
  const SocialPreview({super.key});
  @override
  State<SocialPreview> createState()=>_SocialPreviewState();
}

class _SocialPreviewState extends State<SocialPreview> {
  final _now=DateTime.now().toUtc();
  bool _stories=false;
  bool _hideReels=false;
  int _item=0;
  int _media=0;
  bool _playing=false;

  @override
  Widget build(BuildContext context) {
    final labels=AppLocalizations.of(context)!;
    final items=const MockSocialSource().items(_now,stories:_stories,hideReels:_hideReels);
    final current=items[_item.clamp(0,items.length-1)];
    final media=current.media[_media.clamp(0,current.media.length-1)];
    void select(int next) {
      setState((){_item=next;_media=0;_playing=false;});
    }
    return Scaffold(
      appBar:AppBar(title:Text(labels.mockSocial)),
      body:ListView(padding:const EdgeInsets.all(24),children:[
        Text(labels.mockSocialNotice),
        SwitchListTile(title:Text(labels.stories),value:_stories,
          onChanged:(v)=>setState((){_stories=v;_item=0;_media=0;_playing=false;})),
        if(!_stories) SwitchListTile(title:Text(labels.mockHideReels),value:_hideReels,
          onChanged:(v)=>setState((){_hideReels=v;_item=0;_media=0;_playing=false;})),
        Text(current.profile+' · '+(switch(current.kind) {
          FixtureKind.post=>labels.mockPhoto,
          FixtureKind.carousel=>labels.mockCarousel,
          FixtureKind.reel=>labels.mockReel,
          FixtureKind.story=>labels.stories,
        }),style:Theme.of(context).textTheme.titleLarge),
        if(_stories && current.expires!=null) Text(labels.mockExpires+' '+current.expires!.toIso8601String()),
        const SizedBox(height:12),
        Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:460),
          child:AspectRatio(aspectRatio:_stories?9/16:4/3,
            child:ColoredBox(color:Theme.of(context).colorScheme.surfaceContainerHighest,
              child:Column(mainAxisAlignment:MainAxisAlignment.center,children:[
                Icon(media==FixtureMedia.photo?Icons.image_outlined:Icons.movie_outlined,size:72),
                if(media==FixtureMedia.video) TextButton.icon(
                  onPressed:()=>setState(()=>_playing=!_playing),
                  icon:Icon(_playing?Icons.pause:Icons.play_arrow),
                  label:Text(_playing?labels.mockPause:labels.mockPlay)),
                Text(labels.mockPlaceholder),
              ]))))),
        if(current.media.length>1) Row(mainAxisAlignment:MainAxisAlignment.center,children:[
          IconButton(tooltip:labels.mockPrevious,onPressed:_media==0?null:()=>setState((){_media--;_playing=false;}),
            icon:const Icon(Icons.chevron_left)),
          Text((_media+1).toString()+'/'+current.media.length.toString()),
          IconButton(tooltip:labels.mockNext,onPressed:_media==current.media.length-1?null:()=>setState((){_media++;_playing=false;}),
            icon:const Icon(Icons.chevron_right)),
        ]),
        Row(mainAxisAlignment:MainAxisAlignment.center,children:[
          TextButton(onPressed:_item==0?null:()=>select(_item-1),child:Text(labels.mockPrevious)),
          Text((_item+1).toString()+'/'+items.length.toString()),
          TextButton(onPressed:_item==items.length-1?null:()=>select(_item+1),child:Text(labels.mockNext)),
        ]),
      ]),
    );
  }
}
