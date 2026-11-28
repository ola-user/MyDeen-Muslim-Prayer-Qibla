import 'dart:async' show Timer;
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

import '../screens/adhan_alarm_screen.dart';
import 'daily_verse_service.dart';

@pragma('vm:entry-point')
void onBackgroundNotificationResponse(NotificationResponse response) {
  if (response.actionId == 'dismiss_adhan' && response.id != null) {
    FlutterLocalNotificationsPlugin().cancel(id: response.id!);
  }
}

class _AlarmLifecycleObserver with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      NotificationService.checkRecentlyTriggeredAlarm();
    }
  }
}

class NotificationService {
  static final FlutterLocalNotificationsPlugin _notificationsPlugin =
      FlutterLocalNotificationsPlugin();

  static GlobalKey<NavigatorState>? navigatorKey;
  static bool _isAlarmScreenOpen = false;
  static bool _isScheduling = false;
  static bool _observerAttached = false;
  static Timer? _alarmWatchTimer;
  static List<dynamic>? _queuedMonthData;
  static const String _cachedMonthKey = 'cached_adhan_month_data';
  static const String _scheduledRegistryKey = 'scheduled_adhan_registry_v1';

  static NotificationDetails _buildAdhanNotificationDetails({
    required bool isFullScreen,
  }) {
    return NotificationDetails(
      android: AndroidNotificationDetails(
        'adhan_alarm_channel_v4',
        'Adhan Prayer Alarms',
        channelDescription: 'Full-volume Adhan call to prayer alarms',
        importance: Importance.max,
        priority: Priority.max,
        category: AndroidNotificationCategory.alarm,
        visibility: NotificationVisibility.public,
        playSound: true,
        sound: const RawResourceAndroidNotificationSound('adhan'),
        audioAttributesUsage: AudioAttributesUsage.alarm,
        fullScreenIntent: isFullScreen,
        ongoing: true,
        autoCancel: false,
        enableVibration: true,
        actions: const <AndroidNotificationAction>[
          AndroidNotificationAction(
            'dismiss_adhan',
            'Stop Adhan & Dismiss',
            cancelNotification: true,
            showsUserInterface: true,
          ),
        ],
      ),
    );
  }

