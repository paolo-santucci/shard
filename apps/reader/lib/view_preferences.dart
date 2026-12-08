// SPDX-License-Identifier: AGPL-3.0-only
enum HomeView { all, rss, youtube, instagram, unread, saved }
enum ListMode { automatic, compact, cards }

double boundedPreference(String? raw,double fallback,double min,double max) {
  final value=double.tryParse(raw??'');
  return value==null || !value.isFinite || value<min || value>max?fallback:value;
}

T enumPreference<T extends Enum>(List<T> values,String? stored,T fallback) {
  for (final value in values) {
    if (value.name == stored) return value;
  }
  return fallback;
}

/// Keep existing visible order while away from the top. New IDs are
/// deferred, changed content remains live, removed IDs disappear.
class FeedOrder {
  String? _scope;
  List<String> _shown = [];
  int pending = 0;

  List<String> update(String scope,List<String> incoming,{required bool acceptNew}) {
    if (_scope != scope || acceptNew) {
      _scope = scope;
      _shown = List.of(incoming);
      pending = 0;
    } else {
      final current = incoming.toSet();
      _shown = _shown.where(current.contains).toList();
      pending = current.length - _shown.length;
    }
    return List.unmodifiable(_shown);
  }
}
