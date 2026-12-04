import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/azkar_item.dart';
import '../models/surah.dart';
import 'api_service.dart';

class GlobalAudioService extends ChangeNotifier {
  GlobalAudioService._() {
    _init();
  }

  static final GlobalAudioService instance = GlobalAudioService._();

  final AudioPlayer player = AudioPlayer();
  final ApiService _apiService = ApiService();

  // Active mode: 'none', 'quran', 'azkar'
  String activeMode = 'none';

  // Shared player state
  bool isPlaying = false;
  bool isLoading = false;
  bool isReady = false;

  // --- RECITERS & AUDIO LANGUAGE MODE ---
  static const Map<String, Map<String, String>> reciters = {
    'alafasy': {
      'name': 'Mishary Rashid Alafasy',
      'shortName': 'Alafasy',
      'slug': 'ar.alafasy',
      'bitrate': '128',
    },
    'sudais': {
      'name': 'Abdul Rahman Al-Sudais',
      'shortName': 'Al-Sudais',
      'slug': 'ar.abdurrahmaansudais',
      'bitrate': '64',
    },
  };

  String selectedReciterId = 'alafasy';
  bool includeEnglishAudio =
      false; // false = Arabic Only, true = Arabic + English

  // --- OFFLINE DOWNLOAD STATE ---
  bool isDownloadingSurah = false;
  int? downloadingSurahNumber;
  int downloadCurrentAyah = 0;
  int downloadTotalAyahs = 0;

  // --- QURAN STATE ---
  List<Surah> allSurahs = [];
  final Map<int, List<dynamic>> _versesCache = {};
  final List<int> _quranTrackToVerseIndex = [];
  int currentSurahNumber = 1;
  String currentSurahEnglish = 'Al-Faatiha';
  String currentSurahArabic = 'سُورَةُ ٱلْفَاتِحَةِ';
  List<dynamic> currentVerses = [];
  int currentVerseIndex = 0;
  double playbackSpeed = 1.0;
  int repeatMode = 0; // 0 = off, 1 = repeat single ayah, 2 = repeat surah

  // --- AZKAR STATE ---
  String? activeAzkarCategory;
  List<AzkarItem> _azkarPlaylist = [];
  final List<int> _trackToAzkarIndex = [];
  final List<int> _trackRepetitionNumber = [];
  int currentAzkarIndex = 0;
  int _lastTrackedAzkarTrack = -1;

  List<AzkarItem> get azkarPlaylist => List.unmodifiable(_azkarPlaylist);

  String get currentReciterName =>
      reciters[selectedReciterId]?['name'] ?? 'Mishary Rashid Alafasy';

  String get currentReciterShortName =>
      reciters[selectedReciterId]?['shortName'] ?? 'Alafasy';

