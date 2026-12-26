import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:atlas_music/services/glass_settings.dart';
import 'package:atlas_music/services/snapshot_scheduler.dart';
import 'package:atlas_music/services/theme_settings.dart';

class _Clock {
  DateTime value = DateTime(2026, 1, 1, 12);

  DateTime call() => value;

  Future<void> advance(WidgetTester tester, Duration elapsed) async {
    value = value.add(elapsed);
    await tester.pump(elapsed);
    await tester.pump();
  }
}

class _Recorder {
  _Recorder({this.permissionResult = true});

  int saves = 0;
  int permissions = 0;
  bool permissionResult;
  final List<bool Function()> eligibility = [];
  final List<Future<bool> Function()> replies = [];

  Future<bool> save({
    required ThemeSettings theme,
    required GlassSettings? glass,
    required bool Function() canWrite,
  }) {
    saves++;
    eligibility.add(canWrite);
    if (replies.isEmpty) return Future.value(true);
    return replies.removeAt(0)();
  }

  Future<bool> requestPermission() async {
    permissions++;
    return permissionResult;
  }
}

SnapshotScheduler _makeScheduler(_Clock clock, _Recorder recorder) {
  final scheduler = SnapshotScheduler(
    now: clock.call,
    save: recorder.save,
    requestPermission: recorder.requestPermission,
  );
  addTearDown(scheduler.dispose);
  return scheduler;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('fresh install is off with a 24 hour default and no timer',
      (tester) async {
    final clock = _Clock();
    final recorder = _Recorder();
    final scheduler = _makeScheduler(clock, recorder);

    await scheduler.start(theme: ThemeSettings(), glass: null);

    expect(scheduler.enabled, isFalse);
    expect(scheduler.interval, const Duration(hours: 24));
    expect(SnapshotScheduler.intervals, const [
      Duration(hours: 6),
      Duration(hours: 12),
      Duration(hours: 24),
      Duration(days: 7),
    ]);

    await clock.advance(tester, const Duration(days: 10));
    expect(recorder.saves, 0);
    expect(recorder.permissions, 0);
  });

  testWidgets('enabling asks permission once and a changed interval resets due',
      (tester) async {
    final clock = _Clock();
    final recorder = _Recorder();
    final scheduler = _makeScheduler(clock, recorder);
    await scheduler.start(theme: ThemeSettings(), glass: null);

    expect(await scheduler.setEnabled(true), isTrue);
    expect(scheduler.enabled, isTrue);
    expect(recorder.permissions, 1);

    await clock.advance(tester, const Duration(hours: 1));
    await scheduler.setInterval(const Duration(hours: 6));
    expect(recorder.permissions, 1);

    await clock.advance(tester, const Duration(hours: 5));
    expect(recorder.saves, 0);

    await clock.advance(tester, const Duration(hours: 1));
    expect(recorder.saves, 1);
    expect(recorder.eligibility.single(), isTrue);

    await clock.advance(tester, const Duration(hours: 6));
    expect(recorder.saves, 2);

    expect(await scheduler.setEnabled(false), isTrue);
    expect(recorder.permissions, 1);
    await clock.advance(tester, const Duration(days: 2));
    expect(recorder.saves, 2);
  });

  testWidgets('denied permission keeps automatic snapshots off',
      (tester) async {
    final clock = _Clock();
    final recorder = _Recorder(permissionResult: false);
    final scheduler = _makeScheduler(clock, recorder);
    await scheduler.start(theme: ThemeSettings(), glass: null);

    expect(await scheduler.setEnabled(true), isFalse);
    expect(scheduler.enabled, isFalse);
    expect(recorder.permissions, 1);

    await clock.advance(tester, const Duration(days: 2));
    expect(recorder.saves, 0);
  });

  testWidgets('unsupported persisted interval falls back to 24 hours',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'auto_snapshot_enabled': true,
      'auto_snapshot_interval_minutes': 60,
      'auto_snapshot_next_due': _Clock().value
          .add(const Duration(hours: 24))
          .millisecondsSinceEpoch,
    });
    final clock = _Clock();
    final recorder = _Recorder();
    final scheduler = _makeScheduler(clock, recorder);

    await scheduler.start(theme: ThemeSettings(), glass: null);

    expect(scheduler.enabled, isTrue);
    expect(scheduler.interval, const Duration(hours: 24));
  });

  testWidgets('restart keeps the deadline and catches up once when overdue',
      (tester) async {
    final clock = _Clock();
    final recorder = _Recorder();
    final first = _makeScheduler(clock, recorder);
    await first.start(theme: ThemeSettings(), glass: null);
    expect(await first.setEnabled(true), isTrue);

    await clock.advance(tester, const Duration(hours: 10));
    first.pause();

    final second = _makeScheduler(clock, recorder);
    await second.start(theme: ThemeSettings(), glass: null);
    await tester.pump();
    expect(recorder.saves, 0);

    await clock.advance(tester, const Duration(hours: 13));
    expect(recorder.saves, 0);
    await clock.advance(tester, const Duration(hours: 1));
    expect(recorder.saves, 1);
    expect(recorder.permissions, 1);

    second.pause();
    await clock.advance(tester, const Duration(hours: 25));

    final third = _makeScheduler(clock, recorder);
    await third.start(theme: ThemeSettings(), glass: null);
    await tester.pump();
    expect(recorder.saves, 2);
    expect(recorder.permissions, 1);

    await clock.advance(tester, const Duration(hours: 23));
    expect(recorder.saves, 2);
    await clock.advance(tester, const Duration(hours: 1));
    expect(recorder.saves, 3);
  });

  testWidgets('timer stops while paused and resume catches up once',
      (tester) async {
    final clock = _Clock();
    final recorder = _Recorder();
    final scheduler = _makeScheduler(clock, recorder);
    await scheduler.start(theme: ThemeSettings(), glass: null);
    expect(await scheduler.setEnabled(true), isTrue);

    scheduler.pause();
    await clock.advance(tester, const Duration(days: 2));
    expect(recorder.saves, 0);

    scheduler.resume();
    await tester.pump();
    expect(recorder.saves, 1);
    await tester.pump();
    expect(recorder.saves, 1);

    await clock.advance(tester, const Duration(hours: 1));
    expect(recorder.saves, 1);

    scheduler.pause();
    await clock.advance(tester, const Duration(hours: 24));
    expect(recorder.saves, 1);

    scheduler.resume();
    await tester.pump();
    expect(recorder.saves, 2);
  });

  testWidgets('failed and throwing saves retry later and only advance on success',
      (tester) async {
    final clock = _Clock();
    final recorder = _Recorder();
    recorder.replies.addAll([
      () async => false,
      () async => throw StateError('disk'),
      () async => true,
      () async => true,
    ]);
    final scheduler = _makeScheduler(clock, recorder);
    await scheduler.start(theme: ThemeSettings(), glass: null);
    expect(await scheduler.setEnabled(true), isTrue);
    await scheduler.setInterval(const Duration(hours: 6));

    await clock.advance(tester, const Duration(hours: 6));
    expect(recorder.saves, 1);

    await clock.advance(tester, const Duration(minutes: 14));
    expect(recorder.saves, 1);
    await clock.advance(tester, const Duration(minutes: 1));
    expect(recorder.saves, 2);

    await clock.advance(tester, const Duration(minutes: 14));
    expect(recorder.saves, 2);
    await clock.advance(tester, const Duration(minutes: 1));
    expect(recorder.saves, 3);

    await clock.advance(tester, const Duration(hours: 5, minutes: 59));
    expect(recorder.saves, 3);
    await clock.advance(tester, const Duration(minutes: 1));
    expect(recorder.saves, 4);
  });

  testWidgets('snapshot conflict suspends retries until toggled off and on',
      (tester) async {
    final clock = _Clock();
    final recorder = _Recorder();
    recorder.replies.addAll([
      () async => throw PlatformException(code: 'snapshot_conflict'),
      () async => true,
    ]);
    final scheduler = _makeScheduler(clock, recorder);
    await scheduler.start(theme: ThemeSettings(), glass: null);
    expect(await scheduler.setEnabled(true), isTrue);
    await scheduler.setInterval(const Duration(hours: 6));

    await clock.advance(tester, const Duration(hours: 6));
    expect(recorder.saves, 1);
    expect(scheduler.enabled, isTrue);
    expect(scheduler.snapshotBlocked, isTrue);

    await clock.advance(tester, const Duration(days: 2));
    expect(recorder.saves, 1);

    expect(await scheduler.setEnabled(false), isTrue);
    expect(await scheduler.setEnabled(true), isTrue);
    await tester.pump();
    expect(recorder.saves, 2);
    expect(scheduler.enabled, isTrue);
    expect(scheduler.snapshotBlocked, isFalse);

    await clock.advance(tester, const Duration(hours: 6));
    expect(recorder.saves, 3);
  });

  testWidgets('disabling during a save blocks it and stops all scheduling',
      (tester) async {
    final clock = _Clock();
    final recorder = _Recorder();
    final pending = Completer<bool>();
    recorder.replies.add(() => pending.future);
    final scheduler = _makeScheduler(clock, recorder);
    await scheduler.start(theme: ThemeSettings(), glass: null);
    expect(await scheduler.setEnabled(true), isTrue);

    await clock.advance(tester, const Duration(hours: 24));
    expect(recorder.saves, 1);
    expect(recorder.eligibility.single(), isTrue);

    expect(await scheduler.setEnabled(false), isTrue);
    expect(recorder.eligibility.single(), isFalse);
    pending.complete(true);
    await tester.pump();

    await clock.advance(tester, const Duration(days: 3));
    expect(recorder.saves, 1);

    final restarted = _makeScheduler(clock, recorder);
    await restarted.start(theme: ThemeSettings(), glass: null);
    await clock.advance(tester, const Duration(days: 3));
    expect(recorder.saves, 1);
    expect(recorder.permissions, 1);
  });

  testWidgets('pausing during serialization makes canWrite false and skips the write',
      (tester) async {
    final clock = _Clock();
    final recorder = _Recorder();
    final gate = Completer<void>();
    recorder.replies.add(() async {
      await gate.future;
      return recorder.eligibility.last();
    });
    final scheduler = _makeScheduler(clock, recorder);
    await scheduler.start(theme: ThemeSettings(), glass: null);
    expect(await scheduler.setEnabled(true), isTrue);

    await clock.advance(tester, const Duration(hours: 24));
    expect(recorder.saves, 1);
    expect(recorder.eligibility.single(), isTrue);

    scheduler.pause();
    expect(recorder.eligibility.single(), isFalse);
    gate.complete();
    await tester.pump();

    await clock.advance(tester, const Duration(days: 2));
    expect(recorder.saves, 1);

    scheduler.resume();
    await tester.pump();
    await tester.pump();
    expect(recorder.saves, 2);
    expect(recorder.eligibility.last(), isTrue);

    await clock.advance(tester, const Duration(hours: 24));
    expect(recorder.saves, 3);
  });

  testWidgets('resuming during a save does not overlap and still arms the next',
      (tester) async {
    final clock = _Clock();
    final recorder = _Recorder();
    final pending = Completer<bool>();
    recorder.replies.add(() => pending.future);
    final scheduler = _makeScheduler(clock, recorder);
    await scheduler.start(theme: ThemeSettings(), glass: null);
    expect(await scheduler.setEnabled(true), isTrue);

    await clock.advance(tester, const Duration(hours: 24));
    expect(recorder.saves, 1);

    scheduler.pause();
    scheduler.resume();
    await tester.pump();
    expect(recorder.saves, 1);

    pending.complete(true);
    await tester.pump();
    expect(recorder.saves, 1);

    await clock.advance(tester, const Duration(hours: 23));
    expect(recorder.saves, 1);
    await clock.advance(tester, const Duration(hours: 1));
    expect(recorder.saves, 2);
  });
}
