/// ---------------------------------------------------------------------------
/// Batch 3 — Driver fatigue / break reminder (spec item 9).
///
/// Accumulates CONTINUOUS driving time; a stop longer than [resetOnStopLonger]
/// or an acknowledged break resets the counter. Fires once per threshold
/// crossing so the audio controller can chime and the UI can banner.
/// ---------------------------------------------------------------------------
library;

class FatigueReminder {
  FatigueReminder({
    this.breakAfter = const Duration(hours: 2),
    this.resetOnStopLonger = const Duration(minutes: 5),
    this.reminderEvery = const Duration(hours: 2),
  });

  /// First break recommendation (e.g. every 2 hours of continuous driving).
  final Duration breakAfter;

  /// A stop at least this long counts as a real break.
  final Duration resetOnStopLonger;

  /// Interval between repeat reminders after the first.
  final Duration reminderEvery;

  Duration _continuousDriving = Duration.zero;
  DateTime? _lastSampleAt;
  DateTime? _stoppedSince;
  DateTime? _lastReminderAt;
  bool _due = false;

  bool get due => _due;
  Duration get continuousDriving => _continuousDriving;

  /// Call at sensor tick rate (1 Hz is plenty).
  bool update({required double speedKmh, required DateTime now}) {
    final DateTime? last = _lastSampleAt;
    final double dtSec = last == null ? 0 : now.difference(last).inMilliseconds / 1000.0;
    _lastSampleAt = now;

    if (speedKmh < 2) {
      // Stopped: track break length.
      _stoppedSince ??= now;
      if (now.difference(_stoppedSince!) >= resetOnStopLonger) {
        acknowledge(now); // real break taken
      }
      return false;
    }
    _stoppedSince = null;

    if (dtSec > 0 && dtSec < 60) {
      // Ignore huge gaps (app backgrounded / phone call): not continuous.
      _continuousDriving += Duration(milliseconds: (dtSec * 1000).round());
    }

    if (!_due && _continuousDriving >= breakAfter) {
      _due = true;
      _lastReminderAt = now;
      return true;
    }
    if (_due &&
        _lastReminderAt != null &&
        now.difference(_lastReminderAt!) >= reminderEvery) {
      _lastReminderAt = now;
      return true; // repeat chime
    }
    return false;
  }

  /// Driver acknowledged the reminder (or took a break): reset the counter.
  void acknowledge(DateTime now) {
    _continuousDriving = Duration.zero;
    _due = false;
    _lastReminderAt = null;
    _lastSampleAt = now;
  }

  void reset() {
    _continuousDriving = Duration.zero;
    _stoppedSince = null;
    _lastReminderAt = null;
    _lastSampleAt = null;
    _due = false;
  }
}
