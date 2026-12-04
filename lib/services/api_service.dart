import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/surah.dart';

class ApiService {
  static const String baseUrl = 'https://api.alquran.cloud/v1';
  static const String _cachedSurahsKey = 'cached_quran_surahs_v1';
  static Map<String, dynamic>? _bundledQuranCache;

  Future<Map<String, dynamic>?> _loadBundledQuran() async {
    if (_bundledQuranCache != null) return _bundledQuranCache;
    try {
      final raw = await rootBundle.loadString('assets/data/quran_offline.json');
      final decoded = json.decode(raw);
      if (decoded is Map<String, dynamic>) {
        _bundledQuranCache = decoded;
        return _bundledQuranCache;
      }
    } catch (_) {}
    return null;
  }

  Future<File> _getSurahCacheFile(int surahNumber) async {
    final baseDir = await getApplicationDocumentsDirectory();
    final dir = Directory('${baseDir.path}/quran_text_cache');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return File('${dir.path}/surah_$surahNumber.json');
  }

  // Fetch all 114 Surahs (bundled offline asset -> cache -> built-in list)
  Future<List<Surah>> getSurahs() async {
    final bundled = await _loadBundledQuran();
    final bundledSurahs = bundled?['surahs'];
    if (bundledSurahs is List && bundledSurahs.isNotEmpty) {
      return bundledSurahs
          .map((item) => Surah.fromJson(Map<String, dynamic>.from(item as Map)))
          .toList();
    }

    final prefs = await SharedPreferences.getInstance();

    try {
      final response = await http
          .get(Uri.parse('$baseUrl/surah'))
          .timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final Map<String, dynamic> data =
            json.decode(response.body) as Map<String, dynamic>;
        final List<dynamic> surahsJson = data['data'] as List<dynamic>;
        await prefs.setString(_cachedSurahsKey, json.encode(surahsJson));
        return surahsJson
            .map((item) => Surah.fromJson(item as Map<String, dynamic>))
            .toList();
      }
    } catch (_) {
      // Offline or timeout: fall through to local cache / built-in list
    }

    final cachedRaw = prefs.getString(_cachedSurahsKey);
    if (cachedRaw != null && cachedRaw.isNotEmpty) {
      try {
        final List<dynamic> cachedList =
            json.decode(cachedRaw) as List<dynamic>;
        if (cachedList.isNotEmpty) {
          return cachedList
              .map((item) => Surah.fromJson(item as Map<String, dynamic>))
              .toList();
        }
      } catch (_) {}
    }

