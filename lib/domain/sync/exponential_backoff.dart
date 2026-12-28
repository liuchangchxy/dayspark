import 'dart:math';

/// Stateful exponential backoff delay calculator (seconds).
///
/// Shares only the delay progression (`initialSeconds` → `*2` → `maxSeconds`)
/// and reset semantics; callers keep ownership of their own timers and
/// cancellation lifecycle.
class ExponentialBackoff {
  ExponentialBackoff({
    this.initialSeconds = 1,
    this.maxSeconds = 60,
  }) : assert(initialSeconds > 0, 'initialSeconds must be positive'),
       assert(maxSeconds >= initialSeconds, 'maxSeconds must be >= initialSeconds'),
       _currentSeconds = initialSeconds;

  final int initialSeconds;
  final int maxSeconds;
  int _currentSeconds;

  /// Current pending delay before advancing.
  int get currentSeconds => _currentSeconds;

  /// Returns the next delay in seconds and doubles the internal state,
  /// clamped to [maxSeconds].
  int nextDelay() {
    final delay = _currentSeconds;
    _currentSeconds = min(maxSeconds, _currentSeconds * 2);
    return delay;
  }

  /// Convenience wrapper returning [nextDelay] as a [Duration].
  Duration nextDuration() => Duration(seconds: nextDelay());

  /// Resets the delay back to [initialSeconds] after a successful operation.
  void reset() {
    _currentSeconds = initialSeconds;
  }
}
