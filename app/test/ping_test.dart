// Timed notifications (Ping): when one goes off, how they are stored and
// listed, what the desktop poll says, and the pane they are written in.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:todo_widget/app_state.dart';
import 'package:todo_widget/reminders.dart';
import 'package:todo_widget/sync/local_store.dart';
import 'package:todo_widget/sync/models.dart';
import 'package:todo_widget/theme.dart';
import 'package:todo_widget/ui/thought_sheet.dart';

Ping ping(DateTime at, {String? recur, String text = 'pills'}) => Ping(
  uuid: 'p-$text',
  text: text,
  at: reminderStamp(at),
  recur: recur,
  createdAt: '2026-12-01T10:00:00.000+01:00',
  updatedAt: '2026-12-01T10:00:00.000+01:00',
);

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('when it goes off', () {
    test('a one-off once, then never', () {
      final p = ping(DateTime(2026, 12, 14, 21));
      expect(
        p.nextAfter(DateTime(2026, 12, 14, 8)),
        DateTime(2026, 12, 14, 21),
      );
      expect(p.nextAfter(DateTime(2026, 12, 14, 22)), isNull);
      expect(
        p.occurrencesIn(DateTime(2026, 12, 14, 20), DateTime(2026, 12, 14, 22)),
        [DateTime(2026, 12, 14, 21)],
      );
    });

    test('a daily one every day at its time, from long ago too', () {
      final p = ping(DateTime(2024, 1, 1, 21), recur: Recur.daily);
      expect(
        p.nextAfter(DateTime(2026, 12, 14, 22)),
        DateTime(2026, 12, 15, 21),
      );
      expect(p.upcoming(DateTime(2026, 12, 14, 8), count: 3), [
        DateTime(2026, 12, 14, 21),
        DateTime(2026, 12, 15, 21),
        DateTime(2026, 12, 16, 21),
      ]);
      expect(
        p.occurrencesIn(DateTime(2026, 12, 13, 22), DateTime(2026, 12, 15, 22)),
        [DateTime(2026, 12, 14, 21), DateTime(2026, 12, 15, 21)],
      );
    });

    test('a weekday one set for a Sunday starts on the Monday', () {
      // 13 December 2026 is a Sunday.
      final p = ping(DateTime(2026, 12, 13, 9), recur: Recur.weekdays);
      expect(p.nextAfter(DateTime(2026, 12, 12)), DateTime(2026, 12, 14, 9));
      expect(p.upcoming(DateTime(2026, 12, 18, 10), count: 2), [
        DateTime(2026, 12, 21, 9),
        DateTime(2026, 12, 22, 9),
      ], reason: 'Friday, then over the weekend to Monday');
    });

    test('a rule this build does not know is a one-off', () {
      final p = ping(DateTime(2026, 12, 14, 21), recur: 'every-2-w');
      expect(p.repeats, isFalse);
      expect(p.nextAfter(DateTime(2026, 12, 15)), isNull);
    });
  });

  test('saved, listed soonest first, edited and deleted', () async {
    final store = await LocalStore.open(
      path: inMemoryDatabasePath,
      singleInstance: false,
    );
    final s = AppState(store);
    await s.load();
    final now = DateTime.now();
    await s.savePing('later', now.add(const Duration(days: 2)));
    await s.savePing(
      'daily',
      now.subtract(const Duration(days: 3)).add(const Duration(hours: 1)),
      recur: Recur.daily,
    );
    await s.savePing('over', now.subtract(const Duration(hours: 1)));

    expect(
      [for (final (p, _) in s.upcomingPings()) p.text],
      ['daily', 'later'],
    );

    final daily = s.pings.firstWhere((p) => p.text == 'daily');
    await s.savePing(
      'daily, changed',
      now.add(const Duration(hours: 5)),
      uuid: daily.uuid,
    );
    expect(
      s.pings.where((p) => p.uuid == daily.uuid).single.recur,
      isNull,
      reason: 'saved without a repeat, it no longer repeats',
    );
    expect(s.pings.length, 3, reason: 'an edit, not a new one');

    await s.deletePing(s.pings.firstWhere((p) => p.text == 'later'));
    expect(
      [for (final (p, _) in s.upcomingPings()) p.text],
      ['daily, changed'],
    );
    await store.close();
  });

  test(
    'the desktop poll says each occurrence once, restarts included',
    () async {
      final store = await LocalStore.open(
        path: inMemoryDatabasePath,
        singleInstance: false,
      );
      final t0 = DateTime(2026, 12, 14, 20, 59);
      await store.putPing(ping(DateTime(2026, 12, 1, 21), recur: Recur.daily));
      final fired = <DateTime>[];
      ReminderService poll() => ReminderService(
        store,
        onDue: (_) async {},
        onPingsDue: (due) async => fired.addAll(due.map((d) => d.$2)),
      );

      await poll().tick(t0); // first ever look: from now on, nothing old
      expect(fired, isEmpty);
      await poll().tick(t0.add(const Duration(minutes: 2)));
      expect(fired, [DateTime(2026, 12, 14, 21)]);
      await poll().tick(t0.add(const Duration(minutes: 3))); // a restart
      expect(fired, hasLength(1));

      // Off for two days: only what fell inside the grace is still news.
      await poll().tick(DateTime(2026, 12, 16, 22));
      expect(fired, [DateTime(2026, 12, 14, 21), DateTime(2026, 12, 16, 21)]);
      await store.close();
    },
  );

  group('the pane', () {
    late List<(String, DateTime, String?)> saved;

    Future<void> pump(WidgetTester tester, {Ping? edit}) async {
      saved = [];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                ThoughtSheet(
                  accent: T.accent,
                  enterSaves: true,
                  initialText: edit?.text,
                  initialAt: edit?.atTime,
                  initialRecur: edit?.recur,
                  onAdd: (_, _, _) async => fail('not a thought'),
                  onAddPing: (text, at, recur) async =>
                      saved.add((text, at, recur)),
                  onClose: () {},
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('the time comes from the words, and is required', (
      tester,
    ) async {
      await pump(tester);
      await tester.enterText(find.byType(TextField), 'stretch');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(saved, isEmpty, reason: 'no time yet: the menu opens instead');
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'stretch in 10 minutes');
      await tester.pump();
      expect(find.textContaining('Notifies you'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(saved.single.$1, 'stretch');
      expect(saved.single.$3, isNull);
    });

    testWidgets('the ↻ picks a repeat', (tester) async {
      await pump(tester);
      await tester.enterText(find.byType(TextField), 'pills tomorrow 21:00');
      await tester.tap(find.byIcon(Icons.repeat_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Every day').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('every day'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(saved.single.$1, 'pills');
      expect(saved.single.$2.hour, 21);
      expect(saved.single.$3, Recur.daily);
    });

    testWidgets('editing starts from what it says', (tester) async {
      await pump(
        tester,
        edit: ping(
          DateTime.now().add(const Duration(days: 1)),
          recur: Recur.weekly,
          text: 'bins',
        ),
      );
      expect(find.text('bins'), findsOneWidget);
      expect(find.textContaining('every week'), findsOneWidget);
      expect(find.text('Save & another'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(saved.single.$1, 'bins');
      expect(saved.single.$3, Recur.weekly);
    });
  });
}
