import 'package:shard_core/social_fixture.dart';
import 'package:test/test.dart';

void main() {
  test('fixture posts, reel filter, story expiry and manual viewing order', () {
    final now=DateTime.utc(2026,12,8);
    const source=MockSocialSource();
    expect(source.items(now).map((i)=>i.id),['photo','carousel','reel']);
    expect(source.items(now,hideReels:true).map((i)=>i.id),['photo','carousel']);
    expect(source.items(now,stories:true).map((i)=>i.id),['story-old','story-new','story-a']);
    expect(source.items(now).firstWhere((i)=>i.id=='carousel').media,
      [FixtureMedia.photo,FixtureMedia.video,FixtureMedia.photo]);
  });
}
