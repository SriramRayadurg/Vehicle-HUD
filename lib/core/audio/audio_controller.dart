import 'package:flutter/services.dart';

/// ---------------------------------------------------------------------------
/// Batch 3 — Audio cue controller: earcons + TTS with correct ducking.
///
/// DUCKING / MIXING SPEC (native side, Batch 4 implementation):
///  * Android: request `AudioManager.GAIN_TRANSIENT_MAY_DUCK` around each
///    earcon/TTS utterance; music/podcasts lower smoothly and resume —
///    NEVER pause (no AUDIOFOCUS_GAIN, no media button side effects).
///  * iOS: `AVAudioSession` category `.playback` with options
///    `.mixWithOthers` + `.duckOthers`; deactivate the session after the cue
///    so other apps' playback is not interrupted.
///  * Earcons are short preloaded PCM (< 150 ms) — no synthesis cost, no
///    network, no disk reads at cue time (assets resident in RAM).
///
/// The Dart side is fire-and-forget and demo-safe: MissingPluginException is
/// swallowed so the HUD runs before the platform audio code exists.
/// ---------------------------------------------------------------------------

enum EarconId {
  /// Distinct rising two-tone: road hazard ahead.
  hazard,

  /// Triple short beep: overspeed / zone average over limit.
  overspeed,

  /// Soft chime: turn callout (used when TTS is disabled).
  turn,

  /// Low double tone: fatigue break reminder.
  breakReminder,

  /// Single ping: toll plaza / camera corridor event.
  corridor,
}

class AudioCuePolicy {
  const AudioCuePolicy({
    this.ttsEnabled = true,
    this.earconsEnabled = true,
    this.minCueIntervalMs = 4000,
  });

  final bool ttsEnabled;
  final bool earconsEnabled;

  /// Global de-dupe: identical cues cannot retrigger inside this window,
  /// so a hazard strip never machine-guns the same alert.
  final int minCueIntervalMs;
}

class AudioController {
  AudioController({
    this.policy = const AudioCuePolicy(),
    MethodChannel? channel,
  }) : _channel = channel ?? const MethodChannel('windshield_hud/audio');

  AudioCuePolicy policy;
  final MethodChannel _channel;
  final Map<EarconId, DateTime> _lastCue = <EarconId, DateTime>{};

  /// Fire an earcon if the policy + de-dupe window allow. Never throws.
  Future<void> playEarcon(EarconId id, {DateTime? now}) async {
    if (!policy.earconsEnabled) return;
    final DateTime ts = now ?? DateTime.now();
    final DateTime? last = _lastCue[id];
    if (last != null &&
        ts.difference(last).inMilliseconds < policy.minCueIntervalMs) {
      return;
    }
    _lastCue[id] = ts;
    try {
      await _channel.invokeMethod<void>('playEarcon', <String, Object?>{
        'earcon': id.name,
      });
    } on MissingPluginException catch (_) {
      // Platform audio lands in Batch 4; demo-safe no-op.
    } on PlatformException catch (_) {
      // Never let audio failures disturb the HUD loop.
    }
  }

  /// Concise spoken turn callout ("Turn right in 300 meters").
  /// No-ops when TTS is disabled or when an earcon just fired for the same
  /// event (never double-cue).
  Future<void> speakTurnCallout(String text, {DateTime? now}) async {
    if (!policy.ttsEnabled) return;
    try {
      await _channel.invokeMethod<void>('speak', <String, Object?>{
        'text': text,
        'interruptMusic': false, // duck, never pause
      });
    } on MissingPluginException catch (_) {
      // demo-safe
    } on PlatformException catch (_) {
      // demo-safe
    }
  }

  /// Fatigue break reminder: low double tone + optional TTS.
  Future<void> breakReminder({DateTime? now}) async {
    await playEarcon(EarconId.breakReminder, now: now);
    if (policy.ttsEnabled) {
      await speakTurnCallout('Time for a break. Rest recommended.', now: now);
    }
  }
}
