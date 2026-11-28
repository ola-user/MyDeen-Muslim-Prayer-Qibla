import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:permission_handler/permission_handler.dart';

import 'adhan_alarm_screen.dart';

import '../services/notification_service.dart';
import '../services/prayer_service.dart';
import 'location_picker_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen>
    with WidgetsBindingObserver {
  static const MethodChannel _deviceSettingsChannel = MethodChannel(
    'com.mydeen.app/device_settings',
  );
  final PrayerService _prayerService = PrayerService();

  String _cityName = 'Loading...';
  List<dynamic>? _monthData;

  int _calcMethod = 3; // 3 = Muslim World League
  int _asrMadhab = 0; // 0 = Shafi'i / Standard, 1 = Hanafi
  bool _hapticsEnabled = true;
  double _arabicFontSize = 28.0;
  bool _showTransliteration = true;
  bool _showTranslation = true;

  final Map<String, bool> _prayerReminders = {
    'Fajr': true,
    'Dhuhr': true,
    'Asr': true,
    'Maghrib': true,
    'Isha': true,
  };

  static const Map<int, String> _calculationMethods = {
    3: 'Muslim World League (MWL)',
    2: 'Islamic Society of North America (ISNA)',
    5: 'Egyptian General Authority of Survey',
    4: 'Umm Al-Qura University, Makkah',
    1: 'University of Islamic Sciences, Karachi',
    12: 'Union Organization Islamic de France',
    13: 'Diyanet İşleri Başkanlığı, Turkey',
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadAllSettings();
    _loadDeviceDiagnostics();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _loadDeviceDiagnostics();
    }
  }

  Future<void> _loadAllSettings() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;

    setState(() {
      _calcMethod = prefs.getInt('prayer_calc_method') ?? 3;
      _asrMadhab = prefs.getInt('prayer_asr_madhab') ?? 0;
      _hapticsEnabled = prefs.getBool('haptics_enabled') ?? true;
      _arabicFontSize = prefs.getDouble('arabic_font_size') ?? 28.0;
      _showTransliteration = prefs.getBool('show_transliteration') ?? true;
      _showTranslation = prefs.getBool('show_translation') ?? true;

      for (final prayer in _prayerReminders.keys) {
        _prayerReminders[prayer] = prefs.getBool('reminder_$prayer') ?? true;
      }
    });

    try {
      final result = await _prayerService.getPrayerTimesAndLocation();
      if (!mounted) return;
      setState(() {
        _cityName = result['cityName'] ?? 'Unknown Location';
        _monthData = result['monthData'];
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _cityName = 'Tap to select city';
      });
    }
  }

  Future<void> _changeLocation() async {
    final updated = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SelectCityScreen(currentLocationLabel: _cityName),
      ),
    );

    if (updated == true && mounted) {
      setState(() => _cityName = 'Updating...');
      await _loadAllSettings();
      if (!kIsWeb && _monthData != null) {
        NotificationService.autoScheduleAllMonth(_monthData!);
      }
    }
  }

  Future<void> _selectCalculationMethod() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1A1E20),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Prayer Calculation Method',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
                ..._calculationMethods.entries.map((entry) {
                  final selected = entry.key == _calcMethod;
                  return ListTile(
                    title: Text(
                      entry.value,
                      style: TextStyle(
                        color: selected
                            ? const Color(0xFF00B060)
                            : Colors.white,
                        fontWeight: selected
                            ? FontWeight.bold
                            : FontWeight.normal,
                        fontSize: 14,
                      ),
                    ),
                    trailing: selected
                        ? const Icon(Icons.check, color: Color(0xFF00B060))
                        : null,
                    onTap: () async {
                      final prefs = await SharedPreferences.getInstance();
                      await prefs.setInt('prayer_calc_method', entry.key);
                      if (!mounted) return;
                      setState(() => _calcMethod = entry.key);
                      if (context.mounted) Navigator.pop(context);
                    },
                  );
                }),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _selectAsrMadhab() async {
    final options = {
      0: "Shafi'i, Maliki, Hanbali (Standard)",
      1: 'Hanafi (Later Asr)',
    };

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1A1E20),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Asr Juristic Method',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
                ...options.entries.map((entry) {
                  final selected = entry.key == _asrMadhab;
                  return ListTile(
                    title: Text(
                      entry.value,
                      style: TextStyle(
                        color: selected
                            ? const Color(0xFF00B060)
                            : Colors.white,
                        fontWeight: selected
                            ? FontWeight.bold
                            : FontWeight.normal,
                        fontSize: 14,
                      ),
                    ),
                    trailing: selected
                        ? const Icon(Icons.check, color: Color(0xFF00B060))
                        : null,
                    onTap: () async {
                      final prefs = await SharedPreferences.getInstance();
                      await prefs.setInt('prayer_asr_madhab', entry.key);
                      if (!mounted) return;
                      setState(() => _asrMadhab = entry.key);
                      if (context.mounted) Navigator.pop(context);
                    },
                  );
                }),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _togglePrayerReminder(String prayer, bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('reminder_$prayer', enabled);

    if (!kIsWeb && _monthData != null) {
      NotificationService.autoScheduleAllMonth(_monthData!);
    }

    if (!mounted) return;
    setState(() {
      _prayerReminders[prayer] = enabled;
    });
  }

  Future<void> _confirmResetTasbih() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF1F2325),
        title: const Text(
          'Reset Tasbih Counter?',
          style: TextStyle(color: Colors.white),
        ),
        content: const Text(
          'This will reset your current and lifetime Tasbih counts back to 0.',
          style: TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text(
              'Cancel',
              style: TextStyle(color: Colors.white54),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text(
              'Reset',
              style: TextStyle(color: Colors.redAccent),
            ),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('tasbih_current_count', 0);
      await prefs.setInt('tasbih_lifetime_count', 0);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Tasbih counters reset to 0.'),
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  bool _fullScreenAdhan = true;
  bool _notificationsGranted = true;
  bool _batteryUnrestricted = true;
  bool _exactAlarmGranted = true;
  bool _fullScreenIntentGranted = true;
  bool _openedBatterySettings = false;
  int _scheduledAlarmsCount = 0;
  bool _dailyVerseEnabled = true;
  String _dailyVerseTiming = 'fajr_plus_2h';
  int _scheduledVerseCount = 0;

  Future<void> _loadDeviceDiagnostics() async {
    final prefs = await SharedPreferences.getInstance();
    final notifStatus = await Permission.notification.status;
    final alarmStatus = await Permission.scheduleExactAlarm.status;

    final batteryConfirmed =
        prefs.getBool('battery_unrestricted_confirmed') ?? false;
    bool batteryOk = batteryConfirmed;
    bool fullScreenOk = true;
    if (!kIsWeb) {
      bool isBackgroundRestricted = false;
      try {
        isBackgroundRestricted =
            await _deviceSettingsChannel.invokeMethod<bool>(
              'isBackgroundRestricted',
            ) ??
            false;
      } catch (_) {
        isBackgroundRestricted = false;
      }

      if (isBackgroundRestricted) {
        batteryOk = false;
        if (batteryConfirmed) {
          await prefs.setBool('battery_unrestricted_confirmed', false);
        }
      } else {
        bool ignoringDoze = false;
        try {
          ignoringDoze =
              await _deviceSettingsChannel.invokeMethod<bool>(
                'isIgnoringBatteryOptimizations',
              ) ??
              false;
        } catch (_) {
          ignoringDoze =
              (await Permission.ignoreBatteryOptimizations.status).isGranted;
        }

        if (ignoringDoze || _openedBatterySettings) {
          batteryOk = true;
          if (!batteryConfirmed) {
            await prefs.setBool('battery_unrestricted_confirmed', true);
          }
        } else {
          batteryOk = batteryConfirmed;
        }
      }
      _openedBatterySettings = false;

      try {
        fullScreenOk =
            await _deviceSettingsChannel.invokeMethod<bool>(
              'canUseFullScreenIntent',
            ) ??
            true;
      } catch (_) {
        fullScreenOk = true;
      }
    }

    final count = kIsWeb
        ? 0
        : await NotificationService.getScheduledAlarmCount();
    final verseCount = kIsWeb
        ? 0
        : await NotificationService.getScheduledDailyVerseCount();

    if (!mounted) return;
    setState(() {
      _fullScreenAdhan = prefs.getBool('adhan_full_screen') ?? true;
      _notificationsGranted = notifStatus.isGranted;
      _batteryUnrestricted = batteryOk;
      _exactAlarmGranted = alarmStatus.isGranted;
      _fullScreenIntentGranted = fullScreenOk;
      _scheduledAlarmsCount = count;
      _dailyVerseEnabled = prefs.getBool('daily_verse_notif_enabled') ?? true;
      _dailyVerseTiming =
          prefs.getString('daily_verse_timing_mode') ?? 'fajr_plus_2h';
      _scheduledVerseCount = verseCount;
    });
  }

  String _dailyVerseTimingLabel(String mode) {
    switch (mode) {
      case 'dhuhr_minus_30m':
        return '30 mins before Dhuhr (Zuhr)';
      case 'morning_8am':
        return '8:00 AM Local Time';
      case 'fajr_plus_2h':
      default:
        return '2 hours after Fajr (Subh) • Recommended';
    }
  }

  Future<void> _selectDailyVerseTiming() async {
    final options = <String, String>{
      'fajr_plus_2h': '2 hours after Fajr (Subh) • Recommended',
      'dhuhr_minus_30m': '30 mins before Dhuhr (Zuhr)',
      'morning_8am': '8:00 AM Local Time',
    };

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1A1E20),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Daily Verse Notification Time',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
                ...options.entries.map((entry) {
                  final selected = entry.key == _dailyVerseTiming;
                  return ListTile(
                    title: Text(
                      entry.value,
                      style: TextStyle(
                        color: selected
                            ? const Color(0xFF00B060)
                            : Colors.white,
                        fontWeight: selected
                            ? FontWeight.bold
                            : FontWeight.normal,
                        fontSize: 14,
                      ),
                    ),
                    trailing: selected
                        ? const Icon(Icons.check, color: Color(0xFF00B060))
                        : null,
                    onTap: () async {
                      final prefs = await SharedPreferences.getInstance();
                      await prefs.setString(
                        'daily_verse_timing_mode',
                        entry.key,
                      );
                      if (!kIsWeb) {
                        if (_monthData != null) {
                          await NotificationService.scheduleDailyVerseNotifications(
                            _monthData!,
                          );
                        } else {
                          await NotificationService.rescheduleFromCache();
                        }
                      }
                      await _loadDeviceDiagnostics();
                      if (sheetContext.mounted) Navigator.pop(sheetContext);
                    },
                  );
                }),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _setFullScreenMode(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('adhan_full_screen', value);
    if (value) {
      await NotificationService.requestPermission();
      if (!_fullScreenIntentGranted) {
        await _requestFullScreenIntentPermission();
      }
    }
    if (!kIsWeb) {
      await NotificationService.rescheduleFromCache();
    }
    await _loadDeviceDiagnostics();
  }

  Future<void> _requestBatteryUnrestricted() async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF1F2325),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Text(
          'Unrestricted Battery Setup',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
        ),
        content: const Text(
          '1. Tap "Allow Unrestricted" below and confirm "Allow" on the system prompt (or select "Unrestricted" under Battery).\n'
          '2. If you have already set Battery usage to "Unrestricted" in your phone settings, tap "Already Set".',
          style: TextStyle(color: Colors.white70, fontSize: 13, height: 1.45),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              final prefs = await SharedPreferences.getInstance();
              await prefs.setBool('battery_unrestricted_confirmed', true);
              if (dialogContext.mounted) Navigator.pop(dialogContext);
              await _loadDeviceDiagnostics();
            },
            child: const Text(
              'Already Set',
              style: TextStyle(color: Color(0xFF00B060)),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF00B060),
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              if (dialogContext.mounted) Navigator.pop(dialogContext);
              if (!kIsWeb) {
                _openedBatterySettings = true;
                try {
                  await _deviceSettingsChannel.invokeMethod(
                    'openBatterySettings',
                  );
                } catch (_) {
                  await openAppSettings();
                }
              }
              await _loadDeviceDiagnostics();
            },
            child: const Text('Allow Unrestricted'),
          ),
        ],
      ),
    );
  }

  Future<void> _requestNotificationPermission() async {
    final status = await Permission.notification.request();
    if (!status.isGranted && !kIsWeb) {
      try {
        await _deviceSettingsChannel.invokeMethod('openNotificationSettings');
      } catch (_) {
        await openAppSettings();
      }
    }
    await _loadDeviceDiagnostics();
  }

  Future<void> _requestExactAlarmPermission() async {
    final androidPlugin = FlutterLocalNotificationsPlugin()
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    await androidPlugin?.requestExactAlarmsPermission();
    if (!kIsWeb) {
      final alarmStatus = await Permission.scheduleExactAlarm.status;
      if (!alarmStatus.isGranted) {
        try {
          await _deviceSettingsChannel.invokeMethod('openExactAlarmSettings');
        } catch (_) {
          await openAppSettings();
        }
      }
    }
    await _loadDeviceDiagnostics();
  }

  Future<void> _requestFullScreenIntentPermission() async {
    if (!kIsWeb) {
      try {
        await _deviceSettingsChannel.invokeMethod(
          'openFullScreenIntentSettings',
        );
      } catch (_) {
        await openAppSettings();
      }
    }
    await _loadDeviceDiagnostics();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF141718),
      appBar: AppBar(
        backgroundColor: const Color(0xFF1E3C2F),
        elevation: 0,
        iconTheme: const IconThemeData(color: Colors.white),
        title: const Text(
          'Settings',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          _buildSectionHeader('Prayer & Location'),
          _buildCard(
            children: [
              _buildActionTile(
                icon: Icons.location_on_outlined,
                title: 'City / Location',
                subtitle: _cityName,
                onTap: _changeLocation,
              ),
              _buildDivider(),
              _buildActionTile(
                icon: Icons.calculate_outlined,
                title: 'Calculation Method',
                subtitle: _calculationMethods[_calcMethod] ?? 'MWL',
                onTap: _selectCalculationMethod,
              ),
              _buildDivider(),
              _buildActionTile(
                icon: Icons.access_time_outlined,
                title: 'Asr Juristic Method',
                subtitle: _asrMadhab == 1 ? 'Hanafi' : "Shafi'i / Standard",
                onTap: _selectAsrMadhab,
              ),
            ],
          ),
          // --- 1. ADHAN ALARM DISPLAY MODE ---
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFF1F2325),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'ADHAN ALARM DISPLAY',
                  style: TextStyle(
                    color: Color(0xFF00B060),
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.8,
                  ),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  activeThumbColor: const Color(0xFF00B060),
                  title: const Text(
                    'Full-Screen Adhan Alarm',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: Text(
                    _fullScreenAdhan
                        ? 'Opens full-screen Adhan call when prayer enters'
                        : 'Shows compact short banner notification',
                    style: const TextStyle(color: Colors.white60, fontSize: 12),
                  ),
                  value: _fullScreenAdhan,
                  onChanged: _setFullScreenMode,
                ),
                const Divider(color: Colors.white12),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    TextButton.icon(
                      onPressed: () => AdhanCountdownPreview.start(context),
                      icon: const Icon(
                        Icons.timer_outlined,
                        color: Colors.amberAccent,
                        size: 18,
                      ),
                      label: const Text(
                        'Test 10s Countdown',
                        style: TextStyle(
                          color: Colors.amberAccent,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const AdhanAlarmScreen(
                              prayerName: 'Fajr',
                              prayerTime: '05:15 AM',
                            ),
                          ),
                        );
                      },
                      icon: const Icon(
                        Icons.fullscreen_rounded,
                        color: Color(0xFF00B060),
                        size: 18,
                      ),
                      label: const Text(
                        'Preview Full-Screen Alarm',
                        style: TextStyle(
                          color: Color(0xFF00B060),
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // --- 2. FIX AUDIO & ALARM TROUBLESHOOTER ---
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFF1F2325),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'FIX ADHAN ALARM & BACKGROUND QURAN',
                  style: TextStyle(
                    color: Color(0xFF00B060),
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.8,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'If Adhan alarms do not ring or Quran audio stops when screen locks, fix these phone settings:',
                  style: TextStyle(color: Colors.white60, fontSize: 12),
                ),
                const SizedBox(height: 12),
                _buildDiagnosticTile(
                  title: 'Battery Saver / Background Restriction',
                  subtitle: _batteryUnrestricted
                      ? 'Unrestricted (Quran & Adhan run smoothly)'
                      : 'Restricted — Tap to turn off Battery Saver for MyDeen',
                  isOk: _batteryUnrestricted,
                  onTap: _requestBatteryUnrestricted,
                ),
                const Divider(color: Colors.white12),
                _buildDiagnosticTile(
                  title: 'Notifications Permission',
                  subtitle: _notificationsGranted
                      ? 'Allowed'
                      : 'Turned off — Tap to enable prayer notifications',
                  isOk: _notificationsGranted,
                  onTap: _requestNotificationPermission,
                ),
                const Divider(color: Colors.white12),
                _buildDiagnosticTile(
                  title: 'Exact Prayer Alarm Timing',
                  subtitle: _exactAlarmGranted
                      ? 'Enabled ($_scheduledAlarmsCount upcoming Adhan alarms armed)'
                      : 'Tap to allow exact Adhan schedules',
                  isOk: _exactAlarmGranted && _scheduledAlarmsCount > 0,
                  onTap: () async {
                    await _requestExactAlarmPermission();
                    if (!kIsWeb) {
                      if (_monthData != null) {
                        await NotificationService.autoScheduleAllMonth(
                          _monthData!,
                        );
                      } else {
                        await NotificationService.rescheduleFromCache();
                      }
                    }
                    await _loadDeviceDiagnostics();
                  },
                ),
                const Divider(color: Colors.white12),
                _buildDiagnosticTile(
                  title: 'Daily Verse Notification Queue',
                  subtitle: !_dailyVerseEnabled
                      ? 'Turned off in Daily Quran Verse below'
                      : (_notificationsGranted && _scheduledVerseCount > 0)
                      ? 'Active ($_scheduledVerseCount daily verses scheduled)'
                      : 'Tap Fix to enable notifications and queue daily verses',
                  isOk:
                      !_dailyVerseEnabled ||
                      (_notificationsGranted && _scheduledVerseCount > 0),
                  onTap: () async {
                    if (!_notificationsGranted) {
                      await _requestNotificationPermission();
                    }
                    if (!kIsWeb) {
                      if (_monthData != null) {
                        await NotificationService.scheduleDailyVerseNotifications(
                          _monthData!,
                        );
                      } else {
                        await NotificationService.rescheduleFromCache();
                      }
                    }
                    await _loadDeviceDiagnostics();
                  },
                ),
                const Divider(color: Colors.white12),
                _buildDiagnosticTile(
                  title: 'Full-Screen Lock-Screen Alerts',
                  subtitle: _fullScreenIntentGranted
                      ? 'Allowed (Wakes screen for full-screen Adhan)'
                      : 'Off — Tap Fix to enable Full-Screen Notifications',
                  isOk: _fullScreenIntentGranted,
                  onTap: _requestFullScreenIntentPermission,
                ),
                const Divider(color: Colors.white12),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(
                    Icons.settings_applications_rounded,
                    color: Color(0xFF00B060),
                  ),
                  title: const Text(
                    'Open Phone App Settings',
                    style: TextStyle(color: Colors.white, fontSize: 14),
                  ),
                  subtitle: const Text(
                    'Manage permissions, sound & battery manually',
                    style: TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                  trailing: const Icon(
                    Icons.open_in_new_rounded,
                    color: Colors.white54,
                    size: 18,
                  ),
                  onTap: () async {
                    await openAppSettings();
                    await _loadDeviceDiagnostics();
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),
          _buildSectionHeader('Daily Quran Verse'),
          _buildCard(
            children: [
              SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 2,
                ),
                activeThumbColor: const Color(0xFF00B060),
                title: const Text(
                  'Daily Verse Notification',
                  style: TextStyle(color: Colors.white, fontSize: 15),
                ),
                subtitle: const Text(
                  'Receive today\'s Quran verse automatically each day',
                  style: TextStyle(color: Colors.white54, fontSize: 12),
                ),
                value: _dailyVerseEnabled,
                onChanged: (val) async {
                  final prefs = await SharedPreferences.getInstance();
                  await prefs.setBool('daily_verse_notif_enabled', val);
                  if (!kIsWeb) {
                    if (_monthData != null) {
                      await NotificationService.scheduleDailyVerseNotifications(
                        _monthData!,
                      );
                    } else {
                      await NotificationService.rescheduleFromCache();
                    }
                  }
                  await _loadDeviceDiagnostics();
                },
              ),
              if (_dailyVerseEnabled) ...[
                _buildDivider(),
                _buildActionTile(
                  icon: Icons.schedule_rounded,
                  title: 'Delivery Timing',
                  subtitle: _dailyVerseTimingLabel(_dailyVerseTiming),
                  onTap: _selectDailyVerseTiming,
                ),
                _buildDivider(),
                _buildActionTile(
                  icon: Icons.notifications_active_outlined,
                  title: 'Test Daily Verse (5s)',
                  subtitle:
                      'Preview today\'s Quran verse notification in 5 seconds',
                  onTap: () async {
                    if (!kIsWeb) {
                      await NotificationService.scheduleTestDailyVerse();
                    }
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        backgroundColor: Color(0xFF00B060),
                        content: Text(
                          'Daily Verse notification will arrive in 5 seconds...',
                          style: TextStyle(color: Colors.white),
                        ),
                        duration: Duration(seconds: 3),
                      ),
                    );
                  },
                ),
              ],
            ],
          ),
          const SizedBox(height: 22),
          _buildSectionHeader('Prayer Notifications'),
          _buildCard(
            children: List.generate(_prayerReminders.length, (index) {
              final prayer = _prayerReminders.keys.elementAt(index);
              final isLast = index == _prayerReminders.length - 1;
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SwitchListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 2,
                    ),
                    activeThumbColor: const Color(0xFF00B060),
                    title: Text(
                      '$prayer Adhan Reminder',
                      style: const TextStyle(color: Colors.white, fontSize: 15),
                    ),
                    value: _prayerReminders[prayer] ?? true,
                    onChanged: (val) => _togglePrayerReminder(prayer, val),
                  ),
                  if (!isLast) _buildDivider(),
                ],
              );
            }),
          ),
          const SizedBox(height: 22),
          _buildSectionHeader('Reading & Feedback'),
          _buildCard(
            children: [
              SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 2,
                ),
                activeThumbColor: const Color(0xFF00B060),
                title: const Text(
                  'Haptic Vibration',
                  style: TextStyle(color: Colors.white, fontSize: 15),
                ),
                subtitle: const Text(
                  'Vibrate when tapping Tasbih and Azkar counters',
                  style: TextStyle(color: Colors.white54, fontSize: 12),
                ),
                value: _hapticsEnabled,
                onChanged: (val) async {
                  if (val) HapticFeedback.mediumImpact();
                  final prefs = await SharedPreferences.getInstance();
                  await prefs.setBool('haptics_enabled', val);
                  if (!mounted) return;
                  setState(() => _hapticsEnabled = val);
                },
              ),
              _buildDivider(),
              SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 2,
                ),
                activeThumbColor: const Color(0xFF00B060),
                title: const Text(
                  'Show Transliteration',
                  style: TextStyle(color: Colors.white, fontSize: 15),
                ),
                value: _showTransliteration,
                onChanged: (val) async {
                  final prefs = await SharedPreferences.getInstance();
                  await prefs.setBool('show_transliteration', val);
                  if (!mounted) return;
                  setState(() => _showTransliteration = val);
                },
              ),
              _buildDivider(),
              SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 2,
                ),
                activeThumbColor: const Color(0xFF00B060),
                title: const Text(
                  'Show English Translation',
                  style: TextStyle(color: Colors.white, fontSize: 15),
                ),
                value: _showTranslation,
                onChanged: (val) async {
                  final prefs = await SharedPreferences.getInstance();
                  await prefs.setBool('show_translation', val);
                  if (!mounted) return;
                  setState(() => _showTranslation = val);
                },
              ),
              _buildDivider(),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Arabic Font Size',
                          style: TextStyle(color: Colors.white, fontSize: 15),
                        ),
                        Text(
                          '${_arabicFontSize.round()} pt',
                          style: const TextStyle(
                            color: Color(0xFF00B060),
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    Slider(
                      value: _arabicFontSize,
                      min: 22,
                      max: 38,
                      divisions: 8,
                      activeColor: const Color(0xFF00B060),
                      inactiveColor: Colors.white24,
                      onChanged: (val) {
                        setState(() => _arabicFontSize = val);
                      },
                      onChangeEnd: (val) async {
                        final prefs = await SharedPreferences.getInstance();
                        await prefs.setDouble('arabic_font_size', val);
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 22),
          _buildSectionHeader('Data'),
          _buildCard(
            children: [
              _buildActionTile(
                icon: Icons.refresh_rounded,
                iconColor: Colors.orangeAccent,
                title: 'Reset Tasbih Counters',
                subtitle: 'Clear current and lifetime Tasbih totals',
                onTap: _confirmResetTasbih,
              ),
            ],
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _buildDiagnosticTile({
    required String title,
    required String subtitle,
    required bool isOk,
    required VoidCallback onTap,
  }) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        isOk ? Icons.check_circle_rounded : Icons.warning_amber_rounded,
        color: isOk ? const Color(0xFF00B060) : Colors.amberAccent,
      ),
      title: Text(
        title,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: TextStyle(
          color: isOk ? Colors.white54 : Colors.amberAccent,
          fontSize: 12,
        ),
      ),
      trailing: isOk
          ? null
          : ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF00B060),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              onPressed: onTap,
              child: const Text('Fix', style: TextStyle(fontSize: 12)),
            ),
    );
  }

  Widget _buildSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        title,
        style: const TextStyle(
          color: Color(0xFF00B060),
          fontSize: 13,
          fontWeight: FontWeight.bold,
          letterSpacing: 0.4,
        ),
      ),
    );
  }

  Widget _buildCard({required List<Widget> children}) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF1F2325),
        borderRadius: BorderRadius.circular(18),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(mainAxisSize: MainAxisSize.min, children: children),
    );
  }

  Widget _buildActionTile({
    required IconData icon,
    Color iconColor = const Color(0xFF00B060),
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Icon(icon, color: iconColor, size: 22),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: const TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                ],
              ),
            ),
            const Icon(
              Icons.chevron_right_rounded,
              color: Colors.white54,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDivider() {
    return const Divider(
      color: Color(0xFF2B3033),
      height: 1,
      thickness: 1,
      indent: 52,
    );
  }
}

