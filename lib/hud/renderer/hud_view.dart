import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../../core/fps/frame_pacer.dart';
import '../../core/maps/hud_map_style.dart';
import '../../core/maps/pmtiles_pack.dart';
import '../../platform/hud_bridge.dart';
import '../guard/long_haul_guard.dart';
import '../themes/hud_tokens.dart';
import 'calibration.dart';
import 'frame_throttler.dart';
import 'hud_map_panel.dart';
import 'hud_painter.dart';
import 'hud_state.dart';

/// ---------------------------------------------------------------------------
/// Batch 2 — HUD surface.
///
/// Responsibilities:
///  * Repaint ONLY at FramePacer.targetFps (FrameThrottler gates vsync ticks;
///    the platform bridge enforces the hard display cap — Batch 4).
///  * Gestures (disabled under Touch Lock): corner-drag resize, vertical
///    swipe = blind brightness override, double-tap = toggle Touch Lock.
///  * Long-Haul Guard overlay + early solar-overheat banner (Full density).
///
/// All native bridge calls are demo-safe: MissingPluginException is swallowed
/// so the HUD runs on a dev machine before the Batch 3/4 platform code exists.
/// ---------------------------------------------------------------------------
class HudView extends StatefulWidget {
  const HudView({
    super.key,
    required this.pacer,
    required this.state,
    required this.tokens,
    required this.calibration,
    required this.density,
    required this.guard,
    required this.onCalibrationChanged,
    required this.onDensityChanged,
    required this.onBrightnessChanged,
    this.mapRegistry,
    this.mapPack,
    this.mapVariant = HudMapStyleVariant.dayHighContrast,
  });

  final FramePacer pacer;
  final HudRenderState state;
  final HudTokens tokens;
  final MountCalibration calibration;
  final LayoutDensity density;
  final GuardSnapshot? guard;
  final ValueChanged<MountCalibration> onCalibrationChanged;
  final ValueChanged<LayoutDensity> onDensityChanged;
  final ValueChanged<double?> onBrightnessChanged;

  /// Patch Batch 1 — optional offline map inputs. Null registry/pack => the
  /// painted Eco vector strip renders exactly as before (zero behavior change).
  final PmtilesPackRegistry? mapRegistry;
  final PmtilesPackInfo? mapPack;
  final HudMapStyleVariant mapVariant;

  @override
  State<HudView> createState() => _HudViewState();
}

class _HudViewState extends State<HudView>
    with SingleTickerProviderStateMixin {
  static const double _cornerZonePx = 56;

  final FrameThrottler _throttler = FrameThrottler(fps: 30);
  late final Ticker _ticker;
  final BurnInSpec _burnIn = const BurnInSpec();
  final DisplayCapController _display = const DisplayCapController();

  CornerHandle? _activeCorner;
  Offset _lastPan = Offset.zero;
  double? _liveBrightness;
  bool _swipeMode = false;

  @override
  void initState() {
    super.initState();
    _throttler.setFps(widget.pacer.targetFps);
    _ticker = createTicker((Duration _) => _onTick())..start();
  }

  @override
  void didUpdateWidget(covariant HudView old) {
    super.didUpdateWidget(old);
    if (widget.pacer.targetFps != _throttler.fps) {
      _throttler.setFps(widget.pacer.targetFps);
      // Push the new hard cap to the platform display bridge (no-op in demo).
      _requestCap(widget.pacer.targetFps);
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  void _onTick() {
    if (!mounted) return;
    if (_throttler.shouldRender(DateTime.now())) {
      setState(() {});
    }
  }

  Future<void> _requestCap(int fps) async {
    try {
      await _display.requestFrameCap(fps);
    } on MissingPluginException catch (_) {
      // Platform side lands in Batch 3/4; demo-safe no-op.
    } on PlatformException catch (_) {
      // Same: never let bridge failures kill the HUD loop.
    }
  }

  // ------------------------------------------------------------- gestures --

  void _onPanStart(DragStartDetails d) {
    if (widget.calibration.touchLock) return;
    final Size size = context.size ?? const Size(1, 1);
    _lastPan = d.localPosition;
    _activeCorner = _cornerAt(d.localPosition, size);
    _swipeMode = _activeCorner == null;
  }

  void _onPanUpdate(DragUpdateDetails d) {
    if (widget.calibration.touchLock || _activeCorner == null && !_swipeMode) {
      return;
    }
    final Offset delta = d.localPosition - _lastPan;
    _lastPan = d.localPosition;
    final Size size = context.size ?? const Size(1, 1);

    if (_activeCorner != null) {
      widget.onCalibrationChanged(
        widget.calibration.applyCornerDrag(_activeCorner!, delta, size),
      );
    } else if (_swipeMode) {
      // Blind vertical swipe: up = brighter.
      final double current = _liveBrightness ??
          widget.calibration.brightnessOverride ??
          0.6;
      final double next = (current - delta.dy / size.height * 2).clamp(0.05, 1.0);
      setState(() => _liveBrightness = next);
      widget.onBrightnessChanged(next);
    }
  }

  void _onPanEnd(DragEndDetails d) {
    if (_swipeMode && _liveBrightness != null) {
      widget.onCalibrationChanged(
        widget.calibration.copyWith(brightnessOverride: _liveBrightness),
      );
    }
    setState(() {
      _activeCorner = null;
      _swipeMode = false;
      _liveBrightness = null;
    });
  }

  void _onDoubleTap() {
    if (widget.calibration.touchLock) return; // lock stays until OS unlock
    widget.onCalibrationChanged(
      widget.calibration.copyWith(touchLock: true),
    );
  }

  CornerHandle? _cornerAt(Offset p, Size size) {
    if (p.dx < _cornerZonePx && p.dy < _cornerZonePx) {
      return CornerHandle.topLeft;
    }
    if (p.dx > size.width - _cornerZonePx && p.dy < _cornerZonePx) {
      return CornerHandle.topRight;
    }
    if (p.dx < _cornerZonePx && p.dy > size.height - _cornerZonePx) {
      return CornerHandle.bottomLeft;
    }
    if (p.dx > size.width - _cornerZonePx &&
        p.dy > size.height - _cornerZonePx) {
      return CornerHandle.bottomRight;
    }
    return null;
  }

  // ---------------------------------------------------------------- build --

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: _onPanStart,
      onPanUpdate: _onPanUpdate,
      onPanEnd: _onPanEnd,
      onDoubleTap: _onDoubleTap,
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final Size size = constraints.biggest;
          final Rect hud = widget.calibration.hudRect(size);
          final bool showMap =
              hudMapShouldRender(
                fullDensity: widget.density == LayoutDensity.full,
                pack: widget.mapPack,
                latitude: widget.state.latitude,
                ecoLockActive: widget.guard?.mode == HudFrameMode.ecoLock,
              ) &&
              widget.mapRegistry != null;
          return Stack(
            children: <Widget>[
              RepaintBoundary(
                child: CustomPaint(
                  painter: HudPainter(
                    tokens: widget.tokens,
                    state: widget.state,
                    calibration: widget.calibration,
                    burnIn: _burnIn,
                    density: widget.density,
                    now: DateTime.now(),
                    brightnessIndicator: _liveBrightness,
                    drawVectorStrip: !showMap,
                  ),
                  size: Size.infinite,
                ),
              ),
              if (showMap)
                Positioned.fromRect(
                  rect: HudPainter.vectorStripRect(hud),
                  child: HudMapPanel(
                    pack: widget.mapPack!,
                    registry: widget.mapRegistry!,
                    variant: widget.mapVariant,
                    latitude: widget.state.latitude!,
                    longitude: widget.state.longitude ?? 0,
                    bearingDeg: widget.state.headingDeg,
                  ),
                ),
              if (widget.density == LayoutDensity.full && widget.guard != null)
                GuardOverlayPanel(guard: widget.guard!),
              if (widget.guard != null && widget.guard!.banner != GuardBannerLevel.none)
                OverheatBanner(level: widget.guard!.banner),
              if (!widget.calibration.touchLock)
                Positioned(
                  right: 8,
                  bottom: 8,
                  child: _DensityChip(
                    density: widget.density,
                    onTap: _cycleDensity,
                  ),
                ),
              if (widget.calibration.touchLock)
                const Positioned(
                  left: 8,
                  bottom: 8,
                  child: Icon(Icons.lock_outline, color: Color(0xFF616161), size: 18),
                ),
            ],
          );
        },
      ),
    );
  }

  void _cycleDensity() {
    final LayoutDensity next = widget.density == LayoutDensity.minimal
        ? LayoutDensity.standard
        : widget.density == LayoutDensity.standard
            ? LayoutDensity.full
            : LayoutDensity.minimal;
    widget.onDensityChanged(next);
  }
}