  Future<void> _init() async {
    final prefs = await SharedPreferences.getInstance();
    selectedReciterId = prefs.getString('quran_reciter_id') ?? 'alafasy';
    if (!reciters.containsKey(selectedReciterId)) {
      selectedReciterId = 'alafasy';
    }
    includeEnglishAudio = prefs.getBool('quran_include_english_audio') ?? false;
    notifyListeners();

    player.playerStateStream.listen((state) async {
      isPlaying = state.playing;
      isLoading =
          state.processingState == ProcessingState.loading ||
          state.processingState == ProcessingState.buffering;

      if (!state.playing &&
          activeMode == 'quran' &&
          currentVerses.isNotEmpty &&
          currentVerseIndex >= 0 &&
          currentVerseIndex < currentVerses.length) {
        final verseNum =
            currentVerses[currentVerseIndex]['numberInSurah'] as int;
        await _saveLastPlayed(
          currentSurahEnglish,
          currentSurahNumber,
          verseNum,
        );
      }

      notifyListeners();

      if (state.processingState == ProcessingState.completed) {
        if (activeMode == 'quran') {
          await _handleQuranCompleted();
        } else if (activeMode == 'azkar') {
          await _handleAzkarCompleted();
        }
      }
    });

    player.sequenceStateStream.listen((sequenceState) async {
      if (activeMode != 'quran') return;
      final tag = sequenceState?.currentSource?.tag;
      if (tag is! MediaItem) return;

      final extras = tag.extras;
      final tagSurah = extras?['surahNumber'] as int?;
      final mappedVerseIdx = extras?['verseIndex'] as int?;
      if (tagSurah != currentSurahNumber || mappedVerseIdx == null) return;
      if (mappedVerseIdx < 0 || mappedVerseIdx >= currentVerses.length) return;

      if (currentVerseIndex != mappedVerseIdx) {
        currentVerseIndex = mappedVerseIdx;
        notifyListeners();
      }

      // Auto-cache streamed verse in background so future plays work offline
      final verse = currentVerses[mappedVerseIdx];
      final globalAyah = verse['number'] as int;
      _cacheSingleAyahInBackground(
        surahNumber: currentSurahNumber,
        globalAyah: globalAyah,
        reciterId: selectedReciterId,
        withEnglish: includeEnglishAudio,
      );

      if (isPlaying) {
        final verseNum = verse['numberInSurah'] as int;
        await _saveLastPlayed(
          currentSurahEnglish,
          currentSurahNumber,
          verseNum,
        );
      }
    });

    player.currentIndexStream.listen((index) async {
      if (index == null) return;
      if (activeMode == 'azkar') {
        if (index != _lastTrackedAzkarTrack &&
            index < _trackToAzkarIndex.length) {
          await _onAzkarTrackReached(index);
        }
      }
    });
  }

  // ==================== RECITER & LANGUAGE SETTINGS ====================

  Future<void> setReciter(String reciterId) async {
    if (!reciters.containsKey(reciterId) || reciterId == selectedReciterId) {
      return;
    }
    selectedReciterId = reciterId;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('quran_reciter_id', reciterId);
    notifyListeners();

    if (activeMode == 'quran' && currentVerses.isNotEmpty) {
      await _reloadCurrentSurahWithNewSettings();
    }
  }

  Future<void> setIncludeEnglishAudio(bool enabled) async {
    if (enabled == includeEnglishAudio) return;
    includeEnglishAudio = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('quran_include_english_audio', enabled);
    notifyListeners();

    if (activeMode == 'quran' && currentVerses.isNotEmpty) {
      await _reloadCurrentSurahWithNewSettings();
    }
  }

  Future<void> _reloadCurrentSurahWithNewSettings() async {
    final wasPlaying = isPlaying;
    final savedVerseIdx = currentVerseIndex;
    final surah = allSurahs.firstWhere(
      (s) => s.number == currentSurahNumber,
      orElse: () => Surah.fromJson({
        'number': currentSurahNumber,
        'name': currentSurahArabic,
        'englishName': currentSurahEnglish,
        'englishNameTranslation': '',
      }),
    );

    await player.stop();
    isReady = false;
    notifyListeners();

    if (wasPlaying) {
      await playSurahFromVerse(
        surah,
        currentVerses,
        savedVerseIdx,
        repeatSingle: repeatMode == 1,
        forceRebuild: true,
      );
    } else {
      await prepareSurahAtVerse(
        surah,
        currentVerses,
        savedVerseIdx,
        forceRebuild: true,
      );
    }
  }

  // ==================== OFFLINE STORAGE & DOWNLOAD ====================

