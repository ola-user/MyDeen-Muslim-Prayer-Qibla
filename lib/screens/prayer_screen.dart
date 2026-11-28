import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'settings_screen.dart';

class PrayerScreen extends StatefulWidget {
  final Map<String, dynamic> prayerData;
  final List<dynamic> monthData;
  final String nextPrayerName;
  final String nextPrayerTimeFormatted;
  final String countdownDisplay;
  final String cityName;
  final VoidCallback? onLocationTap;

  const PrayerScreen({
    super.key,
    required this.prayerData,
    required this.monthData,
    required this.nextPrayerName,
    required this.nextPrayerTimeFormatted,
    required this.countdownDisplay,
    required this.cityName,
    this.onLocationTap,
  });

  @override
  State<PrayerScreen> createState() => _PrayerScreenState();
}

class _PrayerScreenState extends State<PrayerScreen> {
  Timer? _clockRefreshTimer;
  int _selectedDayIndex = 0;

  @override
  void initState() {
    super.initState();
    _syncSelectedDayIndex();
    _clockRefreshTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) setState(() {});
    });
  }

  void _syncSelectedDayIndex() {
    if (widget.monthData.isEmpty) return;
    final currentGregorian = widget.prayerData['date']?['gregorian']?['date']
        ?.toString();
    if (currentGregorian != null) {
      final idx = widget.monthData.indexWhere(
        (item) =>
            item is Map &&
            item['date']?['gregorian']?['date']?.toString() == currentGregorian,
      );
      if (idx != -1) {
        _selectedDayIndex = idx;
        return;
      }
    }
    final todayIndex = DateTime.now().day - 1;
    if (todayIndex >= 0 && todayIndex < widget.monthData.length) {
      _selectedDayIndex = todayIndex;
    }
  }

  DateTime _parseGregorianDate(Map<String, dynamic> dayData) {
    try {
      final raw = dayData['date']?['gregorian']?['date']?.toString();
      if (raw != null && raw.contains('-')) {
        final parts = raw.split('-');
        if (parts.length == 3) {
          return DateTime(
            int.parse(parts[2]),
            int.parse(parts[1]),
            int.parse(parts[0]),
          );
        }
      }
    } catch (_) {}
    return DateTime.now();
  }

  @override
  void dispose() {
    _clockRefreshTimer?.cancel();
    super.dispose();
  }

  String _formatTime(String time24) {
    try {
      final cleanTime = time24.split(' ')[0];
      final format24 = DateFormat('HH:mm');
      final format12 = DateFormat('h:mm a');
      return format12.format(format24.parse(cleanTime));
    } catch (_) {
      return time24;
    }
  }

  @override
  Widget build(BuildContext context) {
    final activeDayData = widget.monthData.isNotEmpty
        ? widget.monthData[_selectedDayIndex] as Map<String, dynamic>
        : widget.prayerData;
    final timings = activeDayData['timings'] as Map<String, dynamic>;
    final dateData = activeDayData['date']['hijri'] as Map<String, dynamic>;
    final hijriDateString =
        "${dateData['month']['en']} ${dateData['day']}, ${dateData['year']} AH";
    final selectedDate = _parseGregorianDate(activeDayData);
    final now = DateTime.now();
    final isToday =
        selectedDate.year == now.year &&
        selectedDate.month == now.month &&
        selectedDate.day == now.day;
    final canGoPrev = widget.monthData.isNotEmpty && _selectedDayIndex > 0;
    final canGoNext =
        widget.monthData.isNotEmpty &&
        _selectedDayIndex < widget.monthData.length - 1;

    return Scaffold(
      backgroundColor: const Color(0xFF141718),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF1E3C2F), Color(0xFF0F2018)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              border: Border(
                bottom: BorderSide(
                  color: const Color(0xFF00B060).withValues(alpha: 0.3),
                ),
              ),
            ),
            child: SafeArea(
              bottom: false,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16.0,
                      vertical: 10.0,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        GestureDetector(
                          onTap: widget.onLocationTap,
                          child: Row(
                            children: [
                              const Icon(
                                Icons.location_on_outlined,
                                color: Color(0xFF00B060),
                                size: 20,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                widget.cityName,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (widget.onLocationTap != null) ...[
                                const SizedBox(width: 2),
                                const Icon(
                                  Icons.keyboard_arrow_down,
                                  color: Colors.white70,
                                  size: 18,
                                ),
                              ],
                            ],
                          ),
                        ),
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFF00B060)
                                    .withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: const Color(0xFF00B060)
                                      .withValues(alpha: 0.35),
                                ),
                              ),
                              child: const Row(
                                children: [
                                  Icon(
                                    Icons.verified_outlined,
                                    color: Color(0xFF00B060),
                                    size: 14,
                                  ),
                                  SizedBox(width: 4),
                                  Text(
                                    'Ad-Free',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              icon: const Icon(
                                Icons.settings_outlined,
                                color: Colors.white,
                              ),
                              onPressed: () {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (context) =>
                                        const SettingsScreen(),
                                  ),
                                );
                              },
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    widget.nextPrayerName,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 18,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    widget.nextPrayerTimeFormatted,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 44,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Next prayer in ${widget.countdownDisplay}',
                    style: const TextStyle(
                      color: Color(0xFF00B060),
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 22),
                ],
              ),
            ),
          ),
          Expanded(
            child: Container(
              width: double.infinity,
              color: const Color(0xFF141718),
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      GestureDetector(
                        onTap: canGoPrev
                            ? () => setState(() => _selectedDayIndex--)
                            : null,
                        child: Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: const Color(0xFF1F2325),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Icon(
                            Icons.chevron_left,
                            color: canGoPrev ? Colors.white : Colors.white24,
                            size: 20,
                          ),
                        ),
                      ),
                      GestureDetector(
                        onTap: !isToday
                            ? () => setState(() => _syncSelectedDayIndex())
                            : null,
                        child: Text(
                          hijriDateString,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      GestureDetector(
                        onTap: canGoNext
                            ? () => setState(() => _selectedDayIndex++)
                            : null,
                        child: Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: const Color(0xFF1F2325),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Icon(
                            Icons.chevron_right,
                            color: canGoNext ? Colors.white : Colors.white24,
                            size: 20,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  PrayerRow(
                    name: 'Fajr',
                    rawTime24: timings['Fajr'].toString(),
                    formattedTime: _formatTime(timings['Fajr'].toString()),
                    icon: Icons.nightlight_round,
                    iconColor: const Color(0xFF00B060),
                    isCurrent: isToday && widget.nextPrayerName == 'Fajr',
                    isObligatoryPrayer: true,
                    selectedDate: selectedDate,
                  ),
                  PrayerRow(
                    name: 'Sunrise',
                    rawTime24: timings['Sunrise'].toString(),
                    formattedTime: _formatTime(timings['Sunrise'].toString()),
                    icon: Icons.wb_twilight,
                    iconColor: const Color(0xFF00B060),
                    isCurrent: false,
                    isObligatoryPrayer: false,
                    selectedDate: selectedDate,
                  ),
                  PrayerRow(
                    name: 'Dhuhr',
                    rawTime24: timings['Dhuhr'].toString(),
                    formattedTime: _formatTime(timings['Dhuhr'].toString()),
                    icon: Icons.wb_sunny,
                    iconColor: Colors.tealAccent,
                    isCurrent: isToday && widget.nextPrayerName == 'Dhuhr',
                    isObligatoryPrayer: true,
                    selectedDate: selectedDate,
                  ),
                  PrayerRow(
                    name: 'Asr',
                    rawTime24: timings['Asr'].toString(),
                    formattedTime: _formatTime(timings['Asr'].toString()),
                    icon: Icons.sunny,
                    iconColor: Colors.lightBlueAccent,
                    isCurrent: isToday && widget.nextPrayerName == 'Asr',
                    isObligatoryPrayer: true,
                    selectedDate: selectedDate,
                  ),
                  PrayerRow(
                    name: 'Maghrib',
                    rawTime24: timings['Maghrib'].toString(),
                    formattedTime: _formatTime(timings['Maghrib'].toString()),
                    icon: Icons.wb_twilight,
                    iconColor: Colors.orangeAccent,
                    isCurrent: isToday && widget.nextPrayerName == 'Maghrib',
                    isObligatoryPrayer: true,
                    selectedDate: selectedDate,
                  ),
                  PrayerRow(
                    name: 'Isha',
                    rawTime24: timings['Isha'].toString(),
                    formattedTime: _formatTime(timings['Isha'].toString()),
                    icon: Icons.nights_stay,
                    iconColor: Colors.indigoAccent,
                    isCurrent: isToday && widget.nextPrayerName == 'Isha',
                    isObligatoryPrayer: true,
                    selectedDate: selectedDate,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class PrayerRow extends StatefulWidget {
  final String name;
  final String rawTime24;
  final String formattedTime;
  final IconData icon;
  final Color iconColor;
  final bool isCurrent;
  final bool isObligatoryPrayer;
  final DateTime selectedDate;

  const PrayerRow({
    super.key,
    required this.name,
    required this.rawTime24,
    required this.formattedTime,
    required this.icon,
    required this.iconColor,
    required this.isCurrent,
    this.isObligatoryPrayer = true,
    required this.selectedDate,
  });

  @override
  State<PrayerRow> createState() => _PrayerRowState();
}

class _PrayerRowState extends State<PrayerRow> {
  bool _isCompleted = false;

  @override
  void initState() {
    super.initState();
    _loadSavedStatus();
  }

  @override
  void didUpdateWidget(covariant PrayerRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedDate != widget.selectedDate) {
      _loadSavedStatus();
    }
  }

  String _todayStorageKey() {
    final d = widget.selectedDate;
    final dateStr =
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    return 'prayer_done_${dateStr}_${widget.name}';
  }

  Future<void> _loadSavedStatus() async {
    if (!widget.isObligatoryPrayer) return;
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _isCompleted = prefs.getBool(_todayStorageKey()) ?? false;
    });
  }

  bool _hasPrayerEntered() {
    try {
      final clean24 = widget.rawTime24.trim().split(' ').first;
      final parts = clean24.split(':');
      if (parts.length < 2) return false;
      final hour = int.parse(parts[0]);
      final minute = int.parse(parts[1]);

      final now = DateTime.now();
      final d = widget.selectedDate;
      final prayerDateTime = DateTime(d.year, d.month, d.day, hour, minute);
      return !now.isBefore(prayerDateTime);
    } catch (_) {
      return false;
    }
  }

  Future<void> _toggleTracker() async {
    if (!widget.isObligatoryPrayer) return;

    if (!_hasPrayerEntered()) {
      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF252A2D),
          content: Text(
            '${widget.name} is locked until ${widget.formattedTime}',
            style: const TextStyle(color: Colors.white),
          ),
          duration: const Duration(seconds: 2),
        ),
      );
      return;
    }

    final newValue = !_isCompleted;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_todayStorageKey(), newValue);
    if (!mounted) return;

    setState(() {
      _isCompleted = newValue;
    });

    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: const Color(0xFF00B060),
        content: Text(
          _isCompleted
              ? '${widget.name} marked as prayed'
              : '${widget.name} unchecked',
          style: const TextStyle(color: Colors.white),
        ),
        duration: const Duration(seconds: 1),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool canMark = widget.isObligatoryPrayer && _hasPrayerEntered();
    final bool showCompleted = canMark && _isCompleted;

    return GestureDetector(
      onTap: widget.isObligatoryPrayer ? _toggleTracker : null,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: widget.isCurrent
              ? const Color(0xFF162A1D)
              : const Color(0xFF1F2325),
          borderRadius: BorderRadius.circular(16),
          border: widget.isCurrent
              ? Border.all(
                  color: const Color(0xFF00B060).withValues(alpha: 0.45),
                  width: 1.5,
                )
              : null,
        ),
        child: Row(
          children: [
            Icon(widget.icon, color: widget.iconColor, size: 22),
            const SizedBox(width: 12),
            Text(
              widget.name,
              style: TextStyle(
                color: widget.isCurrent
                    ? const Color(0xFF00B060)
                    : Colors.white,
                fontSize: 16,
                fontWeight: widget.isCurrent
                    ? FontWeight.bold
                    : FontWeight.normal,
              ),
            ),
            const Spacer(),
            Text(
              widget.formattedTime,
              style: const TextStyle(color: Colors.white, fontSize: 16),
            ),
            const SizedBox(width: 16),
            if (!widget.isObligatoryPrayer)
              const SizedBox(
                width: 24,
                height: 24,
                child: Icon(
                  Icons.wb_sunny_outlined,
                  size: 16,
                  color: Colors.white38,
                ),
              )
            else
              Container(
                height: 24,
                width: 24,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: showCompleted
                      ? const Color(0xFF00B060)
                      : Colors.transparent,
                  border: Border.all(
                    color: showCompleted
                        ? const Color(0xFF00B060)
                        : canMark
                        ? Colors.grey.shade600
                        : Colors.white24,
                    width: 2,
                  ),
                ),
                child: showCompleted
                    ? const Icon(Icons.check, size: 16, color: Colors.white)
                    : !canMark
                    ? const Icon(
                        Icons.lock_outline,
                        size: 13,
                        color: Colors.white38,
                      )
                    : null,
              ),
          ],
        ),
      ),
    );
  }
}