/// Long-Haul Guard telemetry panel (Full density only). Public so the Batch 5
/// headless showcase capture harness can reuse the exact production widget.
class GuardOverlayPanel extends StatelessWidget {
  const GuardOverlayPanel({super.key, required this.guard});

  final GuardSnapshot guard;

  @override
  Widget build(BuildContext context) {
    final List<String> lines = guard.lines();
    return Positioned(
      right: 12,
      top: 12,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xFF000000),
          border: Border.all(color: const Color(0xFF1C222C), width: 1),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Text>[
              for (final String line in lines)
                Text(
                  line,
                  style: TextStyle(
                    color: line.contains('OVER BUDGET')
                        ? const Color(0xFFFF1744)
                        : const Color(0xFF9E9E9E),
                    fontSize: 11,
                    height: 1.5,
                    letterSpacing: 0.8,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Early solar/thermal overheat advisory banner. Public for showcase capture.
class OverheatBanner extends StatelessWidget {
  const OverheatBanner({super.key, required this.level});

  final GuardBannerLevel level;

  @override
  Widget build(BuildContext context) {
    final bool urgent = level == GuardBannerLevel.urgentOverheat;
    return Positioned(
      left: 0,
      right: 0,
      top: 0,
      child: Container(
        color: urgent ? const Color(0xFFFF1744) : const Color(0xFFFFB300),
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Text(
          urgent
              ? 'THERMAL LIMIT REACHED — ECO LOCK ACTIVE'
              : 'SOLAR OVERHEAT RISK — SHADE THE DASHBOARD MOUNT',
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: Color(0xFF000000),
            fontSize: 13,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.1,
          ),
        ),
      ),
    );
  }
}

/// Quick density switch (Minimal -> Standard -> Full), hidden under Touch Lock.
class _DensityChip extends StatelessWidget {
  const _DensityChip({required this.density, required this.onTap});

  final LayoutDensity density;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const Map<LayoutDensity, String> labels = <LayoutDensity, String>{
      LayoutDensity.minimal: 'MIN',
      LayoutDensity.standard: 'STD',
      LayoutDensity.full: 'FULL',
    };
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: const Color(0xFF000000),
          border: Border.all(color: const Color(0xFF2A3140), width: 1),
        ),
        child: Text(
          labels[density]!,
          style: const TextStyle(
            color: Color(0xFF9AA7B8),
            fontSize: 11,
            letterSpacing: 1.4,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
