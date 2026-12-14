/// Exponential backoff for WebSocket reconnect attempts.
///
/// Replaces the fixed 5-second reconnect loop: a phone whose connection
/// cannot succeed (server down, expired token, captive portal) used to
/// hammer the backend every 5 seconds per socket controller, and with
/// four controllers per phone that alone could exhaust the shared rate
/// limits for every user. Delay doubles from 5 seconds up to a 5-minute
/// ceiling, so a broken connection costs the server almost nothing while
/// a healthy connection still recovers quickly.
class ReconnectBackoff {
  static const Duration initialDelay = Duration(seconds: 5);
  static const Duration maxDelay = Duration(minutes: 5);

  int _attempts = 0;

  /// Delay for the next reconnect attempt: 5s, 10s, 20s, ... capped at 5min.
  Duration next() {
    final seconds = initialDelay.inSeconds << _attempts;
    final delay = Duration(seconds: seconds);
    if (_attempts < 10) {
      _attempts++;
    }
    return delay > maxDelay ? maxDelay : delay;
  }

  /// Call when a connection succeeds — the next failure starts fast again.
  void reset() {
    _attempts = 0;
  }
}
