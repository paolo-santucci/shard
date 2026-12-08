// SPDX-License-Identifier: AGPL-3.0-only
/// Synthetic media only. No account IDs, URL, credentials or provider data.
enum FixtureMedia { photo, video }
enum FixtureKind { post, carousel, reel, story }

class SocialFixture {
  const SocialFixture(this.id,this.profile,this.kind,this.created,this.media,{this.expires});
  final String id;
  final String profile;
  final FixtureKind kind;
  final DateTime created;
  final List<FixtureMedia> media;
  final DateTime? expires;
}

class MockSocialSource {
  const MockSocialSource();
  List<SocialFixture> items(DateTime now,{bool stories=false,bool hideReels=false}) {
    final data=[
      SocialFixture('photo','fixture-a',FixtureKind.post,now.subtract(const Duration(hours:1)),[FixtureMedia.photo]),
      SocialFixture('carousel','fixture-a',FixtureKind.carousel,now.subtract(const Duration(hours:2)),
        [FixtureMedia.photo,FixtureMedia.video,FixtureMedia.photo]),
      SocialFixture('reel','fixture-b',FixtureKind.reel,now.subtract(const Duration(hours:3)),[FixtureMedia.video]),
      SocialFixture('story-new','fixture-b',FixtureKind.story,now.subtract(const Duration(hours:1)),
        [FixtureMedia.video],expires:now.add(const Duration(hours:23))),
      SocialFixture('story-old','fixture-b',FixtureKind.story,now.subtract(const Duration(hours:4)),
        [FixtureMedia.photo],expires:now.add(const Duration(hours:20))),
      SocialFixture('story-a','fixture-a',FixtureKind.story,now.subtract(const Duration(hours:5)),
        [FixtureMedia.photo],expires:now.add(const Duration(hours:19))),
      SocialFixture('expired','fixture-a',FixtureKind.story,now.subtract(const Duration(hours:25)),
        [FixtureMedia.photo],expires:now.subtract(const Duration(hours:1))),
    ];
    final result=data.where((item)=>
      (item.kind==FixtureKind.story)==stories &&
      (!hideReels || item.kind!=FixtureKind.reel) &&
      (item.expires==null || item.expires!.isAfter(now))).toList();
    if(stories) {
      final newest=<String,DateTime>{};
      for(final item in result) {
        final previous=newest[item.profile];
        if(previous==null || item.created.isAfter(previous)) newest[item.profile]=item.created;
      }
      result.sort((a,b) {
        final profile=newest[b.profile]!.compareTo(newest[a.profile]!);
        if(profile!=0) return profile;
        final name=a.profile.compareTo(b.profile);
        return name!=0?name:a.created.compareTo(b.created);
      });
    } else {
      result.sort((a,b)=>b.created.compareTo(a.created));
    }
    return List.unmodifiable(result);
  }
}