  static Future<void> stopAdhan(int alarmId) async {
    await _notificationsPlugin.cancel(id: alarmId);
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_scheduledRegistryKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final Map<String, dynamic> map = jsonDecode(raw);
        if (map.remove(alarmId.toString()) != null) {
          await prefs.setString(_scheduledRegistryKey, jsonEncode(map));
        }
      } catch (_) {}
    }
  }

  static Future<void> _recordScheduledAlarm({
    required int id,
    required String prayerName,
    required String prayerTime,
    required DateTime triggerTime,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    Map<String, dynamic> map = {};
    final raw = prefs.getString(_scheduledRegistryKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        map = Map<String, dynamic>.from(jsonDecode(raw));
      } catch (_) {}
    }
    map[id.toString()] = <String, dynamic>{
      'prayerName': prayerName,
      'prayerTime': prayerTime,
      'epochMs': triggerTime.millisecondsSinceEpoch,
    };
    await prefs.setString(_scheduledRegistryKey, jsonEncode(map));
    _startAlarmWatcher();
  }

  static void _startAlarmWatcher() {
    _alarmWatchTimer?.cancel();
    _alarmWatchTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      checkRecentlyTriggeredAlarm();
    });
  }

  static Future<void> checkRecentlyTriggeredAlarm() async {
    if (_isAlarmScreenOpen) return;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_scheduledRegistryKey);
    if (raw == null || raw.isEmpty) return;

    try {
      final Map<String, dynamic> map = Map<String, dynamic>.from(
        jsonDecode(raw),
      );
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      String? matchedKey;
      Map<String, dynamic>? matchedData;

      for (final entry in map.entries) {
        final item = Map<String, dynamic>.from(entry.value as Map);
        final epochMs = item['epochMs'] as int? ?? 0;
        final diffMs = nowMs - epochMs;
        if (diffMs >= 0 && diffMs <= 90000) {
          matchedKey = entry.key;
          matchedData = item;
          break;
        }
      }

      if (matchedKey != null && matchedData != null) {
        map.remove(matchedKey);
        await prefs.setString(_scheduledRegistryKey, jsonEncode(map));
        final alarmId = int.tryParse(matchedKey);
        openAdhanScreen(
          prayerName: matchedData['prayerName']?.toString() ?? 'Prayer',
          prayerTime: matchedData['prayerTime']?.toString() ?? '',
          alarmId: alarmId,
        );
      }
    } catch (_) {}
  }

  static void _applyTimezone([String? preferredTz]) {
    if (preferredTz != null && preferredTz.isNotEmpty) {
      try {
        tz.setLocalLocation(tz.getLocation(preferredTz));
        return;
      } catch (_) {}
    }
    final offsetMs = DateTime.now().timeZoneOffset.inMilliseconds;
    if (offsetMs == const Duration(hours: 1).inMilliseconds) {
      try {
        tz.setLocalLocation(tz.getLocation('Africa/Lagos'));
        return;
      } catch (_) {}
    }
    for (final loc in tz.timeZoneDatabase.locations.values) {
      if (loc.currentTimeZone.offset.inMilliseconds == offsetMs) {
        tz.setLocalLocation(loc);
        return;
      }
    }
  }

  static Future<void> init({GlobalKey<NavigatorState>? navKey}) async {
    navigatorKey = navKey;
    tz.initializeTimeZones();
    _applyTimezone();

    const AndroidInitializationSettings androidSettings =
        AndroidInitializationSettings('@mipmap/ic_launcher');
    const InitializationSettings initSettings = InitializationSettings(
      android: androidSettings,
    );

    await _notificationsPlugin.initialize(
      settings: initSettings,
      onDidReceiveNotificationResponse: _handleNotificationResponse,
      onDidReceiveBackgroundNotificationResponse:
          onBackgroundNotificationResponse,
    );

    if (!_observerAttached) {
      _observerAttached = true;
      WidgetsBinding.instance.addObserver(_AlarmLifecycleObserver());
    }
    _startAlarmWatcher();

    final launchDetails = await _notificationsPlugin
        .getNotificationAppLaunchDetails();
    if (launchDetails?.didNotificationLaunchApp ?? false) {
      final response = launchDetails?.notificationResponse;
      if (response != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _handleNotificationResponse(response);
        });
      }
    }

    await checkRecentlyTriggeredAlarm();

    // Re-arm cached prayer alarms and Daily Verse on app launch even if GPS is off
    await rescheduleFromCache();
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString(_cachedMonthKey) == null) {
      await scheduleDailyVerseNotifications(const <dynamic>[]);
    }
  }

  static void _handleNotificationResponse(NotificationResponse response) {
    final payload = response.payload ?? '';
    final parts = payload.split('|');
    final int? notificationId =
        response.id ?? (parts.length > 3 ? int.tryParse(parts[3]) : null);

    if (response.actionId == 'dismiss_adhan') {
      if (notificationId != null) {
        _notificationsPlugin.cancel(id: notificationId);
      }
      return;
    }
    if (payload.startsWith('adhan|')) {
      final prayerName = parts.length > 1 ? parts[1] : 'Prayer';
      final prayerTime = parts.length > 2 ? parts[2] : '';
      openAdhanScreen(
        prayerName: prayerName,
        prayerTime: prayerTime,
        alarmId: notificationId,
      );
    }
  }

  static void openAdhanScreen({
    required String prayerName,
    required String prayerTime,
    int? alarmId,
  }) {
    if (_isAlarmScreenOpen) return;
    _isAlarmScreenOpen = true;

    navigatorKey?.currentState
        ?.push(
          MaterialPageRoute(
            builder: (_) => AdhanAlarmScreen(
              prayerName: prayerName,
              prayerTime: prayerTime,
              alarmId: alarmId,
              onStopAdhan: () {
                if (alarmId != null) {
                  _notificationsPlugin.cancel(id: alarmId);
                }
              },
            ),
          ),
        )
        .whenComplete(() {
          _isAlarmScreenOpen = false;
        });
  }

  static Future<void> requestPermission() async {
    final androidImplementation = _notificationsPlugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (androidImplementation == null) return;

    final notifGranted =
        await androidImplementation.areNotificationsEnabled() ?? false;
    if (!notifGranted) {
      await androidImplementation.requestNotificationsPermission();
    }

    final exactGranted =
        await androidImplementation.canScheduleExactNotifications() ?? false;
    if (!exactGranted) {
      await androidImplementation.requestExactAlarmsPermission();
    }

    await androidImplementation.requestFullScreenIntentPermission();
  }

  // SCHEDULES THE NEXT 7 DAYS OF ALARMS FOR A PRAYER USING NATIVE ALARM ENGINE
  static Future<void> scheduleMonthlyPrayerAlarms(
    int baseId,
    String prayerName,
    List<dynamic> monthData,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final isPrayerEnabled = prefs.getBool('reminder_$prayerName') ?? true;

    await cancelMonthlyAlarms(baseId);
    if (!isPrayerEnabled) return;

    if (monthData.isNotEmpty) {
      final apiTz = monthData.first['meta']?['timezone']?.toString();
      _applyTimezone(apiTz);
    }

    final isFullScreen = prefs.getBool('adhan_full_screen') ?? true;
    final details = _buildAdhanNotificationDetails(isFullScreen: isFullScreen);
    final now = DateTime.now();
    final startIndex = (now.day - 1).clamp(0, monthData.length);
    final endIndex = (startIndex + 7).clamp(0, monthData.length);

    for (int i = startIndex; i < endIndex; i++) {
      final dayData = monthData[i];

      final rawTime = dayData['timings'][prayerName].toString().split(' ')[0];
      final timeParts = rawTime.split(':');
      final hour = int.parse(timeParts[0]);
      final minute = int.parse(timeParts[1]);

      final dateString = dayData['date']['gregorian']['date'];
      final dateParts = dateString.split('-');
      final day = int.parse(dateParts[0]);
      final month = int.parse(dateParts[1]);
      final year = int.parse(dateParts[2]);

      final alarmTime = DateTime(year, month, day, hour, minute);

      if (alarmTime.isAfter(now)) {
        final uniqueId = (baseId * 100) + day;
        final formatted12 = DateFormat('h:mm a').format(alarmTime);
        final tzScheduled = tz.TZDateTime(
          tz.local,
          year,
          month,
          day,
          hour,
          minute,
        );

        try {
          await _notificationsPlugin.zonedSchedule(
            id: uniqueId,
            title: 'Time for $prayerName Adhan',
            body: 'Hayya \'alas-Salah • $formatted12',
            scheduledDate: tzScheduled,
            notificationDetails: details,
            payload: 'adhan|$prayerName|$formatted12|$uniqueId',
            androidScheduleMode: AndroidScheduleMode.alarmClock,
          );
        } catch (_) {
          await _notificationsPlugin.zonedSchedule(
            id: uniqueId,
            title: 'Time for $prayerName Adhan',
            body: 'Hayya \'alas-Salah • $formatted12',
            scheduledDate: tzScheduled,
            notificationDetails: details,
            payload: 'adhan|$prayerName|$formatted12|$uniqueId',
            androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          );
        }

        await _recordScheduledAlarm(
          id: uniqueId,
          prayerName: prayerName,
          prayerTime: formatted12,
          triggerTime: alarmTime,
        );
      }
    }
  }

  static Future<void> cancelMonthlyAlarms(int baseId) async {
    for (int i = 1; i <= 31; i++) {
      await _notificationsPlugin.cancel(id: (baseId * 100) + i);
    }
  }

  // --- AUTO-SCHEDULE & CACHE FOR OFFLINE / LOCATION-OFF USE ---
  static Future<void> autoScheduleAllMonth(List<dynamic> monthData) async {
    if (monthData.isEmpty) return;
    if (_isScheduling) {
      _queuedMonthData = monthData;
      return;
    }
    _isScheduling = true;

    try {
      final prefs = await SharedPreferences.getInstance();
      try {
        await prefs.setString(_cachedMonthKey, jsonEncode(monthData));
      } catch (_) {}

      await requestPermission();
      await scheduleMonthlyPrayerAlarms(1, 'Fajr', monthData);
      await scheduleMonthlyPrayerAlarms(3, 'Dhuhr', monthData);
      await scheduleMonthlyPrayerAlarms(4, 'Asr', monthData);
      await scheduleMonthlyPrayerAlarms(5, 'Maghrib', monthData);
      await scheduleMonthlyPrayerAlarms(6, 'Isha', monthData);
      await scheduleDailyVerseNotifications(monthData);
    } finally {
      _isScheduling = false;
      final queued = _queuedMonthData;
      if (queued != null) {
        _queuedMonthData = null;
        await autoScheduleAllMonth(queued);
      }
    }
  }

  // --- RE-SCHEDULE FROM SAVED CACHE WHEN LOCATION/GPS IS OFF ---
  static Future<void> rescheduleFromCache() async {
    if (_isScheduling) return;
    _isScheduling = true;

    try {
      final prefs = await SharedPreferences.getInstance();
      final cachedJson = prefs.getString(_cachedMonthKey);
      if (cachedJson == null || cachedJson.isEmpty) {
        await scheduleDailyVerseNotifications(const <dynamic>[]);
        return;
      }

      final decoded = jsonDecode(cachedJson);
      if (decoded is List<dynamic> && decoded.isNotEmpty) {
        await scheduleMonthlyPrayerAlarms(1, 'Fajr', decoded);
        await scheduleMonthlyPrayerAlarms(3, 'Dhuhr', decoded);
        await scheduleMonthlyPrayerAlarms(4, 'Asr', decoded);
        await scheduleMonthlyPrayerAlarms(5, 'Maghrib', decoded);
        await scheduleMonthlyPrayerAlarms(6, 'Isha', decoded);
        await scheduleDailyVerseNotifications(decoded);
      }
    } catch (e) {
      debugPrint('Cached Adhan reschedule error: $e');
    } finally {
      _isScheduling = false;
    }
  }

  static Future<int> getScheduledAlarmCount() async {
    final pending = await _notificationsPlugin.pendingNotificationRequests();
    return pending.where((item) => item.id >= 100 && item.id <= 631).length;
  }

  static Future<int> getScheduledDailyVerseCount() async {
    final pending = await _notificationsPlugin.pendingNotificationRequests();
    return pending.where((item) => item.id >= 700 && item.id <= 731).length;
  }

  // --- DAILY VERSE NOTIFICATION (DEFAULT: 2 HOURS AFTER FAJR / SUBH) ---
  // timingMode: 'fajr_plus_2h' (default), 'dhuhr_minus_30m', or 'morning_8am'
  static Future<void> scheduleDailyVerseNotifications(
    List<dynamic> monthData,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final isEnabled = prefs.getBool('daily_verse_notif_enabled') ?? true;

    for (int i = 1; i <= 31; i++) {
      await _notificationsPlugin.cancel(id: 700 + i);
    }
    if (!isEnabled) return;

    if (monthData.isNotEmpty) {
      final apiTz = monthData.first['meta']?['timezone']?.toString();
      _applyTimezone(apiTz);
    }

    final timingMode =
        prefs.getString('daily_verse_timing_mode') ?? 'fajr_plus_2h';
    final now = DateTime.now();

    for (int offset = 0; offset < 2; offset++) {
      final targetDate = DateTime(now.year, now.month, now.day + offset);
      DateTime scheduledTime = DateTime(
        targetDate.year,
        targetDate.month,
        targetDate.day,
        8,
        0,
      );

      // Anchor to local Fajr or Dhuhr when monthly prayer data is available
      if (monthData.isNotEmpty) {
        final dayIdx = targetDate.month == now.month
            ? (targetDate.day - 1).clamp(0, monthData.length - 1)
            : (now.day - 1).clamp(0, monthData.length - 1);
        final timings = monthData[dayIdx]['timings'];
        if (timings != null) {
          if (timingMode == 'fajr_plus_2h' && timings?['Fajr'] != null) {
            final parts = timings['Fajr'].toString().split(' ')[0].split(':');
            scheduledTime = DateTime(
              targetDate.year,
              targetDate.month,
              targetDate.day,
              int.parse(parts[0]),
              int.parse(parts[1]),
            ).add(const Duration(hours: 2));
          } else if (timingMode == 'dhuhr_minus_30m' &&
              timings?['Dhuhr'] != null) {
            final parts = timings['Dhuhr'].toString().split(' ')[0].split(':');
            scheduledTime = DateTime(
              targetDate.year,
              targetDate.month,
              targetDate.day,
              int.parse(parts[0]),
              int.parse(parts[1]),
            ).subtract(const Duration(minutes: 30));
          }
        }
      }

      if (scheduledTime.isAfter(now)) {
        final verse = DailyVerseService.forDate(targetDate);
        final uniqueId = 700 + targetDate.day;
        final tzScheduled = tz.TZDateTime(
          tz.local,
          scheduledTime.year,
          scheduledTime.month,
          scheduledTime.day,
          scheduledTime.hour,
          scheduledTime.minute,
        );

        const details = AndroidNotificationDetails(
          'daily_verse_channel_v2',
          'Daily Quran Verse',
          channelDescription: 'Daily Quran ayah reflection reminder',
          importance: Importance.high,
          priority: Priority.high,
          visibility: NotificationVisibility.public,
        );

        try {
          await _notificationsPlugin.zonedSchedule(
            id: uniqueId,
            title: 'Daily Verse • ${verse.reference}',
            body: verse.translation,
            scheduledDate: tzScheduled,
            notificationDetails: const NotificationDetails(android: details),
            payload: 'daily_verse|${verse.reference}',
            androidScheduleMode: AndroidScheduleMode.alarmClock,
          );
        } catch (_) {
          await _notificationsPlugin.zonedSchedule(
            id: uniqueId,
            title: 'Daily Verse • ${verse.reference}',
            body: verse.translation,
            scheduledDate: tzScheduled,
            notificationDetails: const NotificationDetails(android: details),
            payload: 'daily_verse|${verse.reference}',
            androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          );
        }
      }
    }
  }

  // --- TEST ADHAN IN 10 SECONDS (USES NATIVE OS ALARM CHANNEL) ---
  static Future<void> scheduleTestAdhan() async {
    await requestPermission();
    _applyTimezone();
    final prefs = await SharedPreferences.getInstance();
    final isFullScreen = prefs.getBool('adhan_full_screen') ?? true;
    final details = _buildAdhanNotificationDetails(isFullScreen: isFullScreen);

    await _notificationsPlugin.cancel(id: 9999);

    final testTime = DateTime.now().add(const Duration(seconds: 10));
    final formatted12 = DateFormat('h:mm a').format(testTime);
    final tzTestTime = tz.TZDateTime.from(testTime, tz.local);

    try {
      await _notificationsPlugin.zonedSchedule(
        id: 9999,
        title: 'Test Adhan Alarm',
        body: 'Hayya \'alas-Salah • $formatted12',
        scheduledDate: tzTestTime,
        notificationDetails: details,
        payload: 'adhan|Test Prayer|$formatted12|9999',
        androidScheduleMode: AndroidScheduleMode.alarmClock,
      );
    } catch (_) {
      await _notificationsPlugin.zonedSchedule(
        id: 9999,
        title: 'Test Adhan Alarm',
        body: 'Hayya \'alas-Salah • $formatted12',
        scheduledDate: tzTestTime,
        notificationDetails: details,
        payload: 'adhan|Test Prayer|$formatted12|9999',
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
    }

    await _recordScheduledAlarm(
      id: 9999,
      prayerName: 'Test Prayer',
      prayerTime: formatted12,
      triggerTime: testTime,
    );
  }

  static Future<void> scheduleTestDailyVerse() async {
    await requestPermission();
    _applyTimezone();
    final verse = DailyVerseService.forDate(DateTime.now());
    final tzTestTime = tz.TZDateTime.from(
      DateTime.now().add(const Duration(seconds: 5)),
      tz.local,
    );

    const details = AndroidNotificationDetails(
      'daily_verse_channel_v2',
      'Daily Quran Verse',
      channelDescription: 'Daily Quran ayah reflection reminder',
      importance: Importance.high,
      priority: Priority.high,
      visibility: NotificationVisibility.public,
    );

    try {
      await _notificationsPlugin.zonedSchedule(
        id: 9998,
        title: 'Daily Verse • ${verse.reference}',
        body: verse.translation,
        scheduledDate: tzTestTime,
        notificationDetails: const NotificationDetails(android: details),
        payload: 'daily_verse|${verse.reference}',
        androidScheduleMode: AndroidScheduleMode.alarmClock,
      );
    } catch (_) {
      await _notificationsPlugin.zonedSchedule(
        id: 9998,
        title: 'Daily Verse • ${verse.reference}',
        body: verse.translation,
        scheduledDate: tzTestTime,
        notificationDetails: const NotificationDetails(android: details),
        payload: 'daily_verse|${verse.reference}',
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
    }
  }
}