  Future<Directory> _getSurahAudioDir(int surahNumber, String folderKey) async {
    final baseDir = await getApplicationDocumentsDirectory();
    final dir = Directory(
      '${baseDir.path}/quran_audio/$folderKey/s_$surahNumber',
    );
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<File> _getLocalAyahFile(
    int surahNumber,
    int globalAyah,
    String folderKey,
  ) async {
    final dir = await _getSurahAudioDir(surahNumber, folderKey);
    return File('${dir.path}/$globalAyah.mp3');
  }

  String _getArabicAyahUrl(int globalAyah, String reciterId) {
    final info = reciters[reciterId] ?? reciters['alafasy']!;
    final slug = info['slug']!;
    final bitrate = info['bitrate']!;
    return 'https://cdn.islamic.network/quran/audio/$bitrate/$slug/$globalAyah.mp3';
  }

  String _getEnglishAyahUrl(int globalAyah) {
    return 'https://cdn.islamic.network/quran/audio/192/en.walk/$globalAyah.mp3';
  }

  Future<bool> isSurahDownloaded(int surahNumber) async {
    final verses = await fetchVersesForSurah(surahNumber);
    if (verses.isEmpty) return false;

    for (final verse in verses) {
      final globalAyah = verse['number'] as int;
      final arFile = await _getLocalAyahFile(
        surahNumber,
        globalAyah,
        selectedReciterId,
      );
      if (!await arFile.exists() || await arFile.length() == 0) {
        return false;
      }
      if (includeEnglishAudio) {
        final enFile = await _getLocalAyahFile(
          surahNumber,
          globalAyah,
          'en_walk',
        );
        if (!await enFile.exists() || await enFile.length() == 0) {
          return false;
        }
      }
    }
    return true;
  }

  Future<void> downloadSurahForOffline(int surahNumber) async {
    if (isDownloadingSurah) return;

    final verses = await fetchVersesForSurah(surahNumber);
    if (verses.isEmpty) return;

    isDownloadingSurah = true;
    downloadingSurahNumber = surahNumber;
    downloadCurrentAyah = 0;
    downloadTotalAyahs = verses.length;
    notifyListeners();

    try {
      for (int i = 0; i < verses.length; i++) {
        final globalAyah = verses[i]['number'] as int;

        // 1. Download Arabic verse if not already saved
        final arFile = await _getLocalAyahFile(
          surahNumber,
          globalAyah,
          selectedReciterId,
        );
        if (!await arFile.exists() || await arFile.length() == 0) {
          final res = await http.get(
            Uri.parse(_getArabicAyahUrl(globalAyah, selectedReciterId)),
          );
          if (res.statusCode == 200 && res.bodyBytes.isNotEmpty) {
            await arFile.writeAsBytes(res.bodyBytes, flush: true);
          }
        }

        // 2. Download English verse if Arabic+English mode is active
        if (includeEnglishAudio) {
          final enFile = await _getLocalAyahFile(
            surahNumber,
            globalAyah,
            'en_walk',
          );
          if (!await enFile.exists() || await enFile.length() == 0) {
            final enRes = await http.get(
              Uri.parse(_getEnglishAyahUrl(globalAyah)),
            );
            if (enRes.statusCode == 200 && enRes.bodyBytes.isNotEmpty) {
              await enFile.writeAsBytes(enRes.bodyBytes, flush: true);
            }
          }
        }

        downloadCurrentAyah = i + 1;
        notifyListeners();
      }
    } finally {
      isDownloadingSurah = false;
      downloadingSurahNumber = null;
      notifyListeners();
    }
  }

  Future<void> _cacheSingleAyahInBackground({
    required int surahNumber,
    required int globalAyah,
    required String reciterId,
    required bool withEnglish,
  }) async {
    try {
      final arFile = await _getLocalAyahFile(
        surahNumber,
        globalAyah,
        reciterId,
      );
      if (!await arFile.exists() || await arFile.length() == 0) {
        final res = await http.get(
          Uri.parse(_getArabicAyahUrl(globalAyah, reciterId)),
        );
        if (res.statusCode == 200 && res.bodyBytes.isNotEmpty) {
          await arFile.writeAsBytes(res.bodyBytes);
        }
      }
      if (withEnglish) {
        final enFile = await _getLocalAyahFile(
          surahNumber,
          globalAyah,
          'en_walk',
        );
        if (!await enFile.exists() || await enFile.length() == 0) {
          final enRes = await http.get(
            Uri.parse(_getEnglishAyahUrl(globalAyah)),
          );
          if (enRes.statusCode == 200 && enRes.bodyBytes.isNotEmpty) {
            await enFile.writeAsBytes(enRes.bodyBytes);
          }
        }
      }
    } catch (_) {
      // Ignore background cache failure when offline
    }
  }

  Future<List<AudioSource>> _buildQuranAudioSources(
    Surah surah,
    List<dynamic> verses,
  ) async {
    _quranTrackToVerseIndex.clear();
    final sources = <AudioSource>[];

    for (int i = 0; i < verses.length; i++) {
      final verse = verses[i];
      final globalAyah = verse['number'] as int;
      final verseNum = verse['numberInSurah'] as int;

      // Arabic Track (use local file if downloaded, else stream URL)
      final localAr = await _getLocalAyahFile(
        surah.number,
        globalAyah,
        selectedReciterId,
      );
      final arUri = (await localAr.exists() && await localAr.length() > 0)
          ? Uri.file(localAr.path)
          : Uri.parse(_getArabicAyahUrl(globalAyah, selectedReciterId));

      sources.add(
        AudioSource.uri(
          arUri,
          tag: MediaItem(
            id: 'surah_${surah.number}_ayah_${verseNum}_ar_$selectedReciterId',
            album: surah.englishName,
            title: '${surah.englishName} - Verse $verseNum',
            artist: currentReciterName,
            extras: <String, dynamic>{
              'surahNumber': surah.number,
              'verseIndex': i,
              'verseNumber': verseNum,
            },
          ),
        ),
      );
      _quranTrackToVerseIndex.add(i);

      // English Track (if Arabic + English mode is enabled)
      if (includeEnglishAudio) {
        final localEn = await _getLocalAyahFile(
          surah.number,
          globalAyah,
          'en_walk',
        );
        final enUri = (await localEn.exists() && await localEn.length() > 0)
            ? Uri.file(localEn.path)
            : Uri.parse(_getEnglishAyahUrl(globalAyah));

        sources.add(
          AudioSource.uri(
            enUri,
            tag: MediaItem(
              id: 'surah_${surah.number}_ayah_${verseNum}_en',
              album: surah.englishName,
              title: '${surah.englishName} - Verse $verseNum (English)',
              artist: 'Ibrahim Walk (Sahih International)',
              extras: <String, dynamic>{
                'surahNumber': surah.number,
                'verseIndex': i,
                'verseNumber': verseNum,
              },
            ),
          ),
        );
        _quranTrackToVerseIndex.add(i);
      }
    }

    return sources;
  }

  int _trackIndexForVerse(int verseIndex) {
    final found = _quranTrackToVerseIndex.indexOf(verseIndex);
    return found >= 0 ? found : 0;
  }

  // ==================== QURAN METHODS ====================

  Future<List<dynamic>> fetchVersesForSurah(int surahNumber) async {
    if (_versesCache.containsKey(surahNumber)) {
      return _versesCache[surahNumber]!;
    }
    final verses = await _apiService.getSurahVerses(surahNumber);
    _versesCache[surahNumber] = verses;
    return verses;
  }

  Future<List<dynamic>> loadSurah(Surah surah, {bool autoPlay = false}) async {
    if (allSurahs.isEmpty) {
      try {
        allSurahs = await _apiService.getSurahs();
      } catch (_) {}
    }

    if (activeMode == 'quran' &&
        currentSurahNumber == surah.number &&
        currentVerses.isNotEmpty &&
        isReady) {
      if (autoPlay && !isPlaying) {
        await player.play();
      }
      return currentVerses;
    }

    if (activeMode == 'quran' && isPlaying && !autoPlay) {
      return await fetchVersesForSurah(surah.number);
    }

    isLoading = true;
    isReady = false;
    activeMode = 'quran';
    currentSurahNumber = surah.number;
    currentSurahEnglish = surah.englishName;
    currentSurahArabic = surah.name;
    currentVerseIndex = 0;
    notifyListeners();

    final verses = await fetchVersesForSurah(surah.number);
    currentVerses = verses;

    try {
      final sources = await _buildQuranAudioSources(surah, verses);

      await player.stop();
      await player.setAudioSource(
        ConcatenatingAudioSource(children: sources),
        initialIndex: 0,
        initialPosition: Duration.zero,
      );
      await player.setSpeed(playbackSpeed);
      await _applyRepeatMode();

      isReady = true;
      isLoading = false;
      notifyListeners();

      if (autoPlay) {
        await player.play();
        await _saveLastPlayed(surah.englishName, surah.number, 1);
      }
    } catch (e) {
      debugPrint('Offline/stream audio setup skipped: $e');
      isReady = false;
      isLoading = false;
      notifyListeners();
    }

    return verses;
  }

  Future<void> prepareSurahAtVerse(
    Surah surah,
    List<dynamic> verses,
    int index, {
    bool forceRebuild = false,
  }) async {
    if (verses.isEmpty) return;
    final safeIndex = index.clamp(0, verses.length - 1);

    if (!forceRebuild &&
        activeMode == 'quran' &&
        currentSurahNumber == surah.number &&
        isReady &&
        currentVerses.isNotEmpty) {
      currentVerseIndex = safeIndex;
      await player.seek(Duration.zero, index: _trackIndexForVerse(safeIndex));
      notifyListeners();
      return;
    }

    isLoading = true;
    isReady = false;
    activeMode = 'quran';
    currentSurahNumber = surah.number;
    currentSurahEnglish = surah.englishName;
    currentSurahArabic = surah.name;
    currentVerses = verses;
    currentVerseIndex = safeIndex;
    notifyListeners();

    try {
      final sources = await _buildQuranAudioSources(surah, verses);

      await player.stop();
      await player.setAudioSource(
        ConcatenatingAudioSource(children: sources),
        initialIndex: _trackIndexForVerse(safeIndex),
        initialPosition: Duration.zero,
      );
      await player.setSpeed(playbackSpeed);
      await _applyRepeatMode();

      isReady = true;
    } catch (e) {
      debugPrint('Offline/stream audio prepare skipped: $e');
      isReady = false;
    } finally {
      isLoading = false;
      notifyListeners();
    }
  }

  Future<void> playSurahFromVerse(
    Surah surah,
    List<dynamic> verses,
    int index, {
    required bool repeatSingle,
    bool forceRebuild = false,
  }) async {
    if (index < 0 || index >= verses.length) return;

    if (!forceRebuild &&
        activeMode == 'quran' &&
        currentSurahNumber == surah.number &&
        isReady &&
        currentVerses.isNotEmpty) {
      await playQuranFromVerse(index, repeatSingle: repeatSingle);
      return;
    }

    isLoading = true;
    isReady = false;
    activeMode = 'quran';
    currentSurahNumber = surah.number;
    currentSurahEnglish = surah.englishName;
    currentSurahArabic = surah.name;
    currentVerses = verses;
    currentVerseIndex = index;
    repeatMode = repeatSingle ? 1 : 0;
    notifyListeners();

    final sources = await _buildQuranAudioSources(surah, verses);

    await player.stop();
    await player.setAudioSource(
      ConcatenatingAudioSource(children: sources),
      initialIndex: _trackIndexForVerse(index),
      initialPosition: Duration.zero,
    );
    await player.setSpeed(playbackSpeed);
    await _applyRepeatMode();

    isReady = true;
    isLoading = false;
    notifyListeners();

    await player.play();
    await _saveLastPlayed(
      surah.englishName,
      surah.number,
      verses[index]['numberInSurah'] as int,
    );
  }

  Future<void> playQuranFromVerse(
    int index, {
    required bool repeatSingle,
  }) async {
    if (index < 0 || index >= currentVerses.length) return;
    repeatMode = repeatSingle ? 1 : 0;
    await _applyRepeatMode();
    await player.seek(Duration.zero, index: _trackIndexForVerse(index));
    currentVerseIndex = index;
    notifyListeners();
    if (!isPlaying) {
      await player.play();
    }
    await _saveLastPlayed(
      currentSurahEnglish,
      currentSurahNumber,
      currentVerses[index]['numberInSurah'] as int,
    );
  }

  Future<void> seekToPreviousVerse() async {
    final prevVerse = (currentVerseIndex - 1).clamp(
      0,
      currentVerses.length - 1,
    );
    await player.seek(Duration.zero, index: _trackIndexForVerse(prevVerse));
  }

  Future<void> seekToNextVerse() async {
    final nextVerse = (currentVerseIndex + 1).clamp(
      0,
      currentVerses.length - 1,
    );
    await player.seek(Duration.zero, index: _trackIndexForVerse(nextVerse));
  }

  Future<void> cycleSpeed() async {
    const speeds = [1.0, 1.25, 1.5, 1.75, 2.0, 0.75];
    final nextIdx = (speeds.indexOf(playbackSpeed) + 1) % speeds.length;
    playbackSpeed = speeds[nextIdx];
    await player.setSpeed(playbackSpeed);
    notifyListeners();
  }

  Future<void> cycleRepeatMode() async {
    repeatMode = (repeatMode + 1) % 3;
    await _applyRepeatMode();
    notifyListeners();
  }

  Future<void> _applyRepeatMode() async {
    if (repeatMode == 1) {
      await player.setLoopMode(LoopMode.one);
    } else if (repeatMode == 2) {
      await player.setLoopMode(LoopMode.all);
    } else {
      await player.setLoopMode(LoopMode.off);
    }
  }

  Future<void> _handleQuranCompleted() async {
    if (repeatMode != 0) return;

    if (currentSurahNumber < 114) {
      final nextNumber = currentSurahNumber + 1;
      final nextSurah = allSurahs.firstWhere(
        (s) => s.number == nextNumber,
        orElse: () => Surah.fromJson({
          'number': nextNumber,
          'name': 'سورة $nextNumber',
          'englishName': 'Surah $nextNumber',
          'englishNameTranslation': '',
        }),
      );
      await loadSurah(nextSurah, autoPlay: true);
    } else {
      await player.pause();
      await player.seek(Duration.zero, index: 0);
      currentVerseIndex = 0;
      notifyListeners();
    }
  }

  Future<void> _saveLastPlayed(
    String surahName,
    int surahNum,
    int verseNum,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('lastPlayedSurah', surahName);
    await prefs.setString('lastPlayedVerse', '$surahNum:$verseNum');
    await prefs.setInt('lastPlayedSurahNumber', surahNum);
    await prefs.setInt('lastPlayedVerseNumber', verseNum);
  }

  // ==================== AZKAR METHODS ====================

  Future<void> startAzkarPlaylist({
    required String categoryTitle,
    required List<AzkarItem> azkarList,
    required int startIndex,
    required Map<int, int> currentCounters,
  }) async {
    if (azkarList.isEmpty) return;

    activeMode = 'azkar';
    activeAzkarCategory = categoryTitle;
    _azkarPlaylist = azkarList;
    _trackToAzkarIndex.clear();
    _trackRepetitionNumber.clear();
    _lastTrackedAzkarTrack = -1;

    final sources = <AudioSource>[];
    int trackCounter = 0;

    for (int i = startIndex; i < azkarList.length; i++) {
      final item = azkarList[i];
      final audioPath = item.audioUrl ?? '';
      if (audioPath.isEmpty) continue;

      final alreadyDone = currentCounters[i] ?? 0;
      final remaining = (item.targetCount - alreadyDone).clamp(
        1,
        item.targetCount,
      );

      for (int rep = 1; rep <= remaining; rep++) {
        _trackToAzkarIndex.add(i);
        _trackRepetitionNumber.add(alreadyDone + rep);

        final source = audioPath.startsWith('http')
            ? AudioSource.uri(
                Uri.parse(audioPath),
                tag: MediaItem(
                  id: '${categoryTitle}_${i}_$trackCounter',
                  album: categoryTitle,
                  title: '$categoryTitle (${i + 1}/${azkarList.length})',
                  artist: 'Hisn al-Muslim',
                ),
              )
            : AudioSource.asset(
                audioPath,
                tag: MediaItem(
                  id: '${categoryTitle}_${i}_$trackCounter',
                  album: categoryTitle,
                  title: '$categoryTitle (${i + 1}/${azkarList.length})',
                  artist: 'Hisn al-Muslim',
                ),
              );

        sources.add(source);
        trackCounter++;
      }
    }

    if (sources.isEmpty) return;

    await player.stop();
    await player.setLoopMode(LoopMode.off);
    await player.setSpeed(1.0);
    await player.setAudioSource(ConcatenatingAudioSource(children: sources));
    await player.play();

    await _onAzkarTrackReached(0);
  }

  Future<void> _onAzkarTrackReached(int trackIndex) async {
    if (trackIndex < 0 || trackIndex >= _trackToAzkarIndex.length) return;

    if (_lastTrackedAzkarTrack >= 0 &&
        _lastTrackedAzkarTrack < _trackToAzkarIndex.length &&
        trackIndex > _lastTrackedAzkarTrack) {
      final completedAzkarIdx = _trackToAzkarIndex[_lastTrackedAzkarTrack];
      final completedCount = _trackRepetitionNumber[_lastTrackedAzkarTrack];
      await _incrementAzkarCounterInPrefs(completedAzkarIdx, completedCount);
    }

    _lastTrackedAzkarTrack = trackIndex;
    currentAzkarIndex = _trackToAzkarIndex[trackIndex];
    notifyListeners();
  }

  Future<void> _incrementAzkarCounterInPrefs(int azkarIndex, int count) async {
    if (activeAzkarCategory == null) return;
    final prefs = await SharedPreferences.getInstance();
    final countersKey = '${activeAzkarCategory}_counters';
    final indexKey = '${activeAzkarCategory}_index';
    final dateKey = '${activeAzkarCategory}_date';

    final today = DateTime.now().toString().substring(0, 10);
    await prefs.setString(dateKey, today);

    Map<String, dynamic> decoded = {};
    final existing = prefs.getString(countersKey);
    if (existing != null) {
      decoded = json.decode(existing);
    }
    decoded[azkarIndex.toString()] = count;
    await prefs.setString(countersKey, json.encode(decoded));
    await prefs.setInt(indexKey, azkarIndex);
  }

  Future<void> _handleAzkarCompleted() async {
    if (_lastTrackedAzkarTrack >= 0 &&
        _lastTrackedAzkarTrack < _trackToAzkarIndex.length) {
      final finalAzkarIdx = _trackToAzkarIndex[_lastTrackedAzkarTrack];
      final finalCount = _trackRepetitionNumber[_lastTrackedAzkarTrack];
      await _incrementAzkarCounterInPrefs(finalAzkarIdx, finalCount);
    }
    _lastTrackedAzkarTrack = -1;
    isPlaying = false;
    notifyListeners();
  }

  Future<void> handleAzkarScreenExit(String categoryTitle) async {
    if (activeMode == 'azkar' &&
        activeAzkarCategory == categoryTitle &&
        !isPlaying &&
        _azkarPlaylist.isNotEmpty) {
      await player.stop();
      activeMode = 'none';
      activeAzkarCategory = null;
      _azkarPlaylist = [];
      notifyListeners();
    }
  }
}
