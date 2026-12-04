import 'dart:async' show Timer, unawaited;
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
Future<void> onBackgroundNotificationResponse(
  NotificationResponse response,
) async {
  if (response.actionId == 'dismiss_adhan' && response.id != null) {
    final plugin = FlutterLocalNotificationsPlugin();
    await plugin.cancel(id: response.id!);
    await plugin.cancel(id: 5000 + response.id!);
    await NotificationService.clearDismissedAlarmFromRegistry(response.id!);
    NotificationService.dismissedAlarmIdNotifier.value = response.id!;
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
  static final ValueNotifier<int?> dismissedAlarmIdNotifier =
      ValueNotifier<int?>(null);
  static bool _isAlarmScreenOpen = false;
  static bool _isScheduling = false;
  static bool _observerAttached = false;
  static Timer? _alarmWatchTimer;
  static List<dynamic>? _queuedMonthData;
  static const String _cachedMonthKey = 'cached_adhan_month_data';
  static const String _scheduledRegistryKey = 'scheduled_adhan_registry_v1';
  static const Duration _adhanAutoDismissDuration = Duration(seconds: 90);
  static const Duration _missedPrayerGrace = Duration(seconds: 90);

  static int _missedNotificationId(int alarmId) => 5000 + alarmId;

  static NotificationDetails _buildMissedPrayerNotificationDetails() {
    return NotificationDetails(
      android: AndroidNotificationDetails(
        'missed_prayer_channel_v1',
        'Missed Prayer Alerts',
        channelDescription:
            'Swipeable reminders when an Adhan prayer alarm is missed',
        icon: '@drawable/ic_notification',
        largeIcon: const DrawableResourceAndroidBitmap('@mipmap/ic_launcher'),
        color: const Color(0xFF00B060),
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
        visibility: NotificationVisibility.public,
        playSound: false,
        enableVibration: true,
        ongoing: false,
        autoCancel: true,
      ),
    );
  }

  static Future<void> showMissedPrayerNotification({
    required String prayerName,
    required String prayerTime,
    required int alarmId,
  }) async {
    await _notificationsPlugin.show(
      id: _missedNotificationId(alarmId),
      title: 'Missed Prayer • $prayerName',
      body:
          'You missed $prayerName Adhan ($prayerTime). Swipe to clear when noted.',
      notificationDetails: _buildMissedPrayerNotificationDetails(),
      payload: 'missed_prayer|$prayerName|$prayerTime',
    );
  }

  static NotificationDetails _buildAdhanNotificationDetails({
    required bool isFullScreen,
  }) {
    return NotificationDetails(
      android: AndroidNotificationDetails(
        'adhan_alarm_channel_v5',
        'Adhan Prayer Alarms',
        channelDescription: 'Full-volume Adhan call to prayer alarms',
        icon: '@drawable/ic_notification',
        largeIcon: const DrawableResourceAndroidBitmap('@mipmap/ic_launcher'),
        color: const Color(0xFF00B060),
        importance: Importance.max,
        priority: Priority.max,
        category: AndroidNotificationCategory.alarm,
        visibility: NotificationVisibility.public,
        playSound: true,
        sound: const RawResourceAndroidNotificationSound('adhan'),
        audioAttributesUsage: AudioAttributesUsage.alarm,
        fullScreenIntent: isFullScreen,
        ongoing: false,
        autoCancel: true,
        timeoutAfter: _adhanAutoDismissDuration.inMilliseconds,
        enableVibration: true,
        actions: const <AndroidNotificationAction>[
          AndroidNotificationAction(
            'dismiss_adhan',
            'Stop Adhan & Dismiss',
            cancelNotification: true,
            showsUserInterface: false,
          ),
        ],
      ),
    );
  }

  static Future<void> silenceBannerOnly(int alarmId) async {
    await _notificationsPlugin.cancel(id: alarmId);
  }

  static Future<void> onAlarmMissedAndCollapsed({
    required String prayerName,
    required String prayerTime,
    int? alarmId,
  }) async {
    if (alarmId != null) {
      await _notificationsPlugin.cancel(id: alarmId);
      await clearDismissedAlarmFromRegistry(alarmId);
    }
    await showMissedPrayerNotification(
      prayerName: prayerName,
      prayerTime: prayerTime,
      alarmId: alarmId ?? 9999,
    );
  }

  static Future<void> clearDismissedAlarmFromRegistry(int alarmId) async {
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

  static Future<void> stopAdhan(int alarmId) async {
    dismissedAlarmIdNotifier.value = alarmId;
    await _notificationsPlugin.cancel(id: alarmId);
    await _notificationsPlugin.cancel(id: _missedNotificationId(alarmId));
    await clearDismissedAlarmFromRegistry(alarmId);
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

      final overdueKeys = <String>[];

      for (final entry in map.entries) {
        final item = Map<String, dynamic>.from(entry.value as Map);
        final epochMs = item['epochMs'] as int? ?? 0;
        final diffMs = nowMs - epochMs;
        if (diffMs >= 0 && diffMs <= 90000) {
          matchedKey = entry.key;
          matchedData = item;
          break;
        } else if (diffMs > _missedPrayerGrace.inMilliseconds &&
            diffMs <= const Duration(hours: 12).inMilliseconds) {
          overdueKeys.add(entry.key);
        }
      }

      if (overdueKeys.isNotEmpty) {
        for (final key in overdueKeys) {
          final item = Map<String, dynamic>.from(map[key] as Map);
          map.remove(key);
          final alarmId = int.tryParse(key);
          if (alarmId != null) {
            await showMissedPrayerNotification(
              prayerName: item['prayerName']?.toString() ?? 'Prayer',
              prayerTime: item['prayerTime']?.toString() ?? '',
              alarmId: alarmId,
            );
          }
        }
        await prefs.setString(_scheduledRegistryKey, jsonEncode(map));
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
        AndroidInitializationSettings('@drawable/ic_notification');
    const InitializationSettings initSettings = InitializationSettings(
      android: androidSettings,
    );

    await _notificationsPlugin.initialize(
      settings: initSettings,
      onDidReceiveNotificationResponse: _handleNotificationResponse,
      onDidReceiveBackgroundNotificationResponse:
          onBackgroundNotificationResponse,
    );

    final androidImpl = _notificationsPlugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    await androidImpl?.createNotificationChannel(
      const AndroidNotificationChannel(
        'adhan_alarm_channel_v5',
        'Adhan Prayer Alarms',
        description: 'Full-volume Adhan call to prayer alarms',
        importance: Importance.max,
        playSound: true,
        sound: RawResourceAndroidNotificationSound('adhan'),
        audioAttributesUsage: AudioAttributesUsage.alarm,
        enableVibration: true,
      ),
    );
    await androidImpl?.createNotificationChannel(
      const AndroidNotificationChannel(
        'missed_prayer_channel_v1',
        'Missed Prayer Alerts',
        description: 'Swipeable reminders when an Adhan prayer alarm is missed',
        importance: Importance.defaultImportance,
        playSound: false,
        enableVibration: true,
      ),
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

    unawaited(checkRecentlyTriggeredAlarm());

    // Re-arm cached prayer alarms and Daily Verse in background without delaying app launch
    unawaited(_warmUpScheduledNotifications());
  }

  static void _handleNotificationResponse(NotificationResponse response) {
    final payload = response.payload ?? '';
    final parts = payload.split('|');
    final int? notificationId =
        response.id ?? (parts.length > 3 ? int.tryParse(parts[3]) : null);

    if (response.actionId == 'dismiss_adhan') {
      if (notificationId != null) {
        stopAdhan(notificationId);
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
    if (alarmId != null) {
      _notificationsPlugin.cancel(id: _missedNotificationId(alarmId));
    }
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

  static Future<void> _warmUpScheduledNotifications() async {
    await rescheduleFromCache();
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString(_cachedMonthKey) == null) {
      await scheduleDailyVerseNotifications(const <dynamic>[]);
    }
  }

  // SCHEDULES THE NEXT 7 DAYS OF ALARMS FOR A PRAYER USING NATIVE ALARM ENGINE
  static Future<void> scheduleMonthlyPrayerAlarms(
    int baseId,
    String prayerName,
    List<dynamic> monthData, {
    bool clearExisting = true,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final isPrayerEnabled = prefs.getBool('reminder_$prayerName') ?? true;

    if (!isPrayerEnabled || clearExisting) {
      await cancelMonthlyAlarms(baseId);
    }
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

        try {
          final tzMissed = tzScheduled.add(_missedPrayerGrace);
          await _notificationsPlugin.zonedSchedule(
            id: _missedNotificationId(uniqueId),
            title: 'Missed Prayer • $prayerName',
            body:
                'You missed $prayerName Adhan ($formatted12). Swipe to clear when noted.',
            scheduledDate: tzMissed,
            notificationDetails: _buildMissedPrayerNotificationDetails(),
            payload: 'missed_prayer|$prayerName|$formatted12',
            androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          );
        } catch (_) {}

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
      final id = (baseId * 100) + i;
      await _notificationsPlugin.cancel(id: id);
      await _notificationsPlugin.cancel(id: _missedNotificationId(id));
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
        await scheduleMonthlyPrayerAlarms(
          1,
          'Fajr',
          decoded,
          clearExisting: false,
        );
        await scheduleMonthlyPrayerAlarms(
          3,
          'Dhuhr',
          decoded,
          clearExisting: false,
        );
        await scheduleMonthlyPrayerAlarms(
          4,
          'Asr',
          decoded,
          clearExisting: false,
        );
        await scheduleMonthlyPrayerAlarms(
          5,
          'Maghrib',
          decoded,
          clearExisting: false,
        );
        await scheduleMonthlyPrayerAlarms(
          6,
          'Isha',
          decoded,
          clearExisting: false,
        );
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

        final details = AndroidNotificationDetails(
          'daily_verse_channel_v2',
          'Daily Quran Verse',
          channelDescription: 'Daily Quran ayah reflection reminder',
          icon: '@drawable/ic_notification',
          largeIcon: const DrawableResourceAndroidBitmap('@mipmap/ic_launcher'),
          color: const Color(0xFF00B060),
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
            notificationDetails: NotificationDetails(android: details),
            payload: 'daily_verse|${verse.reference}',
            androidScheduleMode: AndroidScheduleMode.alarmClock,
          );
        } catch (_) {
          await _notificationsPlugin.zonedSchedule(
            id: uniqueId,
            title: 'Daily Verse • ${verse.reference}',
            body: verse.translation,
            scheduledDate: tzScheduled,
            notificationDetails: NotificationDetails(android: details),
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
    await _notificationsPlugin.cancel(id: _missedNotificationId(9999));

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

    try {
      await _notificationsPlugin.zonedSchedule(
        id: _missedNotificationId(9999),
        title: 'Missed Prayer • Test Prayer',
        body:
            'You missed Test Prayer Adhan ($formatted12). Swipe to clear when noted.',
        scheduledDate: tzTestTime.add(_missedPrayerGrace),
        notificationDetails: _buildMissedPrayerNotificationDetails(),
        payload: 'missed_prayer|Test Prayer|$formatted12',
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
    } catch (_) {}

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

    final details = AndroidNotificationDetails(
      'daily_verse_channel_v2',
      'Daily Quran Verse',
      channelDescription: 'Daily Quran ayah reflection reminder',
      icon: '@drawable/ic_notification',
      largeIcon: const DrawableResourceAndroidBitmap('@mipmap/ic_launcher'),
      color: const Color(0xFF00B060),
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
        notificationDetails: NotificationDetails(android: details),
        payload: 'daily_verse|${verse.reference}',
        androidScheduleMode: AndroidScheduleMode.alarmClock,
      );
    } catch (_) {
      await _notificationsPlugin.zonedSchedule(
        id: 9998,
        title: 'Daily Verse • ${verse.reference}',
        body: verse.translation,
        scheduledDate: tzTestTime,
        notificationDetails: NotificationDetails(android: details),
        payload: 'daily_verse|${verse.reference}',
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
    }
  }
}
