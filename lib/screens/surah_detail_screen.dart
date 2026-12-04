import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/surah.dart';
import '../services/api_service.dart';
import '../services/global_audio_service.dart';

class SurahDetailScreen extends StatefulWidget {
  final Surah surah;
  final int? initialVerseNumber;
  final bool isFromLastPlayed;

  const SurahDetailScreen({
    super.key,
    required this.surah,
    this.initialVerseNumber,
    this.isFromLastPlayed = false,
  });

  @override
  State<SurahDetailScreen> createState() => _SurahDetailScreenState();
}

class _SurahDetailScreenState extends State<SurahDetailScreen> {
  final GlobalAudioService _audio = GlobalAudioService.instance;
  final ApiService _apiService = ApiService();
  final List<TapGestureRecognizer> _recognizers = [];
  final ScrollController _listScrollController = ScrollController();
  final ScrollController _mushafScrollController = ScrollController();

  PageController? _surahPageController;
  List<Surah> _surahs = [];
  final Map<int, List<dynamic>> _pageVerses = {};
  final Map<String, GlobalKey> _verseKeys = {};
  final Map<String, GlobalKey> _mushafPageKeys = {};
  int _activePageIndex = 0;
  int _lastPlayingSurahNumber = 1;
  int _lastAutoScrolledVerseIndex = -1;

  int? _selectedVerseIndex;
  int? _highlightedLastPlayedIndex;
  bool _isMushafMode = false;
  bool _isLoadingVerses = true;
  String? _loadError;
  bool _isProgrammaticSwipe = false;
  bool _isCurrentSurahDownloaded = false;
  int? _pendingInitialVerse;

  int _currentJuz = 1;
  int _currentHizb = 1;

  Timer? _saveReadDebounceTimer;
  String? _latestReadSurahName;
  int? _latestReadSurahNumber;
  int? _latestReadVerseNumber;

  String _keyId(int surahNum, int verseIndex) => '${surahNum}_$verseIndex';

  Surah _getSurahByNumber(int surahNumber) {
    if (_surahs.length >= surahNumber && surahNumber >= 1) {
      return _surahs[surahNumber - 1];
    }
    if (widget.surah.number == surahNumber) {
      return widget.surah;
    }
    return Surah.fromJson({
      'number': surahNumber,
      'name': 'سورة $surahNumber',
      'englishName': 'Surah $surahNumber',
      'englishNameTranslation': '',
    });
  }

  @override
  void initState() {
    super.initState();
    _activePageIndex = widget.surah.number - 1;
    _lastPlayingSurahNumber = _audio.currentSurahNumber;
    _pendingInitialVerse = widget.initialVerseNumber;
    _surahPageController = PageController(initialPage: _activePageIndex);
    _loadViewPreference();
    _audio.addListener(_onAudioChanged);
    _initSurahListAndPage();
  }