    return _builtInSurahs.map((item) => Surah.fromJson(item)).toList();
  }

  // Fetch Arabic + English verses (bundled offline asset -> disk cache -> online API)
  Future<List<Map<String, dynamic>>> getSurahVerses(int surahNumber) async {
    final bundled = await _loadBundledQuran();
    final versesMap = bundled?['verses'];
    if (versesMap is Map) {
      final list = versesMap['$surahNumber'];
      if (list is List && list.isNotEmpty) {
        return list
            .map((item) => Map<String, dynamic>.from(item as Map))
            .toList();
      }
    }

    try {
      final cacheFile = await _getSurahCacheFile(surahNumber);
      if (await cacheFile.exists() && await cacheFile.length() > 0) {
        final raw = await cacheFile.readAsString();
        final List<dynamic> decoded = json.decode(raw) as List<dynamic>;
        if (decoded.isNotEmpty) {
          return decoded
              .map((item) => Map<String, dynamic>.from(item as Map))
              .toList();
        }
      }
    } catch (_) {}

    final response = await http
        .get(
          Uri.parse(
            '$baseUrl/surah/$surahNumber/editions/quran-uthmani,en.sahih',
          ),
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode == 200) {
      final Map<String, dynamic> data =
          json.decode(response.body) as Map<String, dynamic>;
      final List<dynamic> editions = data['data'] as List<dynamic>;

      if (editions.length < 2) {
        throw Exception('Invalid verses response');
      }

      final List<dynamic> arabicAyahs = editions[0]['ayahs'] as List<dynamic>;
      final List<dynamic> englishAyahs = editions[1]['ayahs'] as List<dynamic>;

      final List<Map<String, dynamic>> verses = [];
      for (int i = 0; i < arabicAyahs.length; i++) {
        final Map<String, dynamic> arabicAyah =
            arabicAyahs[i] as Map<String, dynamic>;
        final Map<String, dynamic> englishAyah =
            englishAyahs[i] as Map<String, dynamic>;
        final int hizbQuarter = (arabicAyah['hizbQuarter'] as int?) ?? 1;

        verses.add({
          'number': arabicAyah['number'],
          'numberInSurah': arabicAyah['numberInSurah'],
          'arabic': arabicAyah['text'],
          'english': englishAyah['text'],
          'page': (arabicAyah['page'] as int?) ?? 1,
          'juz': (arabicAyah['juz'] as int?) ?? 1,
          'hizb': ((hizbQuarter - 1) ~/ 4) + 1,
        });
      }

      try {
        final cacheFile = await _getSurahCacheFile(surahNumber);
        await cacheFile.writeAsString(json.encode(verses), flush: true);
      } catch (_) {}

      return verses;
    } else {
      throw Exception('Failed to load verses');
    }
  }

  // Search verses across bundled offline Quran instantly, with online/disk fallback
  Future<List<Map<String, dynamic>>> searchVerses(String query) async {
    final cleanQuery = query.trim();
    if (cleanQuery.length < 2) return [];

    final bool isArabic = RegExp(r'[\u0600-\u06FF]').hasMatch(cleanQuery);
    final bundled = await _loadBundledQuran();
    final versesMap = bundled?['verses'];
    if (versesMap is Map && versesMap.isNotEmpty) {
      final results = <Map<String, dynamic>>[];
      final lowerQuery = cleanQuery.toLowerCase();
      for (int s = 1; s <= 114; s++) {
        final list = versesMap['$s'];
        if (list is! List) continue;
        final meta = _builtInSurahs[s - 1];
        for (final item in list) {
          final v = item as Map;
          final text =
              (isArabic ? v['arabic'] : v['english'])?.toString() ?? '';
          final matched = isArabic
              ? text.contains(cleanQuery)
              : text.toLowerCase().contains(lowerQuery);
          if (matched) {
            results.add({
              'surahNumber': s,
              'surahName': meta['name'],
              'surahEnglishName': meta['englishName'],
              'surahTranslation': meta['englishNameTranslation'],
              'numberInSurah': v['numberInSurah'] as int,
              'text': text,
              'isArabic': isArabic,
            });
            if (results.length >= 30) return results;
          }
        }
      }
      return results;
    }

    final String edition = isArabic ? 'quran-simple-clean' : 'en.sahih';
    final String encodedQuery = Uri.encodeComponent(cleanQuery);

    try {
      final response = await http
          .get(Uri.parse('$baseUrl/search/$encodedQuery/all/$edition'))
          .timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final Map<String, dynamic> decoded =
            json.decode(response.body) as Map<String, dynamic>;
        final dynamic data = decoded['data'];
        if (data is Map<String, dynamic> && data['matches'] is List) {
          final List<dynamic> matches = data['matches'] as List<dynamic>;
          return matches.take(30).map((item) {
            final Map<String, dynamic> match = item as Map<String, dynamic>;
            final Map<String, dynamic> surah =
                match['surah'] as Map<String, dynamic>;
            return {
              'surahNumber': surah['number'] as int,
              'surahName': surah['name'] as String,
              'surahEnglishName': surah['englishName'] as String,
              'surahTranslation':
                  (surah['englishNameTranslation'] as String?) ?? '',
              'numberInSurah': match['numberInSurah'] as int,
              'text': match['text'] as String,
              'isArabic': isArabic,
            };
          }).toList();
        }
      }
    } catch (_) {
      // Offline fallback: search locally cached Surahs
    }

    return _searchLocalCachedVerses(cleanQuery, isArabic: isArabic);
  }

  Future<List<Map<String, dynamic>>> _searchLocalCachedVerses(
    String cleanQuery, {
    required bool isArabic,
  }) async {
    final List<Map<String, dynamic>> results = [];
    final lowerQuery = cleanQuery.toLowerCase();

    try {
      final baseDir = await getApplicationDocumentsDirectory();
      final dir = Directory('${baseDir.path}/quran_text_cache');
      if (!await dir.exists()) return results;

      for (int s = 1; s <= 114; s++) {
        final file = File('${dir.path}/surah_$s.json');
        if (!await file.exists()) continue;

        final meta = _builtInSurahs[s - 1];
        final List<dynamic> verses =
            json.decode(await file.readAsString()) as List<dynamic>;
        for (final item in verses) {
          final v = item as Map<String, dynamic>;
          final text =
              (isArabic ? v['arabic'] : v['english'])?.toString() ?? '';
          final matched = isArabic
              ? text.contains(cleanQuery)
              : text.toLowerCase().contains(lowerQuery);
          if (matched) {
            results.add({
              'surahNumber': s,
              'surahName': meta['name'],
              'surahEnglishName': meta['englishName'],
              'surahTranslation': meta['englishNameTranslation'],
              'numberInSurah': v['numberInSurah'] as int,
              'text': text,
              'isArabic': isArabic,
            });
            if (results.length >= 30) return results;
          }
        }
      }
    } catch (_) {}

    return results;
  }

  static const List<Map<String, dynamic>> _builtInSurahs = [
    {
      'number': 1,
      'name': 'سُورَةُ ٱلْفَاتِحَةِ',
      'englishName': 'Al-Faatiha',
      'englishNameTranslation': 'The Opening',
    },
    {
      'number': 2,
      'name': 'سُورَةُ البَقَرَةِ',
      'englishName': 'Al-Baqara',
      'englishNameTranslation': 'The Cow',
    },
    {
      'number': 3,
      'name': 'سُورَةُ آلِ عِمۡرَانَ',
      'englishName': 'Aal-i-Imraan',
      'englishNameTranslation': 'The Family of Imraan',
    },
    {
      'number': 4,
      'name': 'سُورَةُ النِّسَاءِ',
      'englishName': 'An-Nisaa',
      'englishNameTranslation': 'The Women',
    },
    {
      'number': 5,
      'name': 'سُورَةُ المَائـِدَةِ',
      'englishName': 'Al-Maaida',
      'englishNameTranslation': 'The Table',
    },
    {
      'number': 6,
      'name': 'سُورَةُ الأَنۡعَامِ',
      'englishName': 'Al-An\'aam',
      'englishNameTranslation': 'The Cattle',
    },
    {
      'number': 7,
      'name': 'سُورَةُ الأَعۡرَافِ',
      'englishName': 'Al-A\'raaf',
      'englishNameTranslation': 'The Heights',
    },
    {
      'number': 8,
      'name': 'سُورَةُ الأَنفَالِ',
      'englishName': 'Al-Anfaal',
      'englishNameTranslation': 'The Spoils of War',
    },
    {
      'number': 9,
      'name': 'سُورَةُ التَّوۡبَةِ',
      'englishName': 'At-Tawba',
      'englishNameTranslation': 'The Repentance',
    },
    {
      'number': 10,
      'name': 'سُورَةُ يُونُسَ',
      'englishName': 'Yunus',
      'englishNameTranslation': 'Jonas',
    },
    {
      'number': 11,
      'name': 'سُورَةُ هُودٍ',
      'englishName': 'Hud',
      'englishNameTranslation': 'Hud',
    },
    {
      'number': 12,
      'name': 'سُورَةُ يُوسُفَ',
      'englishName': 'Yusuf',
      'englishNameTranslation': 'Joseph',
    },
    {
      'number': 13,
      'name': 'سُورَةُ الرَّعۡدِ',
      'englishName': 'Ar-Ra\'d',
      'englishNameTranslation': 'The Thunder',
    },
    {
      'number': 14,
      'name': 'سُورَةُ إِبۡرَاهِيمَ',
      'englishName': 'Ibrahim',
      'englishNameTranslation': 'Abraham',
    },
    {
      'number': 15,
      'name': 'سُورَةُ الحِجۡرِ',
      'englishName': 'Al-Hijr',
      'englishNameTranslation': 'The Rock',
    },
    {
      'number': 16,
      'name': 'سُورَةُ النَّحۡلِ',
      'englishName': 'An-Nahl',
      'englishNameTranslation': 'The Bee',
    },
    {
      'number': 17,
      'name': 'سُورَةُ الإِسۡرَاءِ',
      'englishName': 'Al-Israa',
      'englishNameTranslation': 'The Night Journey',
    },
    {
      'number': 18,
      'name': 'سُورَةُ الكَهۡفِ',
      'englishName': 'Al-Kahf',
      'englishNameTranslation': 'The Cave',
    },
    {
      'number': 19,
      'name': 'سُورَةُ مَرۡيَمَ',
      'englishName': 'Maryam',
      'englishNameTranslation': 'Mary',
    },
    {
      'number': 20,
      'name': 'سُورَةُ طه',
      'englishName': 'Taa-Haa',
      'englishNameTranslation': 'Taa-Haa',
    },
    {
      'number': 21,
      'name': 'سُورَةُ الأَنبِيَاءِ',
      'englishName': 'Al-Anbiyaa',
      'englishNameTranslation': 'The Prophets',
    },
    {
      'number': 22,
      'name': 'سُورَةُ الحَجِّ',
      'englishName': 'Al-Hajj',
      'englishNameTranslation': 'The Pilgrimage',
    },
    {
      'number': 23,
      'name': 'سُورَةُ المُؤۡمِنُونَ',
      'englishName': 'Al-Muminoon',
      'englishNameTranslation': 'The Believers',
    },
    {
      'number': 24,
      'name': 'سُورَةُ النُّورِ',
      'englishName': 'An-Noor',
      'englishNameTranslation': 'The Light',
    },
    {
      'number': 25,
      'name': 'سُورَةُ الفُرۡقَانِ',
      'englishName': 'Al-Furqaan',
      'englishNameTranslation': 'The Criterion',
    },
    {
      'number': 26,
      'name': 'سُورَةُ الشُّعَرَاءِ',
      'englishName': 'Ash-Shu\'araa',
      'englishNameTranslation': 'The Poets',
    },
    {
      'number': 27,
      'name': 'سُورَةُ النَّمۡلِ',
      'englishName': 'An-Naml',
      'englishNameTranslation': 'The Ant',
    },
    {
      'number': 28,
      'name': 'سُورَةُ القَصَصِ',
      'englishName': 'Al-Qasas',
      'englishNameTranslation': 'The Stories',
    },
    {
      'number': 29,
      'name': 'سُورَةُ العَنكَبُوتِ',
      'englishName': 'Al-Ankaboot',
      'englishNameTranslation': 'The Spider',
    },
    {
      'number': 30,
      'name': 'سُورَةُ الرُّومِ',
      'englishName': 'Ar-Room',
      'englishNameTranslation': 'The Romans',
    },
    {
      'number': 31,
      'name': 'سُورَةُ لُقۡمَانَ',
      'englishName': 'Luqman',
      'englishNameTranslation': 'Luqman',
    },
    {
      'number': 32,
      'name': 'سُورَةُ السَّجۡدَةِ',
      'englishName': 'As-Sajda',
      'englishNameTranslation': 'The Prostration',
    },
    {
      'number': 33,
      'name': 'سُورَةُ الأَحۡزَابِ',
      'englishName': 'Al-Ahzaab',
      'englishNameTranslation': 'The Clans',
    },
    {
      'number': 34,
      'name': 'سُورَةُ سَبَإٍ',
      'englishName': 'Saba',
      'englishNameTranslation': 'Sheba',
    },
    {
      'number': 35,
      'name': 'سُورَةُ فَاطِرٍ',
      'englishName': 'Faatir',
      'englishNameTranslation': 'The Originator',
    },
    {
      'number': 36,
      'name': 'سُورَةُ يسٓ',
      'englishName': 'Yaseen',
      'englishNameTranslation': 'Yaseen',
    },
    {
      'number': 37,
      'name': 'سُورَةُ الصَّافَّاتِ',
      'englishName': 'As-Saaffaat',
      'englishNameTranslation': 'Those drawn up in Ranks',
    },
    {
      'number': 38,
      'name': 'سُورَةُ صٓ',
      'englishName': 'Saad',
      'englishNameTranslation': 'The letter Saad',
    },
    {
      'number': 39,
      'name': 'سُورَةُ الزُّمَرِ',
      'englishName': 'Az-Zumar',
      'englishNameTranslation': 'The Groups',
    },
    {
      'number': 40,
      'name': 'سُورَةُ غَافِرٍ',
      'englishName': 'Ghafir',
      'englishNameTranslation': 'The Forgiver',
    },
    {
      'number': 41,
      'name': 'سُورَةُ فُصِّلَتۡ',
      'englishName': 'Fussilat',
      'englishNameTranslation': 'Explained in detail',
    },
    {
      'number': 42,
      'name': 'سُورَةُ الشُّورَىٰ',
      'englishName': 'Ash-Shura',
      'englishNameTranslation': 'Consultation',
    },
    {
      'number': 43,
      'name': 'سُورَةُ الزُّخۡرُفِ',
      'englishName': 'Az-Zukhruf',
      'englishNameTranslation': 'Ornaments of gold',
    },
    {
      'number': 44,
      'name': 'سُورَةُ الدُّخَانِ',
      'englishName': 'Ad-Dukhaan',
      'englishNameTranslation': 'The Smoke',
    },
    {
      'number': 45,
      'name': 'سُورَةُ الجَاثِيَةِ',
      'englishName': 'Al-Jaathiya',
      'englishNameTranslation': 'Crouching',
    },
    {
      'number': 46,
      'name': 'سُورَةُ الأَحۡقَافِ',
      'englishName': 'Al-Ahqaf',
      'englishNameTranslation': 'The Dunes',
    },
    {
      'number': 47,
      'name': 'سُورَةُ مُحَمَّدٍ',
      'englishName': 'Muhammad',
      'englishNameTranslation': 'Muhammad',
    },
    {
      'number': 48,
      'name': 'سُورَةُ الفَتۡحِ',
      'englishName': 'Al-Fath',
      'englishNameTranslation': 'The Victory',
    },
    {
      'number': 49,
      'name': 'سُورَةُ الحُجُرَاتِ',
      'englishName': 'Al-Hujuraat',
      'englishNameTranslation': 'The Inner Apartments',
    },
    {
      'number': 50,
      'name': 'سُورَةُ قٓ',
      'englishName': 'Qaaf',
      'englishNameTranslation': 'The letter Qaaf',
    },
    {
      'number': 51,
      'name': 'سُورَةُ الذَّارِيَاتِ',
      'englishName': 'Adh-Dhaariyat',
      'englishNameTranslation': 'The Winnowing Winds',
    },
    {
      'number': 52,
      'name': 'سُورَةُ الطُّورِ',
      'englishName': 'At-Tur',
      'englishNameTranslation': 'The Mount',
    },
    {
      'number': 53,
      'name': 'سُورَةُ النَّجۡمِ',
      'englishName': 'An-Najm',
      'englishNameTranslation': 'The Star',
    },
    {
      'number': 54,
      'name': 'سُورَةُ القَمَرِ',
      'englishName': 'Al-Qamar',
      'englishNameTranslation': 'The Moon',
    },
    {
      'number': 55,
      'name': 'سُورَةُ الرَّحۡمَٰن',
      'englishName': 'Ar-Rahmaan',
      'englishNameTranslation': 'The Beneficent',
    },
    {
      'number': 56,
      'name': 'سُورَةُ الوَاقِعَةِ',
      'englishName': 'Al-Waaqia',
      'englishNameTranslation': 'The Inevitable',
    },
    {
      'number': 57,
      'name': 'سُورَةُ الحَدِيدِ',
      'englishName': 'Al-Hadid',
      'englishNameTranslation': 'The Iron',
    },
    {
      'number': 58,
      'name': 'سُورَةُ المُجَادلَةِ',
      'englishName': 'Al-Mujaadila',
      'englishNameTranslation': 'The Pleading Woman',
    },
    {
      'number': 59,
      'name': 'سُورَةُ الحَشۡرِ',
      'englishName': 'Al-Hashr',
      'englishNameTranslation': 'The Exile',
    },
    {
      'number': 60,
      'name': 'سُورَةُ المُمۡتَحنَةِ',
      'englishName': 'Al-Mumtahana',
      'englishNameTranslation': 'She that is to be examined',
    },
    {
      'number': 61,
      'name': 'سُورَةُ الصَّفِّ',
      'englishName': 'As-Saff',
      'englishNameTranslation': 'The Ranks',
    },
    {
      'number': 62,
      'name': 'سُورَةُ الجُمُعَةِ',
      'englishName': 'Al-Jumu\'a',
      'englishNameTranslation': 'Friday',
    },
    {
      'number': 63,
      'name': 'سُورَةُ المُنَافِقُونَ',
      'englishName': 'Al-Munaafiqoon',
      'englishNameTranslation': 'The Hypocrites',
    },
    {
      'number': 64,
      'name': 'سُورَةُ التَّغَابُنِ',
      'englishName': 'At-Taghaabun',
      'englishNameTranslation': 'Mutual Disillusion',
    },
    {
      'number': 65,
      'name': 'سُورَةُ الطَّلَاقِ',
      'englishName': 'At-Talaaq',
      'englishNameTranslation': 'Divorce',
    },
    {
      'number': 66,
      'name': 'سُورَةُ التَّحۡرِيمِ',
      'englishName': 'At-Tahrim',
      'englishNameTranslation': 'The Prohibition',
    },
    {
      'number': 67,
      'name': 'سُورَةُ المُلۡكِ',
      'englishName': 'Al-Mulk',
      'englishNameTranslation': 'The Sovereignty',
    },
    {
      'number': 68,
      'name': 'سُورَةُ القَلَمِ',
      'englishName': 'Al-Qalam',
      'englishNameTranslation': 'The Pen',
    },
    {
      'number': 69,
      'name': 'سُورَةُ الحَاقَّةِ',
      'englishName': 'Al-Haaqqa',
      'englishNameTranslation': 'The Reality',
    },
    {
      'number': 70,
      'name': 'سُورَةُ المَعَارِجِ',
      'englishName': 'Al-Ma\'aarij',
      'englishNameTranslation': 'The Ascending Stairways',
    },
    {
      'number': 71,
      'name': 'سُورَةُ نُوحٍ',
      'englishName': 'Nooh',
      'englishNameTranslation': 'Noah',
    },
    {
      'number': 72,
      'name': 'سُورَةُ الجِنِّ',
      'englishName': 'Al-Jinn',
      'englishNameTranslation': 'The Jinn',
    },
    {
      'number': 73,
      'name': 'سُورَةُ المُزَّمِّلِ',
      'englishName': 'Al-Muzzammil',
      'englishNameTranslation': 'The Enshrouded One',
    },
    {
      'number': 74,
      'name': 'سُورَةُ المُدَّثِّرِ',
      'englishName': 'Al-Muddaththir',
      'englishNameTranslation': 'The Cloaked One',
    },
    {
      'number': 75,
      'name': 'سُورَةُ القِيَامَةِ',
      'englishName': 'Al-Qiyaama',
      'englishNameTranslation': 'The Resurrection',
    },
    {
      'number': 76,
      'name': 'سُورَةُ الإِنسَانِ',
      'englishName': 'Al-Insaan',
      'englishNameTranslation': 'Man',
    },
    {
      'number': 77,
      'name': 'سُورَةُ المُرۡسَلَاتِ',
      'englishName': 'Al-Mursalaat',
      'englishNameTranslation': 'The Emissaries',
    },
    {
      'number': 78,
      'name': 'سُورَةُ النَّبَإِ',
      'englishName': 'An-Naba',
      'englishNameTranslation': 'The Announcement',
    },
    {
      'number': 79,
      'name': 'سُورَةُ النَّازِعَاتِ',
      'englishName': 'An-Naazi\'aat',
      'englishNameTranslation': 'Those who drag forth',
    },
    {
      'number': 80,
      'name': 'سُورَةُ عَبَسَ',
      'englishName': 'Abasa',
      'englishNameTranslation': 'He frowned',
    },
    {
      'number': 81,
      'name': 'سُورَةُ التَّكۡوِيرِ',
      'englishName': 'At-Takwir',
      'englishNameTranslation': 'The Overthrowing',
    },
    {
      'number': 82,
      'name': 'سُورَةُ الانفِطَارِ',
      'englishName': 'Al-Infitaar',
      'englishNameTranslation': 'The Cleaving',
    },
    {
      'number': 83,
      'name': 'سُورَةُ المُطَفِّفِينَ',
      'englishName': 'Al-Mutaffifin',
      'englishNameTranslation': 'Defrauding',
    },
    {
      'number': 84,
      'name': 'سُورَةُ الانشِقَاقِ',
      'englishName': 'Al-Inshiqaaq',
      'englishNameTranslation': 'The Splitting Open',
    },
    {
      'number': 85,
      'name': 'سُورَةُ البُرُوجِ',
      'englishName': 'Al-Burooj',
      'englishNameTranslation': 'The Constellations',
    },
    {
      'number': 86,
      'name': 'سُورَةُ الطَّارِقِ',
      'englishName': 'At-Taariq',
      'englishNameTranslation': 'The Morning Star',
    },
    {
      'number': 87,
      'name': 'سُورَةُ الأَعۡلَىٰ',
      'englishName': 'Al-A\'laa',
      'englishNameTranslation': 'The Most High',
    },
    {
      'number': 88,
      'name': 'سُورَةُ الغَاشِيَةِ',
      'englishName': 'Al-Ghaashiya',
      'englishNameTranslation': 'The Overwhelming',
    },
    {
      'number': 89,
      'name': 'سُورَةُ الفَجۡرِ',
      'englishName': 'Al-Fajr',
      'englishNameTranslation': 'The Dawn',
    },
    {
      'number': 90,
      'name': 'سُورَةُ البَلَدِ',
      'englishName': 'Al-Balad',
      'englishNameTranslation': 'The City',
    },
    {
      'number': 91,
      'name': 'سُورَةُ الشَّمۡسِ',
      'englishName': 'Ash-Shams',
      'englishNameTranslation': 'The Sun',
    },
    {
      'number': 92,
      'name': 'سُورَةُ اللَّيۡلِ',
      'englishName': 'Al-Lail',
      'englishNameTranslation': 'The Night',
    },
    {
      'number': 93,
      'name': 'سُورَةُ الضُّحَىٰ',
      'englishName': 'Ad-Dhuhaa',
      'englishNameTranslation': 'The Morning Hours',
    },
    {
      'number': 94,
      'name': 'سُورَةُ الشَّرۡحِ',
      'englishName': 'Ash-Sharh',
      'englishNameTranslation': 'The Consolation',
    },
    {
      'number': 95,
      'name': 'سُورَةُ التِّينِ',
      'englishName': 'At-Tin',
      'englishNameTranslation': 'The Fig',
    },
    {
      'number': 96,
      'name': 'سُورَةُ العَلَقِ',
      'englishName': 'Al-Alaq',
      'englishNameTranslation': 'The Clot',
    },
    {
      'number': 97,
      'name': 'سُورَةُ القَدۡرِ',
      'englishName': 'Al-Qadr',
      'englishNameTranslation': 'The Power, Fate',
    },
    {
      'number': 98,
      'name': 'سُورَةُ البَيِّنَةِ',
      'englishName': 'Al-Bayyina',
      'englishNameTranslation': 'The Evidence',
    },
    {
      'number': 99,
      'name': 'سُورَةُ الزَّلۡزَلَةِ',
      'englishName': 'Az-Zalzala',
      'englishNameTranslation': 'The Earthquake',
    },
    {
      'number': 100,
      'name': 'سُورَةُ العَادِيَاتِ',
      'englishName': 'Al-Aadiyaat',
      'englishNameTranslation': 'The Chargers',
    },
    {
      'number': 101,
      'name': 'سُورَةُ القَارِعَةِ',
      'englishName': 'Al-Qaari\'a',
      'englishNameTranslation': 'The Calamity',
    },
    {
      'number': 102,
      'name': 'سُورَةُ التَّكَاثُرِ',
      'englishName': 'At-Takaathur',
      'englishNameTranslation': 'Competition',
    },
    {
      'number': 103,
      'name': 'سُورَةُ العَصۡرِ',
      'englishName': 'Al-Asr',
      'englishNameTranslation': 'The Declining Day, Epoch',
    },
    {
      'number': 104,
      'name': 'سُورَةُ الهُمَزَةِ',
      'englishName': 'Al-Humaza',
      'englishNameTranslation': 'The Traducer',
    },
    {
      'number': 105,
      'name': 'سُورَةُ الفِيلِ',
      'englishName': 'Al-Fil',
      'englishNameTranslation': 'The Elephant',
    },
    {
      'number': 106,
      'name': 'سُورَةُ قُرَيۡشٍ',
      'englishName': 'Quraish',
      'englishNameTranslation': 'Quraysh',
    },
    {
      'number': 107,
      'name': 'سُورَةُ المَاعُونِ',
      'englishName': 'Al-Maa\'un',
      'englishNameTranslation': 'Almsgiving',
    },
    {
      'number': 108,
      'name': 'سُورَةُ الكَوۡثَرِ',
      'englishName': 'Al-Kawthar',
      'englishNameTranslation': 'Abundance',
    },
    {
      'number': 109,
      'name': 'سُورَةُ الكَافِرُونَ',
      'englishName': 'Al-Kaafiroon',
      'englishNameTranslation': 'The Disbelievers',
    },
    {
      'number': 110,
      'name': 'سُورَةُ النَّصۡرِ',
      'englishName': 'An-Nasr',
      'englishNameTranslation': 'Divine Support',
    },
    {
      'number': 111,
      'name': 'سُورَةُ المَسَدِ',
      'englishName': 'Al-Masad',
      'englishNameTranslation': 'The Palm Fibre',
    },
    {
      'number': 112,
      'name': 'سُورَةُ الإِخۡلَاصِ',
      'englishName': 'Al-Ikhlaas',
      'englishNameTranslation': 'Sincerity',
    },
    {
      'number': 113,
      'name': 'سُورَةُ الفَلَقِ',
      'englishName': 'Al-Falaq',
      'englishNameTranslation': 'The Dawn',
    },
    {
      'number': 114,
      'name': 'سُورَةُ النَّاسِ',
      'englishName': 'An-Naas',
      'englishNameTranslation': 'Mankind',
    },
  ];
}
