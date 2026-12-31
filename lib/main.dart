import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ledger.dart';
import 'reminders.dart';

void main() => runApp(const ExpenseTracker());

const background = Color(0xff191918);
const surface = Color(0xff242423);
const line = Color(0xff353533);
const accent = Color(0xffbbd8a4);
const muted = Color(0xffaaa9a2);
const primaryColors = {
  'Sage': accent,
  'Sky': Color(0xffa9cdf5),
  'Lavender': Color(0xffcdb8f4),
  'Rose': Color(0xffeeb5c0),
  'Amber': Color(0xffedc68a),
  'Slate': Color(0xffd4d4d8),
};

class ExpenseTracker extends StatefulWidget {
  const ExpenseTracker({super.key});

  @override
  State<ExpenseTracker> createState() => _ExpenseTrackerState();
}

class _ExpenseTrackerState extends State<ExpenseTracker> {
  Color _primary = accent;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Expense Tracker',
    debugShowCheckedModeBanner: false,
    themeAnimationDuration: Duration.zero,
    theme: ThemeData(
      brightness: Brightness.dark,
      colorScheme: ColorScheme.dark(
        primary: _primary,
        onPrimary: background,
        secondary: _primary,
        onSecondary: background,
        secondaryContainer: Color.alphaBlend(
          _primary.withValues(alpha: 0.23),
          surface,
        ),
        onSecondaryContainer: _primary,
        surface: surface,
        outline: line,
      ),
      scaffoldBackgroundColor: background,
      appBarTheme: const AppBarTheme(backgroundColor: background),
      dividerColor: line,
      inputDecorationTheme: const InputDecorationTheme(
        filled: true,
        fillColor: surface,
        border: OutlineInputBorder(borderSide: BorderSide(color: line)),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surface,
        indicatorColor: Color.alphaBlend(
          _primary.withValues(alpha: 0.23),
          surface,
        ),
      ),
    ),
    home: TrackerHome(
      onPrimaryChanged: (color) {
        if (color != _primary) setState(() => _primary = color);
      },
    ),
  );
}

class TrackerHome extends StatefulWidget {
  const TrackerHome({super.key, required this.onPrimaryChanged});
  final ValueChanged<Color> onPrimaryChanged;

  @override
  State<TrackerHome> createState() => _TrackerHomeState();
}

class _TrackerHomeState extends State<TrackerHome> with WidgetsBindingObserver {
  final _preferences = SharedPreferencesAsync();
  final _reminders = ReminderService();
  Ledger? _ledger;
  String? _loadError;
  ReminderStatus? _reminderStatus;
  bool _busy = false;
  Future<void>? _reminderSync;
  int _tab = 0;
  DateTime _month = DateTime.now();
  bool _showPie = false;
  String? _insightPrimary;

