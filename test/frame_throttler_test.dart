import 'package:flutter_test/flutter_test.dart';
import 'package:windshield_hud/hud/renderer/frame_throttler.dart';

void main() {
  final DateTime t0 = DateTime.utc(2026, 1, 1);

  test('first tick always renders (primes the HUD)', () {
    final FrameThrottler t = FrameThrottler(fps: 30);
    expect(t.shouldRender(t0), isTrue);
  });

  test('30 FPS: renders at ~33.3 ms cadence, skips faster ticks', () {
    final FrameThrottler t = FrameThrottler(fps: 30);
    t.shouldRender(t0);
    expect(t.shouldRender(t0.add(const Duration(milliseconds: 8))), isFalse);
    expect(t.shouldRender(t0.add(const Duration(milliseconds: 25))), isFalse);
    expect(t.shouldRender(t0.add(const Duration(milliseconds: 34))), isTrue);
  });

  test('15 FPS eco: interval doubles', () {
    final FrameThrottler t = FrameThrottler(fps: 15);
    t.shouldRender(t0);
    expect(t.shouldRender(t0.add(const Duration(milliseconds: 40))), isFalse);
    expect(t.shouldRender(t0.add(const Duration(milliseconds: 67))), isTrue);
  });

  test('setFps resets phase and clamps to 1..60', () {
    final FrameThrottler t = FrameThrottler(fps: 30);
    t.shouldRender(t0);
    t.setFps(60);
    expect(t.fps, 60);
    // Phase reset: next tick renders immediately.
    expect(t.shouldRender(t0.add(const Duration(milliseconds: 1))), isTrue);
    t.setFps(500);
    expect(t.fps, 60);
    t.setFps(0);
    expect(t.fps, 1);
  });
}
