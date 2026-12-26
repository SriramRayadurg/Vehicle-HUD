/// ---------------------------------------------------------------------------
/// Batch 2 — Frame pacer consumer.
///
/// The platform bridge enforces the HARD display cap (Surface.setFrameRate /
/// CADisplayLink.preferredFramesPerSecond — Batch 4). This class enforces the
/// Flutter-side repaint rate so the Dart render loop never redraws faster
/// than the active policy FPS, even if the OS hands out 90/120 Hz ticks.
/// Pure + injectable clock => unit-testable.
/// ---------------------------------------------------------------------------
class FrameThrottler {
  FrameThrottler({int fps = 30}) : _fps = fps.clamp(1, 60);

  int _fps;
  DateTime? _lastRender;

  int get fps => _fps;

  /// Called whenever FramePacer commits a new mode; resets the phase so the
  /// new cadence starts cleanly.
  void setFps(int fps) {
    _fps = fps.clamp(1, 60);
    _lastRender = null;
  }

  /// Returns true when the tick at [now] should produce a repaint.
  /// First tick always renders ( primes the HUD ).
  bool shouldRender(DateTime now) {
    final DateTime? last = _lastRender;
    if (last == null) {
      _lastRender = now;
      return true;
    }
    final int intervalMicros = (1000000 / _fps).round();
    if (now.difference(last).inMicroseconds >= intervalMicros) {
      _lastRender = now;
      return true;
    }
    return false;
  }
}
