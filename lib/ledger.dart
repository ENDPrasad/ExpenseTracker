import 'dart:convert';

import 'package:characters/characters.dart';
import 'package:intl/intl.dart';

const maximumPaise = 999999999999;
const reminderLimit = 20;
final _rupees = NumberFormat.currency(locale: 'en_IN', symbol: '₹');

String money(int paise) => _rupees.format(paise / 100);
String dayKey(DateTime date) => DateFormat('yyyy-MM-dd').format(date);

int? parsePaise(String input) {
  final match = RegExp(
    r'^(\d{1,10})(?:\.(\d{1,2}))?$',
  ).firstMatch(input.trim());
  if (match == null) return null;
  final amount =
      int.parse(match[1]!) * 100 + int.parse((match[2] ?? '').padRight(2, '0'));
  return amount > 0 && amount <= maximumPaise ? amount : null;
}

typedef Category = ({String name, String emoji});
typedef Expense = ({
  int paise,
  String category,
  String? subcategory,
  String mode,
  String note,
  String day,
});
typedef Reminder = ({int minute, bool enabled});

class Ledger {
  Ledger({
    required this.categories,
    required this.subcategories,
    required this.modes,
    required this.expenses,
    required this.reminders,
  });

  factory Ledger.empty() => Ledger(
    categories: [
      (name: 'Food', emoji: '🍜'),
      (name: 'Groceries', emoji: '🛒'),
      (name: 'Transport', emoji: '🚌'),
      (name: 'Bills', emoji: '🧾'),
      (name: 'Shopping', emoji: '🛍️'),
      (name: 'Other', emoji: '📦'),
    ],
    subcategories: {},
    modes: ['UPI', 'Credit Card', 'Debit Card', 'Food Card', 'Cash'],
    expenses: [],
    reminders: [
      (minute: 540, enabled: true),
      (minute: 840, enabled: true),
      (minute: 1260, enabled: true),
    ],
  );

  final List<Category> categories;
  final Map<String, List<Category>> subcategories;
  final List<String> modes;
  final List<Expense> expenses;
  final List<Reminder> reminders;

  Ledger copy() => Ledger(
    categories: [...categories],
    subcategories: {
      for (final entry in subcategories.entries) entry.key: [...entry.value],
    },
    modes: [...modes],
    expenses: [...expenses],
    reminders: [...reminders],
  );

  Map<String, Object> toJson() => {
    'version': 2,
    'categories': [
      for (final c in categories) {'name': c.name, 'emoji': c.emoji},
    ],
    'subcategories': {
      for (final entry in subcategories.entries)
        entry.key: [
          for (final c in entry.value) {'name': c.name, 'emoji': c.emoji},
        ],
    },
    'modes': modes,
    'expenses': [
      for (final e in expenses)
        {
          'paise': e.paise,
          'category': e.category,
          'subcategory': e.subcategory,
          'mode': e.mode,
          'note': e.note,
          'day': e.day,
        },
    ],
    'reminders': [
      for (final r in reminders) {'minute': r.minute, 'enabled': r.enabled},
    ],
  };

  factory Ledger.decode(String value) {
    final data = jsonDecode(value);
    if (data is! Map<String, dynamic> || ![1, 2].contains(data['version'])) {
      throw const FormatException('Choose a supported expense tracker backup.');
    }
    try {
      List<Category> readCategories(Object? raw) => (raw as List)
          .map((c) => (name: c['name'] as String, emoji: c['emoji'] as String))
          .toList();
      final categories = readCategories(data['categories']);
      final subcategories = <String, List<Category>>{
        if (data['version'] == 2)
          for (final entry
              in (data['subcategories'] as Map<String, dynamic>).entries)
            entry.key: readCategories(entry.value),
      };
      final modes = (data['modes'] as List).cast<String>().toList();
      final expenses = (data['expenses'] as List)
          .map(
            (e) => (
              paise: e['paise'] as int,
              category: e['category'] as String,
              subcategory: data['version'] == 1
                  ? null
                  : e['subcategory'] as String?,
              mode: e['mode'] as String,
              note: e['note'] as String,
              day: e['day'] as String,
            ),
          )
          .toList();
      final reminders = (data['reminders'] as List)
          .map(
            (r) => (minute: r['minute'] as int, enabled: r['enabled'] as bool),
          )
          .toList();
      final names = categories.map((c) => c.name).toSet();
      bool validLabels(Iterable<String> labels) =>
          labels.isNotEmpty &&
          labels.every(
            (label) =>
                label.isNotEmpty &&
                label.trim() == label &&
                label.characters.length <= 40,
          ) &&
          labels.map((label) => label.toLowerCase()).toSet().length ==
              labels.length;
      bool validCategories(List<Category> values) =>
          validLabels(values.map((c) => c.name)) &&
          values.every(
            (c) => c.emoji.trim().isNotEmpty && c.emoji.characters.length == 1,
          );
      if (!validCategories(categories) ||
          !validLabels(modes) ||
          subcategories.entries.any(
            (entry) =>
                !names.contains(entry.key) || !validCategories(entry.value),
          ) ||
          reminders.length > reminderLimit ||
          reminders.map((r) => r.minute).toSet().length != reminders.length ||
          reminders.any((r) => r.minute < 0 || r.minute >= 1440) ||
          expenses.any((e) {
            final date = DateTime.tryParse(e.day);
            return date == null ||
                date.year < 1900 ||
                date.year > 9999 ||
                dayKey(date) != e.day ||
                e.paise < 1 ||
                e.paise > maximumPaise ||
                !names.contains(e.category) ||
                (e.subcategory != null &&
                    !(subcategories[e.category]?.any(
                          (c) => c.name == e.subcategory,
                        ) ??
                        false)) ||
                !modes.contains(e.mode) ||
                e.note.characters.length > 500;
          })) {
        throw const FormatException();
      }
      reminders.sort((a, b) => a.minute.compareTo(b.minute));
      return Ledger(
        categories: categories,
        subcategories: subcategories,
        modes: modes,
        expenses: expenses,
        reminders: reminders,
      );
    } catch (_) {
      throw const FormatException(
        'This backup contains invalid expense tracker data.',
      );
    }
  }

  Map<String?, int> totalsFor(String month, {String? primary}) {
    final totals = <String?, int>{};
    for (final expense in expenses.where((e) => e.day.startsWith('$month-'))) {
      if (primary != null && expense.category != primary) continue;
      totals.update(
        primary == null ? expense.category : expense.subcategory,
        (amount) => amount + expense.paise,
        ifAbsent: () => expense.paise,
      );
    }
    return totals;
  }

  String csv() {
    String cell(String value) {
      final safe = RegExp(r'^\s*[=+@-]|^[\t\r\n]').hasMatch(value)
          ? "'$value"
          : value;
      return '"${safe.replaceAll('"', '""')}"';
    }

    return [
      'Date,Amount (INR),Primary category,Secondary category,Payment mode,Notes',
      for (final e in expenses)
        [
          e.day,
          (e.paise / 100).toStringAsFixed(2),
          cell(e.category),
          cell(e.subcategory ?? ''),
          cell(e.mode),
          cell(e.note),
        ].join(','),
    ].join('\r\n');
  }
}
