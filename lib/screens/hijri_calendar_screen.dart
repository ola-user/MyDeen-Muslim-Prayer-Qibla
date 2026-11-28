import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

class HijriDayEntry {
  final int gregorianDay;
  final String gregorianDate;
  final String weekdayShort;
  final String hijriDay;
  final int hijriMonthNumber;
  final String hijriMonthEn;
  final String hijriMonthAr;
  final String hijriYear;

  const HijriDayEntry({
    required this.gregorianDay,
    required this.gregorianDate,
    required this.weekdayShort,
    required this.hijriDay,
    required this.hijriMonthNumber,
    required this.hijriMonthEn,
    required this.hijriMonthAr,
    required this.hijriYear,
  });

  bool get isRamadan =>
      hijriMonthNumber == 9 || hijriMonthEn.toLowerCase().contains('rama');
}

class HijriCalendarScreen extends StatefulWidget {
  const HijriCalendarScreen({super.key});

  @override
  State<HijriCalendarScreen> createState() => _HijriCalendarScreenState();
}

class _HijriCalendarScreenState extends State<HijriCalendarScreen> {
  late DateTime _focusedMonth;
  List<HijriDayEntry> _days = <HijriDayEntry>[];
  Set<String> _fastedDates = <String>{};
  bool _isLoading = true;
  String _errorMessage = '';

  bool _isWhiteDay(String hijriDayStr) {
    final d = int.tryParse(hijriDayStr) ?? 0;
    return d == 13 || d == 14 || d == 15;
  }