  Ledger get ledger => _ledger!;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _ledger != null &&
        !_busy &&
        _reminderSync == null) {
      _syncReminders();
    }
  }

  Future<void> _load() async {
    setState(() => _loadError = null);
    try {
      final stored = await _preferences.getString('expense_ledger');
      final color = await _preferences.getString('primary_color');
      final loaded = stored == null ? Ledger.empty() : Ledger.decode(stored);
      if (!mounted) return;
      setState(() => _ledger = loaded);
      widget.onPrimaryChanged(primaryColors[color] ?? accent);
      await _syncReminders();
    } catch (_) {
      if (mounted) {
        setState(() => _loadError = 'Could not open your local data.');
      }
    }
  }

  Future<void> _choosePrimary() async {
    final current = Theme.of(context).colorScheme.primary;
    final selected = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Primary color'),
        children: [
          for (final entry in primaryColors.entries)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, entry.key),
              child: Row(
                children: [
                  Icon(Icons.circle, color: entry.value),
                  const SizedBox(width: 12),
                  Expanded(child: Text(entry.key)),
                  if (entry.value == current) const Icon(Icons.check),
                ],
              ),
            ),
        ],
      ),
    );
    if (selected == null || !mounted) return;
    try {
      await _preferences.setString('primary_color', selected);
      if (mounted) widget.onPrimaryChanged(primaryColors[selected]!);
    } catch (_) {
      _message('Could not save your primary color.');
    }
  }

  Future<void> _syncReminders({
    bool request = false,
    bool requestExact = false,
  }) async {
    final previous = _reminderSync ?? Future<void>.value();
    final pending = previous.then(
      (_) => _applyReminders(request: request, requestExact: requestExact),
    );
    _reminderSync = pending;
    await pending;
    if (identical(_reminderSync, pending)) {
      _reminderSync = null;
      if (mounted) setState(() {});
    }
  }

  Future<void> _applyReminders({
    required bool request,
    required bool requestExact,
  }) async {
    try {
      final status = await _reminders.sync(
        ledger.reminders,
        request: request,
        requestExact: requestExact,
      );
      if (mounted) setState(() => _reminderStatus = status);
    } catch (_) {
      if (mounted) setState(() => _reminderStatus = ReminderStatus.failed);
    }
  }

  Future<void> _openNotificationSettings() async {
    try {
      await _reminders.openNotificationSettings();
    } catch (_) {
      _message('Open your device settings to manage notifications.');
    }
  }

  Future<void> _testNotification() async {
    try {
      _message(
        await _reminders.sendTest()
            ? 'Test notification sent.'
            : 'Enable notifications in your device settings.',
      );
    } catch (_) {
      _message('Could not send a test notification.');
    }
  }

  void _message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _save(Ledger next, {bool remindersChanged = false}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _preferences.setString('expense_ledger', jsonEncode(next.toJson()));
      if (!mounted) return;
      setState(() => _ledger = next);
      if (remindersChanged) await _syncReminders();
    } catch (_) {
      _message('Could not save changes. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm(String title, String body, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _editExpense([int? index]) async {
    final result = await showModalBottomSheet<Expense>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => ExpenseEditor(
        ledger: ledger,
        expense: index == null ? null : ledger.expenses[index],
      ),
    );
    if (!mounted || result == null) return;
    final next = ledger.copy();
    if (index == null) {
      next.expenses.add(result);
    } else {
      next.expenses[index] = result;
    }
    await _save(next);
  }

  Future<void> _expenseActions(int index) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Edit expense'),
              onTap: () => Navigator.pop(context, 'edit'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('Delete expense'),
              onTap: () => Navigator.pop(context, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'edit') {
      await _editExpense(index);
    } else if (await _confirm(
          'Delete expense?',
          'This entry will be removed from your log and insights.',
          'Delete',
        ) &&
        mounted) {
      await _save(ledger.copy()..expenses.removeAt(index));
    }
  }

  Future<void> _editLabel({
    required bool category,
    int? index,
    String? parent,
  }) async {
    final labels = parent == null
        ? ledger.categories
        : ledger.subcategories[parent] ?? [];
    final names = category ? labels.map((c) => c.name).toList() : ledger.modes;
    final label = await showDialog<Category>(
      context: context,
      builder: (_) => LabelEditor(
        category: category,
        labelType: !category
            ? 'payment mode'
            : parent == null
            ? 'primary category'
            : 'secondary category',
        name: index == null ? '' : names[index],
        emoji: category && index != null ? labels[index].emoji : '',
        usedNames: [
          for (var i = 0; i < names.length; i++)
            if (i != index) names[i],
        ],
      ),
    );
    if (!mounted || label == null) return;
    final next = ledger.copy();
    final nextLabels = parent == null
        ? next.categories
        : next.subcategories.putIfAbsent(parent, () => []);
    if (index == null) {
      if (category) {
        nextLabels.add(label);
      } else {
        next.modes.add(label.name);
      }
    } else {
      final previous = names[index];
      if (category) {
        nextLabels[index] = label;
        final children = parent == null
            ? next.subcategories.remove(previous)
            : null;
        if (children != null) {
          next.subcategories[label.name] = children;
        }
      } else {
        next.modes[index] = label.name;
      }
      for (var i = 0; i < next.expenses.length; i++) {
        final e = next.expenses[i];
        next.expenses[i] = (
          paise: e.paise,
          day: e.day,
          note: e.note,
          category: category && parent == null && e.category == previous
              ? label.name
              : e.category,
          subcategory:
              parent != null &&
                  e.category == parent &&
                  e.subcategory == previous
              ? label.name
              : e.subcategory,
          mode: !category && e.mode == previous ? label.name : e.mode,
        );
      }
    }
    await _save(next);
  }

  Future<void> _pickReminder([int? index]) async {
    final original = index == null ? null : ledger.reminders[index];
    final picked = await showTimePicker(
      context: context,
      initialTime: original == null ? TimeOfDay.now() : _time(original.minute),
    );
    if (!mounted || picked == null) return;
    final minute = picked.hour * 60 + picked.minute;
    if (ledger.reminders.indexWhere((r) => r.minute == minute)
        case final int found when found != -1 && found != index) {
      _message('A reminder already uses that time.');
      return;
    }
    final next = ledger.copy();
    final reminder = (minute: minute, enabled: original?.enabled ?? true);
    if (index == null) {
      next.reminders.add(reminder);
    } else {
      next.reminders[index] = reminder;
    }
    next.reminders.sort((a, b) => a.minute.compareTo(b.minute));
    await _save(next, remindersChanged: true);
  }

  TimeOfDay _time(int minute) =>
      TimeOfDay(hour: minute ~/ 60, minute: minute % 60);

  Future<void> _export({required bool csv}) async {
    final content = csv
        ? ledger.csv()
        : const JsonEncoder.withIndent('  ').convert(ledger.toJson());
    final extension = csv ? 'csv' : 'json';
    try {
      final path = await FilePicker.platform.saveFile(
        fileName: 'expenses-${dayKey(DateTime.now())}.$extension',
        bytes: Uint8List.fromList(utf8.encode(content)),
      );
      if (path != null) _message('Export saved.');
    } catch (_) {
      _message('Could not export the file.');
    }
  }

  Future<void> _import() async {
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (picked == null || !mounted) return;
      final file = picked.files.single;
      if (file.path == null) {
        throw const FormatException('Could not open the selected file.');
      }
      final backup = Ledger.decode(await File(file.path!).readAsString());
      if (!mounted) return;
      final confirmed = await _confirm(
        'Restore backup?',
        'This file contains ${backup.expenses.length} expenses, ${backup.categories.length} categories, '
            '${backup.modes.length} payment modes, and ${backup.reminders.length} reminders. '
            'Restoring replaces the data on this device.',
        'Restore',
      );
      if (confirmed && mounted) await _save(backup, remindersChanged: true);
    } on FormatException catch (error) {
      _message(error.message);
    } catch (_) {
      _message('Could not read the selected backup.');
    }
  }

  Widget _page(List<Widget> children) => ListView(
    key: ValueKey(_tab),
    padding: EdgeInsets.fromLTRB(20, 14, 20, _tab == 0 ? 100 : 24),
    children: [
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ),
    ],
  );

  Widget _heading(String title) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 8),
    child: Text(
      title,
      style: const TextStyle(color: muted, fontWeight: FontWeight.w600),
    ),
  );

  Widget _panel(List<Widget> children) => DecoratedBox(
    decoration: BoxDecoration(
      color: surface,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: line),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );

  Widget _empty(IconData icon, String title, String detail) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 42, horizontal: 20),
    child: Column(
      children: [
        Icon(icon, size: 28, color: muted),
        const SizedBox(height: 12),
        Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 5),
        Text(
          detail,
          textAlign: TextAlign.center,
          style: const TextStyle(color: muted),
        ),
      ],
    ),
  );

  Widget _log() {
    final ordered = ledger.expenses.asMap().entries.toList()
      ..sort((a, b) {
        final date = b.value.day.compareTo(a.value.day);
        return date == 0 ? b.key.compareTo(a.key) : date;
      });
    final groups = <String, List<MapEntry<int, Expense>>>{};
    for (final item in ordered) {
      groups.putIfAbsent(item.value.day, () => []).add(item);
    }
    final now = DateTime.now();
    final today = ledger.expenses
        .where((e) => e.day == dayKey(now))
        .fold(0, (sum, e) => sum + e.paise);
    return _page([
      _panel([
        Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Spent today', style: TextStyle(color: muted)),
              const SizedBox(height: 6),
              Text(
                money(today),
                style: const TextStyle(
                  fontSize: 33,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ]),
      if (_reminderStatus == ReminderStatus.blocked) ...[
        const SizedBox(height: 12),
        _panel([
          ListTile(
            leading: const Icon(Icons.notifications_none_outlined),
            title: const Text('Daily reminders are off'),
            trailing: TextButton(
              onPressed: _reminderSync == null
                  ? () {
                      setState(() => _tab = 2);
                      _syncReminders(request: true);
                    }
                  : null,
              child: const Text('Set up'),
            ),
          ),
        ]),
      ],
      if (groups.isEmpty)
        _empty(
          Icons.receipt_long_outlined,
          'Your log is empty',
          'Add an expense to start tracking your spending.',
        ),
      for (final group in groups.entries) ...[
        _heading(DateFormat.yMMMMd().format(DateTime.parse(group.key))),
        _panel([
          for (final (index, item) in group.value.indexed) ...[
            if (index > 0)
              const Divider(height: 1, thickness: 1, indent: 16, endIndent: 16),
            ListTile(
              leading: Text(
                ledger.categories
                    .firstWhere((c) => c.name == item.value.category)
                    .emoji,
                style: const TextStyle(fontSize: 21),
              ),
              title: Text(
                item.value.note.isEmpty
                    ? (item.value.subcategory ?? item.value.category)
                    : item.value.note,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                [
                  if (item.value.note.isNotEmpty ||
                      item.value.subcategory != null)
                    item.value.category,
                  if (item.value.note.isNotEmpty &&
                      item.value.subcategory != null)
                    item.value.subcategory!,
                  item.value.mode,
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: Text(money(item.value.paise)),
              onTap: _busy ? null : () => _expenseActions(item.key),
            ),
          ],
        ]),
      ],
    ]);
  }

  Widget _insights() {
    final selected = ledger.categories.any((c) => c.name == _insightPrimary)
        ? _insightPrimary
        : null;
    final categories = selected == null
        ? ledger.categories
        : ledger.subcategories[selected] ?? [];
    final totals = ledger.totalsFor(
      DateFormat('yyyy-MM').format(_month),
      primary: selected,
    );
    final sorted = totals.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final total = totals.values.fold(0, (sum, amount) => sum + amount);
    final primary = HSLColor.fromColor(Theme.of(context).colorScheme.primary);
    final colors = [
      for (final entry in sorted)
        primary
            .withHue(
              (primary.hue +
                      categories.indexWhere((c) => c.name == entry.key) *
                          137.508) %
                  360,
            )
            .withSaturation(0.56)
            .withLightness(0.68)
            .toColor(),
    ];
    void move(int offset) =>
        setState(() => _month = DateTime(_month.year, _month.month + offset));
    final now = DateTime.now();
    return _page([
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          IconButton(
            tooltip: 'Previous month',
            onPressed: () => move(-1),
            icon: const Icon(Icons.chevron_left),
          ),
          Expanded(
            child: Text(
              DateFormat.yMMMM().format(_month),
              textAlign: TextAlign.center,
            ),
          ),
          IconButton(
            tooltip: 'Next month',
            onPressed: _month.year == now.year && _month.month == now.month
                ? null
                : () => move(1),
            icon: const Icon(Icons.chevron_right),
          ),
        ],
      ),
      const SizedBox(height: 12),
      _panel([
        Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Total spent', style: TextStyle(color: muted)),
              const SizedBox(height: 6),
              Text(
                money(total),
                style: const TextStyle(
                  fontSize: 33,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ]),
      _heading(
        selected == null ? 'By primary category' : 'By secondary category',
      ),
      DropdownButtonFormField<String>(
        key: ValueKey(selected),
        initialValue: selected,
        hint: const Text('All primary categories'),
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Primary category filter'),
        items: [
          const DropdownMenuItem<String>(child: Text('All primary categories')),
          for (final c in ledger.categories)
            DropdownMenuItem(
              value: c.name,
              child: Text(
                '${c.emoji}  ${c.name}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: (value) => setState(() => _insightPrimary = value),
      ),
      const SizedBox(height: 12),
      Align(
        alignment: Alignment.centerLeft,
        child: SegmentedButton<bool>(
          segments: const [
            ButtonSegment(
              value: false,
              label: Text('List'),
              icon: Icon(Icons.view_list_outlined),
            ),
            ButtonSegment(
              value: true,
              label: Text('Pie chart'),
              icon: Icon(Icons.pie_chart_outline),
            ),
          ],
          selected: {_showPie},
          onSelectionChanged: (selection) =>
              setState(() => _showPie = selection.single),
        ),
      ),
      const SizedBox(height: 12),
      if (sorted.isEmpty)
        _empty(
          Icons.bar_chart_outlined,
          'No expenses this month',
          'Category totals appear when you record an expense for this month.',
        ),
      if (sorted.isNotEmpty)
        _panel([
          if (_showPie)
            Padding(
              padding: const EdgeInsets.all(20),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 220),
                  child: AspectRatio(
                    aspectRatio: 1,
                    child: CustomPaint(
                      painter: MonthlyPiePainter([
                        for (final entry in sorted) entry.value / total,
                      ], colors),
                    ),
                  ),
                ),
              ),
            ),
          for (final (index, entry) in sorted.indexed)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
              child: Column(
                children: [
                  Row(
                    children: [
                      if (_showPie) ...[
                        Icon(Icons.circle, size: 12, color: colors[index]),
                        const SizedBox(width: 8),
                      ],
                      Expanded(
                        child: Text(
                          entry.key == null
                              ? 'No secondary category'
                              : '${categories.firstWhere((c) => c.name == entry.key).emoji}  ${entry.key}',
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${money(entry.value)}  ·  ${(entry.value * 100 / total).toStringAsFixed(0)}%',
                      ),
                    ],
                  ),
                  if (!_showPie) ...[
                    const SizedBox(height: 8),
                    LinearProgressIndicator(
                      value: entry.value / total,
                      backgroundColor: line,
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ],
                ],
              ),
            ),
        ]),
    ]);
  }

  Widget _settings() => _page([
    _heading('Daily reminders'),
    _panel([
      if (_reminderStatus == ReminderStatus.blocked) ...[
        ListTile(
          title: const Text('Allow notifications to receive reminders'),
          trailing: TextButton(
            onPressed: _busy || _reminderSync != null
                ? null
                : () => _syncReminders(request: true),
            child: const Text('Allow'),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.open_in_new),
          title: const Text('Device notification settings'),
          onTap: _openNotificationSettings,
        ),
      ],
      if (_reminderStatus == ReminderStatus.failed)
        ListTile(
          title: const Text('Could not schedule reminders'),
          trailing: TextButton(
            onPressed: _reminderSync != null ? null : () => _syncReminders(),
            child: const Text('Retry'),
          ),
        ),
      if (_reminderStatus == ReminderStatus.approximate)
        ListTile(
          leading: const Icon(Icons.schedule_outlined),
          title: const Text('Enable precise timing'),
          subtitle: const Text(
            'Android can delay reminders without Alarms & reminders access.',
          ),
          onTap: _busy || _reminderSync != null
              ? null
              : () => _syncReminders(requestExact: true),
        ),
      if (_reminderStatus == ReminderStatus.scheduled ||
          _reminderStatus == ReminderStatus.approximate)
        ListTile(
          leading: const Icon(Icons.notifications_active_outlined),
          title: const Text('Send test notification'),
          onTap: _testNotification,
        ),
      for (final (index, reminder) in ledger.reminders.indexed)
        ListTile(
          leading: IconButton(
            tooltip: 'Remove reminder',
            icon: const Icon(Icons.remove_circle_outline),
            onPressed: _busy
                ? null
                : () => _save(
                    ledger.copy()..reminders.removeAt(index),
                    remindersChanged: true,
                  ),
          ),
          title: Text(_time(reminder.minute).format(context)),
          onTap: _busy ? null : () => _pickReminder(index),
          trailing: Switch(
            value: reminder.enabled,
            onChanged: _busy
                ? null
                : (enabled) {
                    final next = ledger.copy();
                    next.reminders[index] = (
                      minute: reminder.minute,
                      enabled: enabled,
                    );
                    _save(next, remindersChanged: true);
                  },
          ),
        ),
      ListTile(
        leading: const Icon(Icons.add),
        title: const Text('Add reminder'),
        onTap: _busy || ledger.reminders.length >= reminderLimit
            ? null
            : () => _pickReminder(),
      ),
    ]),
    _heading('Appearance'),
    _panel([
      ListTile(
        leading: Icon(
          Icons.circle,
          color: Theme.of(context).colorScheme.primary,
        ),
        title: const Text('Primary color'),
        subtitle: Text(
          primaryColors.entries
              .firstWhere(
                (entry) => entry.value == Theme.of(context).colorScheme.primary,
                orElse: () => primaryColors.entries.first,
              )
              .key,
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: _choosePrimary,
      ),
    ]),
    _heading('Primary and secondary categories'),
    _panel([
      for (final (index, category) in ledger.categories.indexed)
        ExpansionTile(
          key: ValueKey(category.name),
          leading: Text(category.emoji, style: const TextStyle(fontSize: 20)),
          title: Text(category.name),
          childrenPadding: const EdgeInsets.only(left: 20),
          children: [
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Edit primary category'),
              onTap: _busy
                  ? null
                  : () => _editLabel(category: true, index: index),
            ),
            for (final (subIndex, child)
                in (ledger.subcategories[category.name] ?? const <Category>[])
                    .indexed)
              ListTile(
                leading: Text(
                  child.emoji,
                  style: const TextStyle(fontSize: 20),
                ),
                title: Text(child.name),
                trailing: const Icon(Icons.edit_outlined, size: 18),
                onTap: _busy
                    ? null
                    : () => _editLabel(
                        category: true,
                        index: subIndex,
                        parent: category.name,
                      ),
              ),
            ListTile(
              leading: const Icon(Icons.add),
              title: const Text('Add secondary category'),
              onTap: _busy
                  ? null
                  : () => _editLabel(category: true, parent: category.name),
            ),
          ],
        ),
      ListTile(
        leading: const Icon(Icons.add),
        title: const Text('Add primary category'),
        onTap: _busy ? null : () => _editLabel(category: true),
      ),
    ]),
    _heading('Payment modes'),
    _panel([
      for (final (index, mode) in ledger.modes.indexed)
        ListTile(
          leading: const Icon(Icons.payments_outlined),
          title: Text(mode),
          trailing: const Icon(Icons.edit_outlined, size: 18),
          onTap: _busy ? null : () => _editLabel(category: false, index: index),
        ),
      ListTile(
        leading: const Icon(Icons.add),
        title: const Text('Add payment mode'),
        onTap: _busy ? null : () => _editLabel(category: false),
      ),
    ]),
    _heading('Data'),
    _panel([
      ListTile(
        leading: const Icon(Icons.file_download_outlined),
        title: const Text('Export backup'),
        subtitle: const Text(
          'Expenses, categories, payment modes, and reminders',
        ),
        onTap: _busy ? null : () => _export(csv: false),
      ),
      ListTile(
        leading: const Icon(Icons.table_chart_outlined),
        title: const Text('Export CSV'),
        onTap: _busy ? null : () => _export(csv: true),
      ),
      ListTile(
        leading: const Icon(Icons.file_upload_outlined),
        title: const Text('Restore backup'),
        onTap: _busy ? null : _import,
      ),
    ]),
  ]);

  @override
  Widget build(BuildContext context) {
    if (_ledger == null) {
      return Scaffold(
        body: Center(
          child: _loadError == null
              ? const CircularProgressIndicator()
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_loadError!),
                    TextButton(onPressed: _load, child: const Text('Retry')),
                  ],
                ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(
          ['Expenses', 'Insights', 'Settings'][_tab],
          style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w700),
        ),
        titleSpacing: 20,
      ),
      body: [_log, _insights, _settings][_tab](),
      floatingActionButton: _tab == 0
          ? FloatingActionButton.extended(
              onPressed: _busy ? null : () => _editExpense(),
              backgroundColor: Theme.of(context).colorScheme.primary,
              foregroundColor: Theme.of(context).colorScheme.onPrimary,
              icon: const Icon(Icons.add),
              label: const Text('Add expense'),
            )
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (index) => setState(() => _tab = index),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            label: 'Expenses',
          ),
          NavigationDestination(
            icon: Icon(Icons.bar_chart_outlined),
            label: 'Insights',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            label: 'Settings',
          ),
        ],
      ),
    );
  }
}

