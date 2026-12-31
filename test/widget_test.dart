import 'dart:convert';

import 'package:expense_tracker/ledger.dart';
import 'package:expense_tracker/main.dart';
import 'package:expense_tracker/reminders.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

void main() {
  test(
    'version 1 backups retain primary categories without a secondary category',
    () {
      final old = Ledger.empty().toJson()
        ..['version'] = 1
        ..remove('subcategories')
        ..['expenses'] = [
          {
            'paise': 1250,
            'category': 'Food',
            'mode': 'UPI',
            'note': '',
            'day': '2026-12-29',
          },
        ];
      final ledger = Ledger.decode(jsonEncode(old));
      expect(ledger.expenses.single.subcategory, isNull);
      expect(ledger.subcategories, isEmpty);
      expect(ledger.totalsFor('2026-12'), {'Food': 1250});
    },
  );

  test('secondary totals and backup references are scoped to the parent', () {
    final ledger = Ledger.empty()
      ..subcategories['Food'] = [(name: 'Coffee', emoji: '☕')]
      ..expenses.addAll([
        (
          paise: 2500,
          category: 'Food',
          subcategory: 'Coffee',
          mode: 'UPI',
          note: '',
          day: '2026-12-29',
        ),
        (
          paise: 3000,
          category: 'Food',
          subcategory: null,
          mode: 'UPI',
          note: '',
          day: '2026-12-29',
        ),
      ]);
    final backup = jsonEncode(ledger.toJson());
    final restored = Ledger.decode(backup);
    expect(restored.totalsFor('2026-12'), {'Food': 5500});
    expect(restored.totalsFor('2026-12', primary: 'Food'), {
      'Coffee': 2500,
      null: 3000,
    });
    expect(restored.csv(), contains('"Food","Coffee","UPI"'));
    expect(
      () => Ledger.decode(
        backup.replaceFirst(
          '"category":"Food","subcategory":"Coffee"',
          '"category":"Transport","subcategory":"Coffee"',
        ),
      ),
      throwsFormatException,
    );
  });

  test('daily reminders roll over at the selected local time', () {
    tzdata.initializeTimeZones();
    final zone = tz.getLocation('Asia/Kolkata');
    final now = tz.TZDateTime(zone, 2026, 12, 31, 21, 0, 1);
    expect(nextReminder(now, 1260), tz.TZDateTime(zone, 2027, 1, 1, 21));
    expect(nextReminder(now, 1261), tz.TZDateTime(zone, 2026, 12, 31, 21, 1));
  });

  test('a nonexistent spring-forward reminder keeps its wall-clock time', () {
    tzdata.initializeTimeZones();
    final zone = tz.getLocation('America/New_York');
    final now = tz.TZDateTime(zone, 2026, 3, 8, 1, 30);
    expect(nextReminder(now, 150), tz.TZDateTime(zone, 2026, 3, 9, 2, 30));
  });

  testWidgets('category editor accepts a suggested emoji', (tester) async {
    Category? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                saved = await showDialog<Category>(
                  context: context,
                  builder: (_) => const LabelEditor(
                    category: true,
                    name: '',
                    emoji: '',
                    usedNames: ['Food'],
                  ),
                );
              },
              child: const Text('New category'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('New category'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'Coffee');
    await tester.tap(find.widgetWithText(TextButton, '☕'));
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(saved, (name: 'Coffee', emoji: '☕'));
  });

  test('backdated expenses contribute only to their selected month', () {
    final ledger = Ledger.empty()
      ..expenses.addAll([
        (
          paise: 12025,
          note: 'Lunch',
          category: 'Food',
          subcategory: null,
          mode: 'UPI',
          day: '2026-02-28',
        ),
        (
          paise: 7525,
          note: '',
          category: 'Food',
          subcategory: null,
          mode: 'Cash',
          day: '2026-02-01',
        ),
        (
          paise: 1000,
          note: '',
          category: 'Food',
          subcategory: null,
          mode: 'UPI',
          day: '2026-03-01',
        ),
      ]);
    expect(ledger.totalsFor('2026-02'), {'Food': 19550});
    expect(ledger.totalsFor('2026-03'), {'Food': 1000});
  });

  test('backups preserve all settings and reject invalid calendar dates', () {
    final ledger = Ledger.empty()
      ..modes.add('Wallet')
      ..categories.add((name: 'Coffee', emoji: '☕'))
      ..reminders.add((minute: 1320, enabled: false))
      ..expenses.add((
        paise: 4250,
        note: '=1+1',
        category: 'Coffee',
        subcategory: null,
        mode: 'Wallet',
        day: '2024-02-29',
      ));
    final json = jsonEncode(ledger.toJson());
    expect(Ledger.decode(json).toJson(), ledger.toJson());
    expect(
      () => Ledger.decode(json.replaceFirst('2024-02-29', '2024-02-30')),
      throwsFormatException,
    );
    expect(ledger.csv(), contains('2024-02-29,42.50,"Coffee","","Wallet"'));
    expect(ledger.csv(), contains("'=1+1"));
  });

  test('rupee input preserves exact paise', () {
    expect(parsePaise('12.03'), 1203);
    expect(parsePaise('12.3'), 1230);
    expect(parsePaise('0.01'), 1);
    expect(parsePaise('0'), isNull);
    expect(parsePaise('12.003'), isNull);
    expect(money(12345678), '₹1,23,456.78');
  });

  testWidgets(
    'expense editor saves the selected secondary category with its date and payment mode',
    (tester) async {
      final ledger = Ledger.empty()
        ..modes.add('Wallet')
        ..subcategories['Food'] = [(name: 'Coffee', emoji: '☕')];
      final original = (
        paise: 100,
        category: 'Food',
        subcategory: null,
        mode: 'Wallet',
        note: '',
        day: '2024-02-29',
      );
      Expense? saved;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  saved = await Navigator.push<Expense>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => Scaffold(
                        body: ExpenseEditor(ledger: ledger, expense: original),
                      ),
                    ),
                  );
                },
                child: const Text('Open editor'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open editor'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, '41.20');
      await tester.tap(find.text('None').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('☕  Coffee').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Save expense'));
      await tester.tap(find.text('Save expense'));
      await tester.pumpAndSettle();
      expect(saved, (
        paise: 4120,
        category: 'Food',
        subcategory: 'Coffee',
        mode: 'Wallet',
        note: '',
        day: '2024-02-29',
      ));
    },
  );
}