  bool _hasDayArrived(HijriDayEntry day) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final entryDate = DateTime(
      _focusedMonth.year,
      _focusedMonth.month,
      day.gregorianDay,
    );
    return !entryDate.isAfter(today);
  }

  String _ordinalSuffix(int day) {
    if (day == 13) return '13th';
    if (day == 14) return '14th';
    if (day == 15) return '15th';
    return '${day}th';
  }

  String _formattedGregorianDate(HijriDayEntry day) {
    final date = DateTime(
      _focusedMonth.year,
      _focusedMonth.month,
      day.gregorianDay,
    );
    return DateFormat('EEEE, MMMM d, yyyy').format(date);
  }

  Future<void> _toggleFastedDate(HijriDayEntry day) async {
    if (!_hasDayArrived(day)) {
      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF252A2D),
          content: Text(
            'Locked until ${_formattedGregorianDate(day)} arrives',
            style: const TextStyle(color: Colors.white),
          ),
          duration: const Duration(seconds: 2),
        ),
      );
      return;
    }

    final prefs = await SharedPreferences.getInstance();
    final updated = Set<String>.from(_fastedDates);
    final isNowFasted = !updated.contains(day.gregorianDate);
    if (isNowFasted) {
      updated.add(day.gregorianDate);
    } else {
      updated.remove(day.gregorianDate);
    }
    await prefs.setStringList('fasted_dates_v1', updated.toList());
    if (!mounted) return;
    setState(() => _fastedDates = updated);

    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: const Color(0xFF00B060),
        content: Text(
          isNowFasted
              ? 'Logged fast for ${day.hijriDay} ${day.hijriMonthEn}'
              : 'Removed fast log for ${day.hijriDay} ${day.hijriMonthEn}',
          style: const TextStyle(color: Colors.white),
        ),
        duration: const Duration(seconds: 1),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _focusedMonth = DateTime(now.year, now.month, 1);
    _loadMonthCalendar();
  }

  Future<void> _loadMonthCalendar() async {
    setState(() {
      _isLoading = true;
      _errorMessage = '';
    });

    final month = _focusedMonth.month;
    final year = _focusedMonth.year;
    final cacheKey = 'hijri_cal_${year}_${month}_v1';

    try {
      final prefs = await SharedPreferences.getInstance();
      String? rawBody = prefs.getString(cacheKey);

      if (rawBody == null || rawBody.isEmpty) {
        final url = 'https://api.aladhan.com/v1/gToHCalendar/$month/$year';
        final response = await http.get(Uri.parse(url));
        if (response.statusCode != 200) {
          throw Exception('Server returned ${response.statusCode}');
        }
        rawBody = response.body;
        await prefs.setString(cacheKey, rawBody);
      }

      final Map<String, dynamic> decoded =
          json.decode(rawBody) as Map<String, dynamic>;
      final List<dynamic> dataList =
          (decoded['data'] as List<dynamic>?) ?? <dynamic>[];

      final List<HijriDayEntry> parsed = <HijriDayEntry>[];
      for (final raw in dataList) {
        final map = raw as Map<String, dynamic>;
        final greg = map['gregorian'] as Map<String, dynamic>;
        final hijri = map['hijri'] as Map<String, dynamic>;
        final gregWeekday = greg['weekday'] as Map<String, dynamic>;
        final hijriMonth = hijri['month'] as Map<String, dynamic>;

        parsed.add(
          HijriDayEntry(
            gregorianDay: int.tryParse((greg['day'] ?? '1').toString()) ?? 1,
            gregorianDate: (greg['date'] ?? '').toString(),
            weekdayShort: (gregWeekday['en'] ?? '').toString(),
            hijriDay: (hijri['day'] ?? '').toString(),
            hijriMonthNumber:
                int.tryParse((hijriMonth['number'] ?? '0').toString()) ?? 0,
            hijriMonthEn: (hijriMonth['en'] ?? '').toString(),
            hijriMonthAr: (hijriMonth['ar'] ?? '').toString(),
            hijriYear: (hijri['year'] ?? '').toString(),
          ),
        );
      }

      final savedFasts = prefs.getStringList('fasted_dates_v1') ?? <String>[];
      if (!mounted) return;
      setState(() {
        _days = parsed;
        _fastedDates = savedFasts.toSet();
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Could not load Hijri calendar. Check your internet connection and try again.';
        _isLoading = false;
      });
    }
  }

  void _changeMonth(int delta) {
    setState(() {
      _focusedMonth = DateTime(
        _focusedMonth.year,
        _focusedMonth.month + delta,
        1,
      );
    });
    _loadMonthCalendar();
  }

  int _leadingEmptyCells() {
    if (_days.isEmpty) return 0;
    final firstWeekday = DateTime(
      _focusedMonth.year,
      _focusedMonth.month,
      1,
    ).weekday;
    return firstWeekday % 7;
  }

  HijriDayEntry? get _todayEntry {
    if (_days.isEmpty) return null;
    final now = DateTime.now();
    if (now.year == _focusedMonth.year && now.month == _focusedMonth.month) {
      for (final d in _days) {
        if (d.gregorianDay == now.day) return d;
      }
    }
    return _days.first;
  }

  String get _hijriHeaderSpan {
    if (_days.isEmpty) return '';
    final first = _days.first;
    final last = _days.last;
    if (first.hijriMonthEn == last.hijriMonthEn) {
      return '${first.hijriMonthEn} ${first.hijriYear} AH';
    }
    return '${first.hijriMonthEn} / ${last.hijriMonthEn} ${last.hijriYear} AH';
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final isCurrentMonth =
        now.year == _focusedMonth.year && now.month == _focusedMonth.month;
    final highlightDay = _todayEntry;
    final whiteDays = _days.where((d) => _isWhiteDay(d.hijriDay)).toList();
    final leadingBlanks = _leadingEmptyCells();

    return Scaffold(
      backgroundColor: const Color(0xFF141718),
      appBar: AppBar(
        backgroundColor: const Color(0xFF1E3C2F),
        elevation: 0,
        iconTheme: const IconThemeData(color: Colors.white),
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Hijri Calendar',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            Text(
              'Hijri Dates & 3 White Fasting Days',
              style: TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ],
        ),
        actions: [
          if (!isCurrentMonth)
            TextButton(
              onPressed: () {
                setState(() {
                  _focusedMonth = DateTime(now.year, now.month, 1);
                });
                _loadMonthCalendar();
              },
              child: const Text(
                'Today',
                style: TextStyle(
                  color: Color(0xFF00B060),
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
        ],
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: Color(0xFF00B060)),
            )
          : _errorMessage.isNotEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _errorMessage,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white70),
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF00B060),
                      ),
                      onPressed: _loadMonthCalendar,
                      child: const Text(
                        'Retry',
                        style: TextStyle(color: Colors.white),
                      ),
                    ),
                  ],
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (highlightDay != null)
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF1E3C2F), Color(0xFF0F2018)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: const Color(0xFF00B060).withValues(alpha: 0.4),
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                isCurrentMonth
                                    ? "TODAY'S HIJRI DATE"
                                    : 'MONTH START HIJRI DATE',
                                style: const TextStyle(
                                  color: Color(0xFF00B060),
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 1.0,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                '${highlightDay.hijriDay} ${highlightDay.hijriMonthEn} ${highlightDay.hijriYear} AH',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 20,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                _formattedGregorianDate(highlightDay),
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          highlightDay.hijriMonthAr,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 26,
                            fontFamily: 'Amiri',
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1F2325),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          IconButton(
                            icon: const Icon(
                              Icons.chevron_left_rounded,
                              color: Colors.white,
                            ),
                            onPressed: () => _changeMonth(-1),
                          ),
                          Column(
                            children: [
                              Text(
                                DateFormat('MMMM yyyy').format(_focusedMonth),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                _hijriHeaderSpan,
                                style: const TextStyle(
                                  color: Color(0xFF00B060),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                          IconButton(
                            icon: const Icon(
                              Icons.chevron_right_rounded,
                              color: Colors.white,
                            ),
                            onPressed: () => _changeMonth(1),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children:
                            const [
                                  'Sun',
                                  'Mon',
                                  'Tue',
                                  'Wed',
                                  'Thu',
                                  'Fri',
                                  'Sat',
                                ]
                                .map(
                                  (dayName) => Expanded(
                                    child: Center(
                                      child: Text(
                                        dayName,
                                        style: TextStyle(
                                          color: dayName == 'Fri'
                                              ? const Color(0xFF00B060)
                                              : Colors.white54,
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                  ),
                                )
                                .toList(),
                      ),
                      const SizedBox(height: 10),
                      GridView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: leadingBlanks + _days.length,
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 7,
                              mainAxisSpacing: 6,
                              crossAxisSpacing: 6,
                              childAspectRatio: 0.88,
                            ),
                        itemBuilder: (context, index) {
                          if (index < leadingBlanks) {
                            return const SizedBox.shrink();
                          }
                          final day = _days[index - leadingBlanks];
                          final isToday =
                              isCurrentMonth && day.gregorianDay == now.day;
                          final isWhite = _isWhiteDay(day.hijriDay);
                          final hasArrived = _hasDayArrived(day);
                          final isFasted =
                              hasArrived &&
                              _fastedDates.contains(day.gregorianDate);

                          return GestureDetector(
                            onTap: () => _toggleFastedDate(day),
                            child: Container(
                              decoration: BoxDecoration(
                                color: isToday
                                    ? const Color(0xFF00B060)
                                    : isWhite
                                    ? const Color(0xFF00B060)
                                          .withValues(alpha: 0.16)
                                    : const Color(0xFF282D30),
                                borderRadius: BorderRadius.circular(10),
                                border: isWhite && !isToday
                                    ? Border.all(
                                        color: const Color(0xFF00B060),
                                        width: 1.2,
                                      )
                                    : null,
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    '${day.gregorianDay}',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 13,
                                      fontWeight: isToday || isWhite
                                          ? FontWeight.bold
                                          : FontWeight.w500,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    day.hijriDay,
                                    style: TextStyle(
                                      color: isToday
                                          ? Colors.white
                                          : isWhite
                                          ? const Color(0xFF00B060)
                                          : Colors.white54,
                                      fontSize: 10,
                                      fontWeight: isWhite
                                          ? FontWeight.bold
                                          : FontWeight.normal,
                                    ),
                                  ),
                                  if (isFasted)
                                    Container(
                                      margin: const EdgeInsets.only(top: 2),
                                      width: 5,
                                      height: 5,
                                      decoration: BoxDecoration(
                                        color: isToday
                                            ? Colors.white
                                            : const Color(0xFF00B060),
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 14),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(
                              color: const Color(0xFF00B060)
                                  .withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(
                                color: const Color(0xFF00B060),
                                width: 1.2,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          const Text(
                            '3 White Fasting Days (13, 14, 15)',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                            ),
                          ),
                          const SizedBox(width: 16),
                          Container(
                            width: 7,
                            height: 7,
                            decoration: const BoxDecoration(
                              color: Color(0xFF00B060),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          const Text(
                            'Fasted',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (highlightDay != null)
                  RamadanTodaySection(
                    isRamadanToday: isCurrentMonth && highlightDay.isRamadan,
                    hijriDay: int.tryParse(highlightDay.hijriDay) ?? 1,
                    hijriYear: highlightDay.hijriYear,
                    debugForceShow: false,
                  ),
                const SizedBox(height: 20),
                const Text(
                  '3 WHITE FASTING DAYS (AYYAM AL-BEED)',
                  style: TextStyle(
                    color: Color(0xFF00B060),
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.0,
                  ),
                ),
                const SizedBox(height: 10),
                if (whiteDays.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1F2325),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: const Text(
                      'No 13th, 14th, or 15th Hijri dates fall inside this Gregorian month. Swipe to the next or previous month.',
                      style: TextStyle(color: Colors.white70, fontSize: 13),
                    ),
                  )
                else
                  ...whiteDays.map((day) {
                    final hijriNum = int.tryParse(day.hijriDay) ?? 13;
                    final hasArrived = _hasDayArrived(day);
                    final isFasted =
                        hasArrived && _fastedDates.contains(day.gregorianDate);

                    return GestureDetector(
                      onTap: () => _toggleFastedDate(day),
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1F2325),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: const Color(0xFF00B060)
                                .withValues(alpha: 0.35),
                          ),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 46,
                              height: 46,
                              decoration: BoxDecoration(
                                color: const Color(0xFF00B060)
                                    .withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: const Color(0xFF00B060),
                                ),
                              ),
                              child: Center(
                                child: Text(
                                  day.hijriDay,
                                  style: const TextStyle(
                                    color: Color(0xFF00B060),
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${_ordinalSuffix(hijriNum)} ${day.hijriMonthEn} ${day.hijriYear} AH',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 15,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Gregorian: ${_formattedGregorianDate(day)}',
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 13,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Container(
                              width: 28,
                              height: 28,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: isFasted
                                    ? const Color(0xFF00B060)
                                    : Colors.transparent,
                                border: Border.all(
                                  color: isFasted
                                      ? const Color(0xFF00B060)
                                      : hasArrived
                                      ? Colors.white54
                                      : Colors.white24,
                                  width: 1.8,
                                ),
                              ),
                              child: isFasted
                                  ? const Icon(
                                      Icons.check,
                                      size: 16,
                                      color: Colors.white,
                                    )
                                  : !hasArrived
                                  ? const Icon(
                                      Icons.lock_outline,
                                      size: 14,
                                      color: Colors.white38,
                                    )
                                  : null,
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
              ],
            ),
    );
  }
}

class RamadanTodaySection extends StatefulWidget {
  final bool isRamadanToday;
  final int hijriDay;
  final String hijriYear;
  final bool debugForceShow;

  const RamadanTodaySection({
    super.key,
    required this.isRamadanToday,
    required this.hijriDay,
    required this.hijriYear,
    this.debugForceShow = false,
  });

  @override
  State<RamadanTodaySection> createState() => _RamadanTodaySectionState();
}

class _RamadanTodaySectionState extends State<RamadanTodaySection> {
  String _suhoorTime12 = '--:-- AM';
  String _iftarTime12 = '--:-- PM';
  String _statusMessage = 'Loading fasting schedule...';
  bool _isLoading = true;

  bool get _shouldDisplay => widget.debugForceShow || widget.isRamadanToday;

  @override
  void initState() {
    super.initState();
    if (_shouldDisplay) {
      _loadFastingTimings();
    }
  }

  @override
  void didUpdateWidget(covariant RamadanTodaySection oldWidget) {
    super.didUpdateWidget(oldWidget);
    final wasVisible = oldWidget.debugForceShow || oldWidget.isRamadanToday;
    if (!wasVisible && _shouldDisplay) {
      _loadFastingTimings();
    }
  }

  Future<void> _loadFastingTimings() async {
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now();
    final todayKey = DateFormat('yyyy-MM-dd').format(now);

    final cachedDate = prefs.getString('ramadan_fasting_date');
    final cachedFajr = prefs.getString('ramadan_fasting_fajr');
    final cachedMaghrib = prefs.getString('ramadan_fasting_maghrib');

    if (cachedDate == todayKey && cachedFajr != null && cachedMaghrib != null) {
      _updateTimingsUI(cachedFajr, cachedMaghrib);
    }

    try {
      final double lat =
          prefs.getDouble('latitude') ?? prefs.getDouble('lat') ?? 6.5244;
      final double lng =
          prefs.getDouble('longitude') ?? prefs.getDouble('lng') ?? 3.3792;
      final int method =
          prefs.getInt('calculation_method') ?? prefs.getInt('method') ?? 3;
      final String apiDate = DateFormat('dd-MM-yyyy').format(now);

      final uri = Uri.parse(
        'https://api.aladhan.com/v1/timings/$apiDate'
        '?latitude=$lat&longitude=$lng&method=$method',
      );

      final response = await http.get(uri).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        final decoded = json.decode(response.body) as Map<String, dynamic>;
        final timings = decoded['data']['timings'] as Map<String, dynamic>;
        final rawFajr = timings['Fajr'].toString().split(' ').first;
        final rawMaghrib = timings['Maghrib'].toString().split(' ').first;

        await prefs.setString('ramadan_fasting_date', todayKey);
        await prefs.setString('ramadan_fasting_fajr', rawFajr);
        await prefs.setString('ramadan_fasting_maghrib', rawMaghrib);

        _updateTimingsUI(rawFajr, rawMaghrib);
      }
    } catch (_) {
      if (mounted && _isLoading) {
        setState(() {
          _isLoading = false;
          _statusMessage = 'Ramadan Mubarak';
        });
      }
    }
  }

  void _updateTimingsUI(String rawFajr24, String rawMaghrib24) {
    final now = DateTime.now();
    final fajrDt = _parseTimeToday(now, rawFajr24);
    final maghribDt = _parseTimeToday(now, rawMaghrib24);
    if (fajrDt == null || maghribDt == null) return;

    String status;
    if (now.isBefore(fajrDt)) {
      status = 'Suhoor Window • Stop eating before Fajr';
    } else if (now.isBefore(maghribDt)) {
      final diff = maghribDt.difference(now);
      status =
          'Fasting Now • Break fast in ${diff.inHours}h ${diff.inMinutes.remainder(60)}m';
    } else {
      status = 'Iftar Time • Evening fast broken';
    }

    if (!mounted) return;
    setState(() {
      _suhoorTime12 = DateFormat('h:mm a').format(fajrDt);
      _iftarTime12 = DateFormat('h:mm a').format(maghribDt);
      _statusMessage = status;
      _isLoading = false;
    });
  }

  DateTime? _parseTimeToday(DateTime base, String hhMm) {
    final parts = hhMm.split(':');
    if (parts.length < 2) return null;
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null) return null;
    return DateTime(base.year, base.month, base.day, h, m);
  }

  @override
  Widget build(BuildContext context) {
    if (!_shouldDisplay) {
      return const SizedBox.shrink();
    }

    final displayDay = widget.isRamadanToday ? widget.hijriDay : 1;

    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF1F2325),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: const Color(0xFF00B060).withValues(alpha: 0.45),
          width: 1.2,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF00B060).withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.nights_stay_rounded,
                  color: Color(0xFF00B060),
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Today is Ramadan',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Ramadan $displayDay, ${widget.hijriYear} AH',
                      style: const TextStyle(
                        color: Color(0xFF00B060),
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFF5B041).withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Text(
                  'Fasting',
                  style: TextStyle(
                    color: Color(0xFFF5B041),
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _buildTimingBox(
                  icon: Icons.wb_twilight_rounded,
                  iconColor: const Color(0xFF00B060),
                  label: 'Suhoor (Morning)',
                  sublabel: 'Stop before Fajr',
                  time: _isLoading ? '...' : _suhoorTime12,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildTimingBox(
                  icon: Icons.wb_sunny_outlined,
                  iconColor: const Color(0xFFF5B041),
                  label: 'Break Fast (Evening)',
                  sublabel: 'Iftar at Maghrib',
                  time: _isLoading ? '...' : _iftarTime12,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFF141718),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              _statusMessage,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTimingBox({
    required IconData icon,
    required Color iconColor,
    required String label,
    required String sublabel,
    required String time,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF141718),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: iconColor, size: 16),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            time,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 17,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            sublabel,
            style: const TextStyle(color: Colors.white38, fontSize: 11),
          ),
        ],
      ),
    );
  }
}