class MonthlyPiePainter extends CustomPainter {
  const MonthlyPiePainter(this.shares, this.colors);

  final List<double> shares;
  final List<Color> colors;

  @override
  void paint(Canvas canvas, Size size) {
    final circle = Rect.fromCircle(
      center: size.center(Offset.zero),
      radius: math.min(size.width, size.height) / 2,
    );
    final paint = Paint();
    var start = -math.pi / 2;
    for (final (index, share) in shares.indexed) {
      final sweep = share * 2 * math.pi;
      canvas.drawArc(circle, start, sweep, true, paint..color = colors[index]);
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(MonthlyPiePainter oldDelegate) =>
      oldDelegate.shares != shares || oldDelegate.colors != colors;
}

class ExpenseEditor extends StatefulWidget {
  const ExpenseEditor({super.key, required this.ledger, this.expense});
  final Ledger ledger;
  final Expense? expense;

  @override
  State<ExpenseEditor> createState() => _ExpenseEditorState();
}

class _ExpenseEditorState extends State<ExpenseEditor> {
  final _form = GlobalKey<FormState>();
  late final _amount = TextEditingController(
    text: widget.expense == null
        ? ''
        : (widget.expense!.paise / 100).toStringAsFixed(2),
  );
  late final _note = TextEditingController(text: widget.expense?.note ?? '');
  late String? _category = widget.expense?.category;
  late String? _subcategory = widget.expense?.subcategory;
  late String _mode = widget.expense?.mode ?? widget.ledger.modes.first;
  late DateTime _date = widget.expense == null
      ? DateTime.now()
      : DateTime.parse(widget.expense!.day);

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: SafeArea(
        top: false,
        child: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.expense == null ? 'Add expense' : 'Edit expense',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _amount,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Amount',
                  prefixText: '₹ ',
                ),
                validator: (value) => parsePaise(value ?? '') == null
                    ? 'Enter a positive amount with up to two decimals.'
                    : null,
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _category,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Primary category',
                ),
                items: [
                  for (final c in widget.ledger.categories)
                    DropdownMenuItem(
                      value: c.name,
                      child: Text(
                        '${c.emoji}  ${c.name}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (value) => setState(() {
                  _category = value;
                  _subcategory = null;
                }),
                validator: (value) =>
                    value == null ? 'Choose a primary category.' : null,
              ),
              if (widget.ledger.subcategories[_category]
                  case final List<Category> children) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  key: ValueKey(_category),
                  initialValue: _subcategory,
                  hint: const Text('None'),
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Secondary category (optional)',
                  ),
                  items: [
                    const DropdownMenuItem<String>(child: Text('None')),
                    for (final c in children)
                      DropdownMenuItem(
                        value: c.name,
                        child: Text(
                          '${c.emoji}  ${c.name}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (value) => _subcategory = value,
                ),
              ],
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _mode,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Payment mode'),
                items: [
                  for (final mode in widget.ledger.modes)
                    DropdownMenuItem(
                      value: mode,
                      child: Text(mode, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (value) => _mode = value!,
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                icon: const Icon(Icons.calendar_today_outlined, size: 18),
                label: Text(DateFormat.yMMMMd().format(_date)),
                onPressed: () async {
                  final today = DateTime.now();
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: _date,
                    firstDate: DateTime(1900),
                    lastDate: _date.isAfter(today) ? _date : today,
                  );
                  if (mounted && picked != null) setState(() => _date = picked);
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _note,
                maxLength: 500,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Notes (optional)',
                ),
              ),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: () {
                  if (!_form.currentState!.validate()) return;
                  Navigator.pop(context, (
                    paise: parsePaise(_amount.text)!,
                    category: _category!,
                    subcategory: _subcategory,
                    mode: _mode,
                    note: _note.text.trim(),
                    day: dayKey(_date),
                  ));
                },
                child: const Text('Save expense'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class LabelEditor extends StatefulWidget {
  const LabelEditor({
    super.key,
    required this.category,
    required this.name,
    required this.emoji,
    required this.usedNames,
    this.labelType = 'category',
  });
  final bool category;
  final String name;
  final String emoji;
  final List<String> usedNames;
  final String labelType;

  @override
  State<LabelEditor> createState() => _LabelEditorState();
}

class _LabelEditorState extends State<LabelEditor> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.name);
  late final _emoji = TextEditingController(text: widget.emoji);

  @override
  void dispose() {
    _name.dispose();
    _emoji.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('${widget.name.isEmpty ? 'Add' : 'Edit'} ${widget.labelType}'),
    content: SingleChildScrollView(
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: _name,
              maxLength: 40,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Name'),
              validator: (_) {
                final name = _name.text.trim().toLowerCase();
                if (name.isEmpty) return 'Enter a name.';
                if (widget.usedNames.any(
                  (used) => used.toLowerCase() == name,
                )) {
                  return 'This name already exists.';
                }
                return null;
              },
            ),
            if (widget.category) ...[
              TextFormField(
                controller: _emoji,
                maxLength: 1,
                decoration: const InputDecoration(labelText: 'Emoji'),
                validator: (_) =>
                    _emoji.text.trim().characters.length != 1 ||
                        !RegExp(
                          r'[\p{Extended_Pictographic}\p{Regional_Indicator}\u20e3]',
                          unicode: true,
                        ).hasMatch(_emoji.text)
                    ? 'Choose one emoji.'
                    : null,
              ),
              Wrap(
                children: [
                  for (final emoji in [
                    '🍽️',
                    '☕',
                    '🏠',
                    '🎮',
                    '💊',
                    '🎁',
                    '✈️',
                    '📚',
                  ])
                    TextButton(
                      onPressed: () => _emoji.text = emoji,
                      child: Text(emoji),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          Navigator.pop(context, (
            name: _name.text.trim(),
            emoji: _emoji.text.trim(),
          ));
        },
        child: const Text('Save'),
      ),
    ],
  );
}
