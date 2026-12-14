import 'package:flutter/animation.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

// Each value eases from wherever it is to its new
// target on its own timing, all driven by one ticker that stops when idle
class Glides extends ChangeNotifier {
  late final Ticker _ticker;
  final List<Glide> _all = [];
  Duration _now = Duration.zero;

  Glides(TickerProvider vsync) {
    _ticker = vsync.createTicker(_tick);
  }

  Glide add(double value) {
    final g = Glide._(this, value);
    _all.add(g);
    return g;
  }

  void _changed() => notifyListeners();

  void _run() {
    if (_ticker.isActive) return;
    _now = Duration.zero;
    _ticker.start();
  }

  void _tick(Duration elapsed) {
    _now = elapsed;
    var moving = false;
    for (final g in _all) {
      moving = g._step(elapsed) || moving;
    }
    notifyListeners();
    if (!moving) _ticker.stop();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }
}

class Glide {
  final Glides _owner;
  double _value;
  double _from = 0;
  double _to;
  Duration _start = Duration.zero;
  Duration _delay = Duration.zero;
  Duration _length = Duration.zero;
  Curve _curve = Curves.linear;
  bool _moving = false;

  Glide._(this._owner, double value)
      : _value = value,
        _to = value;

  double get value => _value;

  void to(double target, Duration length,
      {Duration delay = Duration.zero, Curve curve = Curves.ease}) {
    if (target == _to) return;
    _to = target;
    if (length == Duration.zero && delay == Duration.zero) {
      _moving = false;
      _value = target;
      _owner._changed();
      return;
    }
    _from = _value;
    _start = _owner._ticker.isActive ? _owner._now : Duration.zero;
    _delay = delay;
    _length = length;
    _curve = curve;
    _moving = true;
    _owner._run();
  }

  void jump(double target) => to(target, Duration.zero);

  bool _step(Duration now) {
    if (!_moving) return false;
    final t = _length == Duration.zero
        ? 1.0
        : ((now - _start - _delay).inMicroseconds / _length.inMicroseconds)
            .clamp(0.0, 1.0);
    if (now - _start < _delay) return true;
    _value = _from + (_to - _from) * _curve.transform(t);
    if (t >= 1) {
      _value = _to;
      _moving = false;
    }
    return _moving;
  }
}
