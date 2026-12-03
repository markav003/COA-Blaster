// Programmer: Mark Antonov
// Date: 12/03/2026
// description: shuffle bag over every video from every account, so bigger accounts show up proportionally more

import 'dart:math';

class VideoRef {
  const VideoRef(this.account, this.id);
  final String account;
  final String id;

  @override
  bool operator ==(Object other) => other is VideoRef && other.id == id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => '@$account/$id';
}

// every video plays once per round, in random order, before anything repeats
class ShuffleBag {
  ShuffleBag([Random? rng]) : _rng = rng ?? Random();

  final Random _rng;
  List<VideoRef> _all = [];
  final List<VideoRef> _bag = [];
  VideoRef? _last;

  int get size => _all.length;
  int get remaining => _bag.length;

  void setAll(Iterable<VideoRef> items) {
    final next = items.toSet().toList();
    final nextSet = next.toSet();
    final oldSet = _all.toSet();
    _bag.removeWhere((v) => !nextSet.contains(v));
    // new videos join the current round at random spots
    for (final v in next) {
      if (!oldSet.contains(v)) _bag.insert(_rng.nextInt(_bag.length + 1), v);
    }
    _all = next;
  }

  VideoRef? next() {
    if (_all.isEmpty) return null;
    if (_bag.isEmpty) {
      _bag
        ..addAll(_all)
        ..shuffle(_rng);
      // avoid the same video twice in a row across rounds
      if (_bag.length > 1 && _bag.last == _last) {
        final t = _bag.first;
        _bag.first = _bag.last;
        _bag.last = t;
      }
    }
    final v = _bag.removeLast();
    _last = v;
    return v;
  }

  void remove(VideoRef v) {
    _all.remove(v);
    _bag.remove(v);
  }
}

// what's been played, so swiping down can go back and swiping up replays forward first
class PlayHistory {
  PlayHistory({this.cap = 50});
  final int cap;
  final List<VideoRef> _items = [];
  int _pos = -1;

  VideoRef? forward() => _pos < _items.length - 1 ? _items[++_pos] : null;

  VideoRef? back() => _pos > 0 ? _items[--_pos] : null;

  bool get canGoBack => _pos > 0;

  void push(VideoRef v) {
    _items.add(v);
    if (_items.length > cap) _items.removeAt(0);
    _pos = _items.length - 1;
  }
}
