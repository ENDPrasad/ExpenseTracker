import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'ledger.dart';

enum ReminderStatus { off, blocked, scheduled, approximate, failed }

class ReminderService {
  static const _channelId = 'daily_expenses';
  static const _testId = 1440;
  static const _settings = MethodChannel(
    'expense_tracker/notification_settings',
  );
  static const _details = NotificationDetails(
    android: AndroidNotificationDetails(
      _channelId,
      'Expense reminders',
      importance: Importance.high,
      priority: Priority.high,
    ),
    iOS: DarwinNotificationDetails(),
  );

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _initialized = false;
  String? _scheduleKey;

  AndroidFlutterLocalNotificationsPlugin? get _android => _plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();

  IOSFlutterLocalNotificationsPlugin? get _ios => _plugin
      .resolvePlatformSpecificImplementation<
        IOSFlutterLocalNotificationsPlugin
      >();

  Future<void> _initialize() async {
    if (_initialized) return;
    tzdata.initializeTimeZones();
    await _plugin.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings('ic_reminder'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
    );
    await _android?.createNotificationChannel(
      const AndroidNotificationChannel(
        _channelId,
        'Expense reminders',
        importance: Importance.high,
      ),
    );
    _initialized = true;
  }

  Future<bool> _canNotify() async {
    if (Platform.isAndroid) {
      if (await _android?.areNotificationsEnabled() != true) return false;
      final channels = await _android?.getNotificationChannels() ?? [];
      return !channels.any(
        (channel) =>
            channel.id == _channelId && channel.importance == Importance.none,
      );
    }
    return (await _ios?.checkPermissions())?.isAlertEnabled == true;
  }

  Future<void> openNotificationSettings() =>
      _settings.invokeMethod<void>('open');

  Future<bool> sendTest() async {
    await _initialize();
    if (!await _canNotify()) return false;
    await _plugin.show(
      _testId,
      'Test expense reminder',
      'Expense notifications are enabled.',
      _details,
    );
    return true;
  }

  Future<ReminderStatus> sync(
    List<Reminder> reminders, {
    bool request = false,
    bool requestExact = false,
  }) async {
    await _initialize();
    final active = reminders
        .where((r) => r.enabled)
        .map((r) => r.minute)
        .toSet();

    if (request && active.isNotEmpty && !await _canNotify()) {
      await _android?.requestNotificationsPermission();
      await _ios?.requestPermissions(alert: true, sound: true);
    }

    final allowed = active.isNotEmpty && await _canNotify();
    if (allowed && requestExact) await _android?.requestExactAlarmsPermission();
    final exact =
        allowed &&
        (!Platform.isAndroid ||
            await _android?.canScheduleExactNotifications() == true);
    final status = active.isEmpty
        ? ReminderStatus.off
        : !allowed
        ? ReminderStatus.blocked
        : exact
        ? ReminderStatus.scheduled
        : ReminderStatus.approximate;

    final zone = allowed
        ? tz.getLocation(await FlutterTimezone.getLocalTimezone())
        : null;
    final key = '${zone?.name}/$status/${active.join(',')}';
    if (key == _scheduleKey) return status;

    final pending = await _plugin.pendingNotificationRequests();
    for (final notification in pending) {
      if (notification.id < _testId &&
          (!allowed || !active.contains(notification.id))) {
        await _plugin.cancel(notification.id);
      }
    }

    if (zone != null) {
      for (final minute in active) {
        await _plugin.zonedSchedule(
          minute,
          'Log your expenses',
          'Take a moment to record what you spent.',
          nextReminder(tz.TZDateTime.now(zone), minute),
          _details,
          androidScheduleMode: exact
              ? AndroidScheduleMode.exactAllowWhileIdle
              : AndroidScheduleMode.inexactAllowWhileIdle,
          matchDateTimeComponents: DateTimeComponents.time,
        );
      }
    }
    _scheduleKey = key;
    return status;
  }
}

tz.TZDateTime nextReminder(tz.TZDateTime now, int minute) {
  final hour = minute ~/ 60;
  final minuteOfHour = minute % 60;
  final next = tz.TZDateTime(
    now.location,
    now.year,
    now.month,
    now.day,
    hour,
    minuteOfHour,
  );
  if (next.isAfter(now) && next.hour == hour && next.minute == minuteOfHour) {
    return next;
  }

  // A spring-forward day may not contain the requested local time.
  return tz.TZDateTime(
    now.location,
    now.year,
    now.month,
    now.day + 1,
    hour,
    minuteOfHour,
  );
}