class AdhanCountdownPreview {
  static Future<void> start(BuildContext context) async {
    if (!kIsWeb) {
      await NotificationService.scheduleTestAdhan();
    }
    if (!context.mounted) return;

    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _AdhanCountdownDialog(),
    );
  }
}

class _AdhanCountdownDialog extends StatefulWidget {
  const _AdhanCountdownDialog();

  @override
  State<_AdhanCountdownDialog> createState() => _AdhanCountdownDialogState();
}

class _AdhanCountdownDialogState extends State<_AdhanCountdownDialog> {
  int _secondsRemaining = 10;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_secondsRemaining <= 1) {
        timer.cancel();
        Navigator.of(context).pop(true);
      } else {
        setState(() {
          _secondsRemaining--;
        });
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF1F2325),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      title: const Text(
        'Adhan Preview Starting',
        textAlign: TextAlign.center,
        style: TextStyle(
          color: Colors.white,
          fontSize: 18,
          fontWeight: FontWeight.bold,
        ),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 84,
            height: 84,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: const Color(0xFF00B060).withValues(alpha: 0.15),
              border: Border.all(color: const Color(0xFF00B060), width: 2.5),
            ),
            alignment: Alignment.center,
            child: Text(
              '$_secondsRemaining',
              style: const TextStyle(
                color: Color(0xFF00B060),
                fontSize: 32,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'Keep the screen open to preview the Call to Prayer, or lock your phone now to test background alarm wake-up.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white70, fontSize: 13, height: 1.4),
          ),
        ],
      ),
      actionsAlignment: MainAxisAlignment.center,
      actions: [
        TextButton(
          onPressed: () {
            _timer?.cancel();
            Navigator.of(context).pop(false);
          },
          child: const Text(
            'Cancel',
            style: TextStyle(
              color: Colors.white60,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}
