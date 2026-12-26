import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'backup_service.dart';
import 'glass_settings.dart';
import 'theme_settings.dart';

typedef SnapshotSave = Future<bool> Function({
  required ThemeSettings theme,
  required GlassSettings? glass,
  required bool Function() canWrite,
});

/// Opt-in automatic snapshots. While the app is resumed, runs one snapshot
/// when the persisted deadline is reached, including a single catch-up on
/// startup or resume. Nothing runs in the background.
class SnapshotScheduler extends ChangeNotifier {
  SnapshotScheduler({
    SnapshotSave? save,
    Future<bool> Function()? requestPermission,
    DateTime Function()? now,
  })  : _save = save ?? BackupService.instance.saveSnapshot,
        _requestPermission =
            requestPermission ?? BackupService.instance.requestSnapshotPermission,
        _now = now ?? DateTime.now;

  static final SnapshotScheduler instance = SnapshotScheduler();

  static const _enabledKey = 'auto_snapshot_enabled';
  static const _intervalKey = 'auto_snapshot_interval_minutes';
  static const _nextDueKey = 'auto_snapshot_next_due';

  static const Duration defaultInterval = Duration(hours: 24);
  static const List<Duration> intervals = [
    Duration(hours: 6),
    Duration(hours: 12),
    Duration(hours: 24),
    Duration(days: 7),
  ];

  /// Pause between silent retries after a failed save.
  static const Duration retryDelay = Duration(minutes: 15);

  final SnapshotSave _save;
  final Future<bool> Function() _requestPermission;
  final DateTime Function() _now;

  bool _enabled = false;
  Duration _interval = defaultInterval;
  DateTime? _nextDue;
  bool _loaded = false;
  bool _resumed = true;
  bool _busy = false;
  bool _enabling = false;
  bool _disposed = false;
  bool _snapshotBlocked = false;
  bool _retryOnEnable = false;
  int _generation = 0;
  Timer? _timer;
  ThemeSettings? _theme;
  GlassSettings? _glass;

  bool get enabled => _enabled;
  Duration get interval => _interval;

  /// True after a `snapshot_conflict`: the timer stays suspended until the
  /// user turns snapshots off and on, or the app restarts.
  bool get snapshotBlocked => _snapshotBlocked;

  /// Loads the saved choice and starts the foreground timer when enabled.
  Future<void> start({
    required ThemeSettings theme,
    required GlassSettings? glass,
  }) async {
    if (_loaded || _disposed) return;
    _theme = theme;
    _glass = glass;
    final prefs = await SharedPreferences.getInstance();
    if (_disposed) return;
    _enabled = prefs.getBool(_enabledKey) ?? false;
    final minutes = prefs.getInt(_intervalKey);
    _interval = intervals.firstWhere(
      (d) => d.inMinutes == minutes,
      orElse: () => defaultInterval,
    );
    final due = prefs.getInt(_nextDueKey);
    _nextDue =
        _enabled && due != null ? DateTime.fromMillisecondsSinceEpoch(due) : null;
    if (_enabled && _nextDue == null) {
      _nextDue = _now().add(_interval);
      await prefs.setInt(_nextDueKey, _nextDue!.millisecondsSinceEpoch);
    }
    if (_disposed) return;
    _loaded = true;
    notifyListeners();
    _resumeWork();
  }