  Future<void> _initSurahListAndPage() async {
    if (_audio.allSurahs.isEmpty) {
      try {
        _audio.allSurahs = await _apiService.getSurahs();
      } catch (_) {}
    }
    _surahs = _audio.allSurahs;

    List<dynamic> verses = [];
    try {
      verses = await _audio.fetchVersesForSurah(widget.surah.number);
      _loadError = null;
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isLoadingVerses = false;
        _loadError = 'Connect to the internet once to read or download this Surah offline.';
      });
      return;
    }

    _pageVerses[widget.surah.number] = verses;
    _syncJuzHizbFromVerses(verses, _pendingInitialVerse ?? 1);

    if (widget.isFromLastPlayed && verses.isNotEmpty) {
      final targetVerse = _pendingInitialVerse ?? 1;
      final targetIndex = (targetVerse - 1).clamp(0, verses.length - 1);
      _highlightedLastPlayedIndex = targetIndex;

      if (!_audio.isPlaying) {
        await _audio.prepareSurahAtVerse(widget.surah, verses, targetIndex);
      }
    } else {
      if (!_audio.isPlaying) {
        await _audio.loadSurah(widget.surah, autoPlay: false);
      }
      final startVerse = _pendingInitialVerse ?? 1;
      _recordLastRead(widget.surah, startVerse, immediate: true);
    }

    if (!mounted) return;
    setState(() {
      _isLoadingVerses = false;
    });
    _refreshOfflineStatus();

    if (_pendingInitialVerse != null && verses.isNotEmpty) {
      final targetVerse = _pendingInitialVerse!;
      _pendingInitialVerse = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _jumpToVerse(widget.surah.number, targetVerse, verses);
      });
    }
  }

  void _syncJuzHizbFromVerses(List<dynamic> verses, int verseNumber) {
    if (verses.isEmpty) return;
    final idx = (verseNumber - 1).clamp(0, verses.length - 1);
    final v = verses[idx];
    _currentJuz = (v['juz'] as int?) ?? 1;
    _currentHizb = (v['hizb'] as int?) ?? 1;
  }

  void _jumpToVerse(int surahNum, int verseNumber, List<dynamic> verses) {
    final totalVerses = verses.length;
    if (!mounted || totalVerses <= 0) return;
    final targetIndex = (verseNumber - 1).clamp(0, totalVerses - 1);
    final keyStr = _keyId(surahNum, targetIndex);

    if (_isMushafMode) {
      if (!_mushafScrollController.hasClients) return;
      final mushafPageNum = (verses[targetIndex]['page'] as int?) ?? 1;
      final pageKeyStr = '${surahNum}_p_$mushafPageNum';
      final existingCtx = _mushafPageKeys[pageKeyStr]?.currentContext;
      if (existingCtx != null && existingCtx.mounted) {
        Scrollable.ensureVisible(
          existingCtx,
          alignment: 0.15,
          duration: const Duration(milliseconds: 250),
        );
        return;
      }
      final maxScroll = _mushafScrollController.position.maxScrollExtent;
      final ratio = totalVerses > 1 ? targetIndex / (totalVerses - 1) : 0.0;
      _mushafScrollController.jumpTo((ratio * maxScroll).clamp(0.0, maxScroll));

      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = _mushafPageKeys[pageKeyStr]?.currentContext;
        if (ctx != null && ctx.mounted) {
          Scrollable.ensureVisible(
            ctx,
            alignment: 0.15,
            duration: const Duration(milliseconds: 250),
          );
        }
      });
    } else {
      if (!_listScrollController.hasClients) return;
      final existingCtx = _verseKeys[keyStr]?.currentContext;
      if (existingCtx != null && existingCtx.mounted) {
        Scrollable.ensureVisible(
          existingCtx,
          alignment: 0.15,
          duration: const Duration(milliseconds: 250),
        );
        return;
      }
      final maxScroll = _listScrollController.position.maxScrollExtent;
      final estimatedOffset = (targetIndex * 165.0).clamp(0.0, maxScroll);
      _listScrollController.jumpTo(estimatedOffset);

      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = _verseKeys[keyStr]?.currentContext;
        if (ctx != null && ctx.mounted) {
          Scrollable.ensureVisible(
            ctx,
            alignment: 0.15,
            duration: const Duration(milliseconds: 250),
          );
        }
      });
    }
  }

  void _recordLastRead(
    Surah surah,
    int verseNumberInSurah, {
    bool immediate = false,
  }) {
    _latestReadSurahName = surah.englishName;
    _latestReadSurahNumber = surah.number;
    _latestReadVerseNumber = verseNumberInSurah;

    _saveReadDebounceTimer?.cancel();
    if (immediate) {
      _flushLastReadToPrefs();
    } else {
      _saveReadDebounceTimer = Timer(
        const Duration(milliseconds: 300),
        _flushLastReadToPrefs,
      );
    }
  }

  Future<void> _flushLastReadToPrefs() async {
    final name = _latestReadSurahName;
    final surahNum = _latestReadSurahNumber;
    final verseNum = _latestReadVerseNumber;
    if (name == null || surahNum == null || verseNum == null) return;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('lastReadSurah', name);
    await prefs.setString('lastReadVerse', '$surahNum:$verseNum');
    await prefs.setInt('lastReadSurahNumber', surahNum);
    await prefs.setInt('lastReadVerseNumber', verseNum);
  }

  void _handleScrollReadingProgress(List<dynamic> verses, Surah viewedSurah) {
    if (verses.isEmpty) return;

    if (_isMushafMode) {
      if (!_mushafScrollController.hasClients) return;
      final maxScroll = _mushafScrollController.position.maxScrollExtent;
      final ratio = maxScroll <= 0
          ? 0.0
          : (_mushafScrollController.offset / maxScroll).clamp(0.0, 1.0);
      final idx = (ratio * (verses.length - 1)).round().clamp(
        0,
        verses.length - 1,
      );
      final verse = verses[idx];
      final verseNum = verse['numberInSurah'] as int;
      _recordLastRead(viewedSurah, verseNum);

      final newJuz = (verse['juz'] as int?) ?? _currentJuz;
      final newHizb = (verse['hizb'] as int?) ?? _currentHizb;
      if (newJuz != _currentJuz || newHizb != _currentHizb) {
        setState(() {
          _currentJuz = newJuz;
          _currentHizb = newHizb;
        });
      }
    } else {
      int? topVisibleVerseNum;
      double bestTop = double.infinity;
      final prefix = '${viewedSurah.number}_';

      for (final entry in _verseKeys.entries) {
        if (!entry.key.startsWith(prefix)) continue;
        final ctx = entry.value.currentContext;
        if (ctx == null || !ctx.mounted) continue;
        final renderObj = ctx.findRenderObject();
        if (renderObj is! RenderBox || !renderObj.hasSize) continue;

        final topY = renderObj.localToGlobal(Offset.zero).dy;
        final bottomY = topY + renderObj.size.height;

        if (bottomY > 110 && topY < bestTop) {
          bestTop = topY;
          final idx = int.tryParse(entry.key.substring(prefix.length)) ?? -1;
          if (idx >= 0 && idx < verses.length) {
            topVisibleVerseNum = verses[idx]['numberInSurah'] as int;
          }
        }
      }

      if (topVisibleVerseNum != null) {
        _recordLastRead(viewedSurah, topVisibleVerseNum);
      }
    }
  }

  Future<void> _refreshOfflineStatus() async {
    final surahNum = _activePageIndex + 1;
    final downloaded = await _audio.isSurahDownloaded(surahNum);
    if (!mounted || (_activePageIndex + 1) != surahNum) return;
    setState(() {
      _isCurrentSurahDownloaded = downloaded;
    });
  }

  void _onAudioChanged() {
    if (!mounted) return;

    if (_audio.isPlaying && _highlightedLastPlayedIndex != null) {
      _highlightedLastPlayedIndex = null;
    }

    final audioPageIdx = _audio.currentSurahNumber - 1;
    if (_audio.currentSurahNumber != _lastPlayingSurahNumber &&
        _activePageIndex == _lastPlayingSurahNumber - 1 &&
        audioPageIdx >= 0 &&
        audioPageIdx < 114 &&
        _surahPageController?.hasClients == true) {
      _activePageIndex = audioPageIdx;
      _isProgrammaticSwipe = true;
      _surahPageController
          ?.animateToPage(
            audioPageIdx,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeInOut,
          )
          .then((_) {
            if (mounted) {
              setState(() {
                _isProgrammaticSwipe = false;
              });
            } else {
              _isProgrammaticSwipe = false;
            }
          });
    }
    _lastPlayingSurahNumber = _audio.currentSurahNumber;

    // Auto-scroll smoothly to the currently playing verse
    if (_audio.activeMode == 'quran' &&
        _audio.isPlaying &&
        _audio.currentSurahNumber == (_activePageIndex + 1) &&
        _audio.currentVerseIndex != _lastAutoScrolledVerseIndex) {
      _lastAutoScrolledVerseIndex = _audio.currentVerseIndex;
      final verses = _pageVerses[_audio.currentSurahNumber] ?? [];
      if (verses.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            _jumpToVerse(
              _audio.currentSurahNumber,
              _audio.currentVerseIndex + 1,
              verses,
            );
          }
        });
      }
    }

    setState(() {});
  }

  Future<void> _onSurahSwiped(int pageIndex) async {
    _lastAutoScrolledVerseIndex = -1;
    setState(() {
      _activePageIndex = pageIndex;
      _selectedVerseIndex = null;
      _highlightedLastPlayedIndex = null;
    });

    final targetSurah = _getSurahByNumber(pageIndex + 1);
    _recordLastRead(targetSurah, 1, immediate: true);

    if (!_pageVerses.containsKey(targetSurah.number)) {
      setState(() {
        _isLoadingVerses = true;
        _loadError = null;
      });
      try {
        final verses = await _audio.fetchVersesForSurah(targetSurah.number);
        _pageVerses[targetSurah.number] = verses;
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _isLoadingVerses = false;
          _loadError = 'Connect to the internet once to read or download this Surah offline.';
        });
        return;
      }
    }

    final loadedVerses = _pageVerses[targetSurah.number] ?? [];
    _syncJuzHizbFromVerses(loadedVerses, 1);

    if (!_isProgrammaticSwipe && !_audio.isPlaying) {
      await _audio.loadSurah(targetSurah, autoPlay: false);
    }

    if (!mounted) return;
    setState(() {
      _isLoadingVerses = false;
    });
    _refreshOfflineStatus();
  }

  Future<void> _loadViewPreference() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _isMushafMode = prefs.getBool('quranMushafMode') ?? false;
    });
  }

  Future<void> _toggleViewMode() async {
    final nextMode = !_isMushafMode;
    setState(() {
      _isMushafMode = nextMode;
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('quranMushafMode', nextMode);
  }

  Future<void> _showReciterAndLanguageSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1A1E20),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (modalContext, setModalState) {
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Quran Reciter & Audio Mode',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      'SELECT RECITER',
                      style: TextStyle(
                        color: Color(0xFF00B060),
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.0,
                      ),
                    ),
                    const SizedBox(height: 6),
                    ...GlobalAudioService.reciters.entries.map((entry) {
                      final isSelected = _audio.selectedReciterId == entry.key;
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          isSelected
                              ? Icons.radio_button_checked
                              : Icons.radio_button_off,
                          color: isSelected
                              ? const Color(0xFF00B060)
                              : Colors.white54,
                        ),
                        title: Text(
                          entry.value['name']!,
                          style: TextStyle(
                            color: isSelected ? Colors.white : Colors.white70,
                            fontWeight: isSelected
                                ? FontWeight.bold
                                : FontWeight.normal,
                          ),
                        ),
                        onTap: () async {
                          await _audio.setReciter(entry.key);
                          setModalState(() {});
                          await _refreshOfflineStatus();
                        },
                      );
                    }),
                    const Divider(color: Colors.white12),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      activeThumbColor: const Color(0xFF00B060),
                      title: const Text(
                        'Arabic + English (Verse by Verse)',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        _audio.includeEnglishAudio
                            ? 'Plays Arabic verse followed by English translation'
                            : 'Plays Arabic recitation only',
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 12,
                        ),
                      ),
                      value: _audio.includeEnglishAudio,
                      onChanged: (val) async {
                        await _audio.setIncludeEnglishAudio(val);
                        setModalState(() {});
                        await _refreshOfflineStatus();
                      },
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _showVerseMenu(
    BuildContext context,
    int index,
    Offset tapPosition,
  ) async {
    final viewedSurah = _getSurahByNumber(_activePageIndex + 1);
    final verses = _pageVerses[viewedSurah.number] ?? [];
    if (index >= 0 && index < verses.length) {
      _recordLastRead(
        viewedSurah,
        verses[index]['numberInSurah'] as int,
        immediate: true,
      );
    }

    setState(() {
      _selectedVerseIndex = index;
      _highlightedLastPlayedIndex = null;
    });

    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;

    final choice = await showMenu<String>(
      context: context,
      color: const Color(0xFF252729),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      position: RelativeRect.fromRect(
        Rect.fromLTWH(tapPosition.dx, tapPosition.dy + 8, 1, 1),
        Offset.zero & overlay.size,
      ),
      items: const [
        PopupMenuItem<String>(
          value: 'play_from_here',
          child: Row(
            children: [
              Icon(Icons.play_arrow, color: Colors.white, size: 22),
              SizedBox(width: 12),
              Text(
                'Play continuously from here',
                style: TextStyle(color: Colors.white, fontSize: 15),
              ),
            ],
          ),
        ),
        PopupMenuItem<String>(
          value: 'repeat_ayah',
          child: Row(
            children: [
              Icon(Icons.repeat_one, color: Colors.white, size: 22),
              SizedBox(width: 12),
              Text(
                'Repeat selected Ayah',
                style: TextStyle(color: Colors.white, fontSize: 15),
              ),
            ],
          ),
        ),
      ],
    );

    if (!mounted) return;

    if (choice == 'play_from_here') {
      await _audio.playSurahFromVerse(
        viewedSurah,
        verses,
        index,
        repeatSingle: false,
      );
    } else if (choice == 'repeat_ayah') {
      await _audio.playSurahFromVerse(
        viewedSurah,
        verses,
        index,
        repeatSingle: true,
      );
    }

    if (mounted) {
      setState(() {
        _selectedVerseIndex = null;
      });
    }
  }

  void _clearRecognizers() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  String _toArabicDigits(int number) {
    const arabicDigits = ['٠', '١', '٢', '٣', '٤', '٥', '٦', '٧', '٨', '٩'];
    return number
        .toString()
        .split('')
        .map((d) => arabicDigits[int.parse(d)])
        .join();
  }

  String _stripBismillahPrefix(String rawText, int surahNum, int verseNum) {
    final text = rawText.replaceFirst('\uFEFF', '').trim();
    if (surahNum == 1 || surahNum == 9 || verseNum != 1) {
      return text;
    }

    const targetLetters = 'بسم الله الرحمن الرحيم';
    final buffer = StringBuffer();
    int matchedCutIndex = -1;

    for (int i = 0; i < text.length; i++) {
      final code = text.codeUnitAt(i);
      final isDiacriticOrTatweel =
          (code >= 0x0610 && code <= 0x061A) ||
          (code >= 0x064B && code <= 0x065F) ||
          code == 0x0670 ||
          (code >= 0x06D6 && code <= 0x06ED) ||
          code == 0x0640 ||
          code == 0xFEFF;
      if (isDiacriticOrTatweel) {
        continue;
      }

      final normalizedChar = code == 0x0671 ? 'ا' : text[i];
      buffer.write(normalizedChar);

      final current = buffer.toString();
      if (!targetLetters.startsWith(current)) {
        return text;
      }
      if (current == targetLetters) {
        matchedCutIndex = i + 1;
        break;
      }
    }

    if (matchedCutIndex == -1) {
      return text;
    }

    while (matchedCutIndex < text.length) {
      final code = text.codeUnitAt(matchedCutIndex);
      final isTrailingMarkOrSpace =
          (code >= 0x0610 && code <= 0x061A) ||
          (code >= 0x064B && code <= 0x065F) ||
          code == 0x0670 ||
          (code >= 0x06D6 && code <= 0x06ED) ||
          code == 0x0640 ||
          text[matchedCutIndex].trim().isEmpty;
      if (!isTrailingMarkOrSpace) {
        break;
      }
      matchedCutIndex++;
    }

    return text.substring(matchedCutIndex).trim();
  }

  String _shortArabicSurahName(String fullArabicName) {
    return fullArabicName
        .replaceFirst('سُورَةُ ', '')
        .replaceFirst('سورة ', '')
        .trim();
  }

  @override
  void dispose() {
    _saveReadDebounceTimer?.cancel();
    _flushLastReadToPrefs();
    _listScrollController.dispose();
    _mushafScrollController.dispose();
    _clearRecognizers();
    _surahPageController?.dispose();
    _audio.removeListener(_onAudioChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final viewedSurah = _getSurahByNumber(_activePageIndex + 1);
    final surahNum = viewedSurah.number;
    final surahEnglish = viewedSurah.englishName;
    final surahArabic = viewedSurah.name;

    return Scaffold(
      backgroundColor: const Color(0xFF121212),
      appBar: AppBar(
        backgroundColor: const Color(0xFF1A1A1A),
        elevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _isMushafMode ? '$surahArabic ▾' : '$surahEnglish ▾',
              style: const TextStyle(color: Colors.white, fontSize: 18),
            ),
            Text(
              'Surah $surahNum • Swipe to change Surah',
              style: const TextStyle(color: Colors.grey, fontSize: 12),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: _isMushafMode
                ? 'Switch to Arabic + English'
                : 'Switch to Quran Format',
            icon: Icon(
              _isMushafMode ? Icons.translate : Icons.menu_book_rounded,
              color: _isMushafMode ? Colors.greenAccent : Colors.white,
            ),
            onPressed: _toggleViewMode,
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: PageView.builder(
              controller: _surahPageController,
              reverse: true,
              itemCount: 114,
              onPageChanged: _onSurahSwiped,
              itemBuilder: (context, pageIndex) {
                final pageSurah = _getSurahByNumber(pageIndex + 1);
                final verses = _pageVerses[pageSurah.number] ?? [];
                if (_loadError != null && verses.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.wifi_off_rounded,
                            color: Colors.white54,
                            size: 40,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            _loadError!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 15,
                            ),
                          ),
                          const SizedBox(height: 16),
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF00B060),
                              foregroundColor: Colors.white,
                            ),
                            onPressed: () {
                              setState(() {
                                _isLoadingVerses = true;
                                _loadError = null;
                              });
                              _onSurahSwiped(pageIndex);
                            },
                            child: const Text('Retry'),
                          ),
                        ],
                      ),
                    ),
                  );
                }
                if ((_isLoadingVerses && verses.isEmpty) || verses.isEmpty) {
                  return const Center(
                    child: CircularProgressIndicator(color: Colors.green),
                  );
                }

                return _isMushafMode
                    ? _buildMushafView(
                        pageSurah.number,
                        pageSurah.name,
                        verses,
                        pageSurah,
                      )
                    : _buildTranslationListView(
                        pageSurah.number,
                        verses,
                        pageSurah,
                      );
              },
            ),
          ),
          _buildBottomPlayer(_audio.currentSurahEnglish),
        ],
      ),
    );
  }

  Widget _buildMushafView(
    int surahNum,
    String surahArabic,
    List<dynamic> verses,
    Surah viewedSurah,
  ) {
    _clearRecognizers();

    final Map<int, List<int>> pageGroups = {};
    final List<int> orderedPages = [];
    for (int i = 0; i < verses.length; i++) {
      final p = (verses[i]['page'] as int?) ?? 1;
      if (!pageGroups.containsKey(p)) {
        pageGroups[p] = [];
        orderedPages.add(p);
      }
      pageGroups[p]!.add(i);
    }

    final firstVerse = verses.first;
    final isCurrentViewed =
        viewedSurah.number == _getSurahByNumber(_activePageIndex + 1).number;
    final headerJuz = isCurrentViewed
        ? _currentJuz
        : ((firstVerse['juz'] as int?) ?? 1);
    final headerHizb = isCurrentViewed
        ? _currentHizb
        : ((firstVerse['hizb'] as int?) ?? 1);

    return Container(
      color: const Color(0xFF141414),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Juz $headerJuz, Hizb $headerHizb',
                  style: const TextStyle(
                    color: Color(0xFF9E9E9E),
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Row(
                  children: [
                    Text(
                      _shortArabicSurahName(surahArabic),
                      style: const TextStyle(
                        color: Color(0xFFBDBDBD),
                        fontSize: 15,
                        fontFamily: 'Amiri',
                      ),
                    ),
                    const SizedBox(width: 6),
                    const Icon(
                      Icons.auto_stories_outlined,
                      color: Color(0xFF9E9E9E),
                      size: 16,
                    ),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                if (notification is ScrollUpdateNotification ||
                    notification is ScrollEndNotification) {
                  _handleScrollReadingProgress(verses, viewedSurah);
                }
                return false;
              },
              child: ListView.builder(
                controller: _mushafScrollController,
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
                itemCount: orderedPages.length,
                itemBuilder: (context, pageIdx) {
                  final mushafPageNum = orderedPages[pageIdx];
                  final verseIndices = pageGroups[mushafPageNum]!;
                  final pageKey = _mushafPageKeys.putIfAbsent(
                    '${surahNum}_p_$mushafPageNum',
                    () => GlobalKey(),
                  );

                  final spans = <InlineSpan>[];
                  for (final index in verseIndices) {
                    final verse = verses[index];
                    final verseNum = verse['numberInSurah'] as int;
                    final arabicText = _stripBismillahPrefix(
                      verse['arabic'] as String,
                      surahNum,
                      verseNum,
                    );

                    final isSelected = _selectedVerseIndex == index;
                    final isSavedLastPlayed =
                        surahNum == widget.surah.number &&
                        _highlightedLastPlayedIndex == index;
                    final isCurrentPlaying =
                        _audio.activeMode == 'quran' &&
                        _audio.currentSurahNumber == surahNum &&
                        _audio.isPlaying &&
                        _audio.currentVerseIndex == index;

                    Offset lastTap = Offset.zero;
                    final recognizer = TapGestureRecognizer();
                    recognizer.onTapDown = (details) =>
                        lastTap = details.globalPosition;
                    recognizer.onTap = () =>
                        _showVerseMenu(context, index, lastTap);
                    _recognizers.add(recognizer);

                    Color? highlightColor;
                    if (isSelected) {
                      highlightColor = const Color(0xFF1F3A52);
                    } else if (isCurrentPlaying || isSavedLastPlayed) {
                      highlightColor = Colors.green.withValues(alpha: 0.22);
                    }

                    final ayahMarkerColor =
                        (isCurrentPlaying || isSavedLastPlayed)
                        ? Colors.greenAccent
                        : (isSelected
                              ? Colors.lightBlueAccent
                              : const Color(0xFFA8A6A1));

                    spans.add(
                      TextSpan(
                        text: '$arabicText\u00A0',
                        recognizer: recognizer,
                        style: TextStyle(
                          color: const Color(0xFFE8E6E1),
                          backgroundColor: highlightColor,
                          fontSize: 26,
                          height: 2.15,
                          fontFamily: 'Amiri',
                        ),
                      ),
                    );

                    spans.add(
                      TextSpan(
                        text: '\u06DD${_toArabicDigits(verseNum)} ',
                        recognizer: recognizer,
                        style: TextStyle(
                          color: ayahMarkerColor,
                          backgroundColor: highlightColor,
                          fontSize: 26,
                          height: 2.15,
                          fontFamily: 'Amiri',
                        ),
                      ),
                    );
                  }

                  return Column(
                    key: pageKey,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (pageIdx == 0) ...[
                        _OrnateSurahBanner(surahArabic: surahArabic),
                        if (surahNum != 1 && surahNum != 9) ...[
                          const SizedBox(height: 14),
                          const _CalligraphicBismillah(),
                        ],
                        const SizedBox(height: 14),
                      ] else
                        const SizedBox(height: 14),
                      Directionality(
                        textDirection: TextDirection.rtl,
                        child: Text.rich(
                          TextSpan(children: spans),
                          textAlign: TextAlign.justify,
                        ),
                      ),
                      const SizedBox(height: 18),
                      Center(
                        child: Text(
                          '$mushafPageNum',
                          style: const TextStyle(
                            color: Color(0xFF8E8E8E),
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Divider(
                        color: Color(0xFF2B2B2B),
                        thickness: 1,
                        height: 1,
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTranslationListView(
    int surahNum,
    List<dynamic> verses,
    Surah viewedSurah,
  ) {
    final showBismillahHeader = surahNum != 1 && surahNum != 9;

    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification is ScrollUpdateNotification ||
            notification is ScrollEndNotification) {
          _handleScrollReadingProgress(verses, viewedSurah);
        }
        return false;
      },
      child: ListView.separated(
        controller: _listScrollController,
        padding: const EdgeInsets.all(16),
        itemCount: verses.length + (showBismillahHeader ? 1 : 0),
        separatorBuilder: (context, index) =>
            const Divider(color: Color(0xFF2A2A2A), height: 40),
        itemBuilder: (context, listIndex) {
          if (showBismillahHeader && listIndex == 0) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'بِسْمِ ٱللَّهِ ٱلرَّحْمَٰنِ ٱلرَّحِيمِ',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 26,
                  fontFamily: 'Amiri',
                ),
              ),
            );
          }

          final index = showBismillahHeader ? listIndex - 1 : listIndex;
          final verse = verses[index];
          final verseNum = verse['numberInSurah'] as int;
          final verseKey = _verseKeys.putIfAbsent(
            _keyId(surahNum, index),
            () => GlobalKey(),
          );
          final isSelected = _selectedVerseIndex == index;
          final isSavedLastPlayed =
              surahNum == widget.surah.number &&
              _highlightedLastPlayedIndex == index;
          final isCurrentVerse =
              _audio.activeMode == 'quran' &&
              _audio.currentSurahNumber == surahNum &&
              _audio.isPlaying &&
              _audio.currentVerseIndex == index;

          Color? cardColor;
          if (isSelected) {
            cardColor = const Color(0xFF1F3A52);
          } else if (isCurrentVerse || isSavedLastPlayed) {
            cardColor = Colors.green.withValues(alpha: 0.14);
          }

          final cleanArabic = _stripBismillahPrefix(
            verse['arabic'] as String,
            surahNum,
            verseNum,
          );

          Offset lastTap = Offset.zero;

          return GestureDetector(
            key: verseKey,
            onTapDown: (details) => lastTap = details.globalPosition,
            onTap: () => _showVerseMenu(context, index, lastTap),
            child: Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: cardColor ?? Colors.transparent,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: const BoxDecoration(
                          color: Color(0xFF1E1E1E),
                          shape: BoxShape.circle,
                        ),
                        child: Text(
                          '$verseNum',
                          style: const TextStyle(
                            color: Colors.green,
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Text(
                          cleanArabic,
                          textAlign: TextAlign.right,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 28,
                            height: 1.5,
                            fontFamily: 'Amiri',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    verse['english'],
                    textAlign: TextAlign.left,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 16,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildBottomPlayer(String surahEnglish) {
    final viewedSurahNum = _activePageIndex + 1;
    final isDownloadingThis =
        _audio.isDownloadingSurah &&
        _audio.downloadingSurahNumber == viewedSurahNum;

    String statusLabel =
        '$surahEnglish - Verse ${_audio.currentVerseIndex + 1}';
    if (_audio.repeatMode == 1) {
      statusLabel += ' (Repeat Ayah)';
    } else if (_audio.repeatMode == 2) {
      statusLabel += ' (Repeat Unlimited)';
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      decoration: const BoxDecoration(
        color: Color(0xFF1A1A1A),
        border: Border(top: BorderSide(color: Color(0xFF2A2A2A))),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: GestureDetector(
                  onTap: _showReciterAndLanguageSheet,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF24282A),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.white12),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.record_voice_over_rounded,
                          color: Color(0xFF00B060),
                          size: 15,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            '${_audio.currentReciterShortName} • ${_audio.includeEnglishAudio ? "AR + EN" : "Arabic"}',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 2),
                        const Icon(
                          Icons.arrow_drop_down,
                          color: Colors.white70,
                          size: 18,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (isDownloadingThis)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF00B060).withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Color(0xFF00B060),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${_audio.downloadCurrentAyah}/${_audio.downloadTotalAyahs}',
                        style: const TextStyle(
                          color: Color(0xFF00B060),
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                )
              else
                GestureDetector(
                  onTap: _audio.isDownloadingSurah
                      ? null
                      : () async {
                          await _audio.downloadSurahForOffline(viewedSurahNum);
                          await _refreshOfflineStatus();
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              backgroundColor: Color(0xFF00B060),
                              content: Text(
                                'Surah saved for offline playback!',
                                style: TextStyle(color: Colors.white),
                              ),
                              duration: Duration(seconds: 2),
                            ),
                          );
                        },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: _isCurrentSurahDownloaded
                          ? const Color(0xFF00B060).withValues(alpha: 0.16)
                          : const Color(0xFF24282A),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: _isCurrentSurahDownloaded
                            ? const Color(0xFF00B060).withValues(alpha: 0.5)
                            : Colors.white12,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _isCurrentSurahDownloaded
                              ? Icons.offline_pin_rounded
                              : Icons.download_rounded,
                          color: _isCurrentSurahDownloaded
                              ? const Color(0xFF00B060)
                              : Colors.white70,
                          size: 16,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          _isCurrentSurahDownloaded ? 'Offline' : 'Download',
                          style: TextStyle(
                            color: _isCurrentSurahDownloaded
                                ? const Color(0xFF00B060)
                                : Colors.white70,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          if (isDownloadingThis && _audio.downloadTotalAyahs > 0) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: _audio.downloadCurrentAyah / _audio.downloadTotalAyahs,
                minHeight: 4,
                backgroundColor: Colors.white12,
                valueColor: const AlwaysStoppedAnimation<Color>(
                  Color(0xFF00B060),
                ),
              ),
            ),
          ],
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              GestureDetector(
                onTap: _audio.cycleSpeed,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: _audio.playbackSpeed != 1.0
                        ? Colors.green.withValues(alpha: 0.2)
                        : const Color(0xFF262626),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: _audio.playbackSpeed != 1.0
                          ? Colors.green
                          : Colors.white24,
                    ),
                  ),
                  child: Text(
                    '${_audio.playbackSpeed}x',
                    style: TextStyle(
                      color: _audio.playbackSpeed != 1.0
                          ? Colors.greenAccent
                          : Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                ),
              ),
              Row(
                children: [
                  IconButton(
                    icon: const Icon(
                      Icons.skip_previous,
                      color: Colors.white,
                      size: 30,
                    ),
                    onPressed: _audio.currentVerseIndex > 0
                        ? () => _audio.seekToPreviousVerse()
                        : null,
                  ),
                  const SizedBox(width: 16),
                  GestureDetector(
                    onTap: _audio.isLoading
                        ? null
                        : () async {
                            if (!_audio.isReady) {
                              final currentSurah = _getSurahByNumber(
                                _activePageIndex + 1,
                              );
                              await _audio.loadSurah(
                                currentSurah,
                                autoPlay: true,
                              );
                              if (!_audio.isReady && mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                      'Connect to the internet to stream audio, or download this Surah while online.',
                                    ),
                                    duration: Duration(seconds: 2),
                                  ),
                                );
                              }
                              return;
                            }
                            if (_audio.isPlaying) {
                              await _audio.player.pause();
                            } else {
                              await _audio.player.play();
                            }
                          },
                    child: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: const BoxDecoration(
                        color: Colors.green,
                        shape: BoxShape.circle,
                      ),
                      child: _audio.isLoading
                          ? const SizedBox(
                              width: 36,
                              height: 36,
                              child: CircularProgressIndicator(
                                color: Colors.white,
                                strokeWidth: 3,
                              ),
                            )
                          : Icon(
                              _audio.isPlaying ? Icons.pause : Icons.play_arrow,
                              color: Colors.white,
                              size: 36,
                            ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  IconButton(
                    icon: const Icon(
                      Icons.skip_next,
                      color: Colors.white,
                      size: 30,
                    ),
                    onPressed:
                        _audio.currentVerseIndex <
                            _audio.currentVerses.length - 1
                        ? () => _audio.seekToNextVerse()
                        : null,
                  ),
                ],
              ),
              IconButton(
                onPressed: _audio.cycleRepeatMode,
                icon: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Icon(
                      Icons.repeat,
                      color: _audio.repeatMode > 0
                          ? Colors.green
                          : Colors.white54,
                      size: 28,
                    ),
                    if (_audio.repeatMode > 0)
                      Positioned(
                        top: -6,
                        right: -8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.green,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            _audio.repeatMode == 1 ? '1' : '∞',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            statusLabel,
            style: const TextStyle(color: Colors.grey, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

class _OrnateSurahBanner extends StatelessWidget {
  final String surahArabic;

  const _OrnateSurahBanner({required this.surahArabic});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 54,
      width: double.infinity,
      child: CustomPaint(
        painter: _SurahBannerPainter(),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 68),
            child: Text(
              surahArabic,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Color(0xFFEAE8E3),
                fontSize: 23,
                fontWeight: FontWeight.bold,
                fontFamily: 'Amiri',
                height: 1.2,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SurahBannerPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final cy = h / 2;

    final borderPaint = Paint()
      ..color = const Color(0xFF9E9D99)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;

    final subtlePaint = Paint()
      ..color = const Color(0xFF6E6D6A)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.9;

    final fillPaint = Paint()
      ..color = const Color(0xFF1C1C1E)
      ..style = PaintingStyle.fill;

    const wingWidth = 54.0;
    final innerLeft = wingWidth;
    final innerRight = w - wingWidth;

    final cartoucheRect = RRect.fromRectAndRadius(
      Rect.fromLTRB(innerLeft, 7, innerRight, h - 7),
      const Radius.circular(14),
    );
    canvas.drawRRect(cartoucheRect, fillPaint);
    canvas.drawRRect(cartoucheRect, borderPaint);

    final innerCartouche = RRect.fromRectAndRadius(
      Rect.fromLTRB(innerLeft + 4, 10.5, innerRight - 4, h - 10.5),
      const Radius.circular(11),
    );
    canvas.drawRRect(innerCartouche, subtlePaint);

    _drawArabesqueWing(
      canvas,
      innerLeft,
      cy,
      h,
      borderPaint,
      subtlePaint,
      fillPaint,
      isLeft: true,
    );
    _drawArabesqueWing(
      canvas,
      innerRight,
      cy,
      h,
      borderPaint,
      subtlePaint,
      fillPaint,
      isLeft: false,
    );
  }

  void _drawArabesqueWing(
    Canvas canvas,
    double anchorX,
    double cy,
    double h,
    Paint stroke,
    Paint subtle,
    Paint fill, {
    required bool isLeft,
  }) {
    final dir = isLeft ? -1.0 : 1.0;

    final wingPath = Path()
      ..moveTo(anchorX, 7)
      ..cubicTo(
        anchorX + dir * 22,
        4,
        anchorX + dir * 36,
        cy - 12,
        anchorX + dir * 48,
        cy,
      )
      ..cubicTo(
        anchorX + dir * 36,
        cy + 12,
        anchorX + dir * 22,
        h - 4,
        anchorX,
        h - 7,
      )
      ..close();

    canvas.drawPath(wingPath, fill);
    canvas.drawPath(wingPath, stroke);

    canvas.drawCircle(Offset(anchorX + dir * 18, cy), 6.5, subtle);
    canvas.drawCircle(Offset(anchorX + dir * 18, cy), 2.5, stroke);
    canvas.drawCircle(Offset(anchorX + dir * 33, cy - 6), 3.2, subtle);
    canvas.drawCircle(Offset(anchorX + dir * 33, cy + 6), 3.2, subtle);
    canvas.drawCircle(Offset(anchorX + dir * 43, cy), 2.0, stroke);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _CalligraphicBismillah extends StatelessWidget {
  const _CalligraphicBismillah();

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Container(width: 28, height: 1, color: const Color(0xFF4A4A4A)),
        const SizedBox(width: 10),
        const Text(
          'بِسْمِ اللَّهِ الرَّحْمَٰنِ الرَّحِيمِ',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Color(0xFFD6D4CE),
            fontSize: 21,
            fontFamily: 'Amiri',
            letterSpacing: 0.4,
          ),
        ),
        const SizedBox(width: 10),
        Container(width: 28, height: 1, color: const Color(0xFF4A4A4A)),
      ],
    );
  }
}
