import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:windshield_hud/main.dart';

/// Batch 6 final audit — boots the real app shell (replay-driven HUD + guard
/// overlay + demo controls) and pumps several simulated seconds. Any uncaught
/// exception, overflow or failed assertion fails this test.
void main() {
  testWidgets('app shell boots and renders without runtime errors',
      (WidgetTester tester) async {
    await tester.pumpWidget(const WindshieldHudApp());
    // Let the replay harness tick a few times (timer-driven).
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 5));
    expect(tester.takeException(), isNull);
    // The HUD surface must be present in the tree.
    expect(find.byType(CustomPaint), findsWidgets);
    // Dispose cleanly (cancels replay timers / tickers).
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