  /// Turns scheduling on or off. Storage permission is requested only on the
  /// transition from off to on.
  Future<bool> setEnabled(bool value) async {
    if (_disposed) return false;
    if (value == _enabled) return true;
    if (!value) {
      _enabled = false;
      _retryOnEnable = _snapshotBlocked;
      _snapshotBlocked = false;
      _generation++;
      _nextDue = null;
      _timer?.cancel();
      _timer = null;
      notifyListeners();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_enabledKey, false);
      await prefs.remove(_nextDueKey);
      return true;
    }
    if (_enabling) return false;
    _enabling = true;
    bool granted = false;
    try {
      granted = await _requestPermission();
    } catch (_) {
      granted = false;
    } finally {
      _enabling = false;
    }
    if (!granted || _disposed || _enabled) return false;
    _enabled = true;
    _snapshotBlocked = false;
    final retryNow = _retryOnEnable;
    _retryOnEnable = false;
    _generation++;
    _nextDue = retryNow ? _now() : _now().add(_interval);
    notifyListeners();
    _resumeWork();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, true);
    if (_enabled && _nextDue != null) {
      await prefs.setInt(_nextDueKey, _nextDue!.millisecondsSinceEpoch);
    }
    return true;
  }

  /// Changes the interval; the next snapshot is due one new interval from now.
  Future<void> setInterval(Duration value) async {
    if (_disposed || value <= Duration.zero || value == _interval) return;
    _interval = value;
    if (_enabled) {
      _generation++;
      _nextDue = _now().add(value);
      _resumeWork();
    }
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_intervalKey, value.inMinutes);
    if (_enabled && _nextDue != null) {
      await prefs.setInt(_nextDueKey, _nextDue!.millisecondsSinceEpoch);
    }
  }

  /// Stops timers while the app is in the background. A later [resume] catches
  /// up once if the deadline passed meanwhile.
  void pause() {
    _resumed = false;
    _timer?.cancel();
    _timer = null;
  }

  void resume() {
    if (_disposed || _resumed) return;
    _resumed = true;
    _resumeWork();
  }

  void _resumeWork() {
    if (_disposed ||
        !_loaded ||
        !_resumed ||
        !_enabled ||
        _busy ||
        _snapshotBlocked) {
      return;
    }
    _timer?.cancel();
    _timer = null;
    final due = _nextDue;
    if (due == null) {
      _nextDue = _now().add(_interval);
      _armTimer(_interval);
      unawaited(_persistNextDue());
      return;
    }
    final remaining = due.difference(_now());
    if (remaining > Duration.zero) {
      _armTimer(remaining);
    } else {
      unawaited(_runSnapshot());
    }
  }

  void _armTimer(Duration delay) {
    _timer?.cancel();
    _timer = null;
    if (_disposed ||
        !_loaded ||
        !_resumed ||
        !_enabled ||
        _snapshotBlocked) {
      return;
    }
    _timer = Timer(delay.isNegative ? Duration.zero : delay, _resumeWork);
  }

  Future<void> _runSnapshot() async {
    final theme = _theme;
    if (theme == null || _nextDue == null) return;
    _busy = true;
    final gen = _generation;
    bool ok = false;
    bool conflict = false;
    try {
      ok = await _save(
        theme: theme,
        glass: _glass,
        canWrite: () =>
            !_disposed && _enabled && _resumed && gen == _generation,
      );
    } on PlatformException catch (e) {
      conflict = e.code == 'snapshot_conflict';
      ok = false;
    } catch (_) {
      ok = false;
    }
    _busy = false;
    if (_disposed || !_enabled) return;
    if (gen != _generation) {
      _resumeWork();
      return;
    }
    if (conflict) {
      _snapshotBlocked = true;
      notifyListeners();
      return;
    }
    if (ok) {
      _nextDue = _now().add(_interval);
      await _persistNextDue();
      if (_disposed || !_enabled || gen != _generation) return;
      notifyListeners();
      _armTimer(_nextDue!.difference(_now()));
    } else {
      // Keep the overdue deadline and wait before retrying, so a failing
      // write cannot spin.
      _armTimer(retryDelay);
    }
  }

  Future<void> _persistNextDue() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final due = _nextDue;
      if (!_disposed && _enabled && due != null) {
        await prefs.setInt(_nextDueKey, due.millisecondsSinceEpoch);
      }
    } catch (_) {
      // Keep scheduling from the in-memory deadline if the write fails.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }
}
