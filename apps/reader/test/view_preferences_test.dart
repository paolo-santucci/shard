import 'package:flutter_test/flutter_test.dart';
import 'package:shard_reader/view_preferences.dart';

void main() {
  test('unknown preferences fall back to defaults', () {
    expect(enumPreference(HomeView.values,'youtube',HomeView.all),HomeView.youtube);
    expect(enumPreference(ListMode.values,'invalid',ListMode.automatic),ListMode.automatic);
  });

  test('new arrivals are deferred until accepted; removed items disappear', () {
    final order = FeedOrder();
    expect(order.update('all',['b','a'],acceptNew:true),['b','a']);
    expect(order.update('all',['d','c','b','a'],acceptNew:false),['b','a']);
    expect(order.pending,2);
    expect(order.update('all',['d','c','b'],acceptNew:false),['b']);
    expect(order.pending,2);
    expect(order.update('all',['d','c','b'],acceptNew:true),['d','c','b']);
    expect(order.pending,0);
    expect(order.update('rss',['z'],acceptNew:false),['z']);
  });
}
