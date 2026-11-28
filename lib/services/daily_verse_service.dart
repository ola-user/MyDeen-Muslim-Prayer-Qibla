class DailyVerse {
  final String type;
  final String arabic;
  final String text;
  final String ref;

  const DailyVerse({
    required this.type,
    required this.arabic,
    required this.text,
    required this.ref,
  });

  String get reference => ref;
  String get translation => text;
}

class DailyVerseService {
  // Exact 14 reflections from HomeTab in dashboard_screen.dart
  static const List<DailyVerse> reflections = [
    DailyVerse(
      type: 'DAILY VERSE',
      arabic: 'فَإِنَّ مَعَ الْعُسْرِ يُسْرًا',
      text: 'So verily, with the hardship, there is relief.',
      ref: 'Surah Ash-Sharh (94:5)',
    ),
    DailyVerse(
      type: 'DAILY HADITH',
      arabic: 'خَيْرُكُمْ مَنْ تَعَلَّمَ الْقُرْآنَ وَعَلَّمَهُ',
      text: 'The best among you are those who learn the Quran and teach it.',
      ref: 'Sahih al-Bukhari 5027',
    ),
    DailyVerse(
      type: 'DAILY VERSE',
      arabic: 'فَاذْكُرُونِي أَذْكُرْكُمْ وَاشْكُرُوا لِي وَلَا تَكْفُرُونِ',
      text: 'So remember Me; I will remember you. And be grateful to Me and do not deny Me.',
      ref: 'Surah Al-Baqarah (2:152)',
    ),
    DailyVerse(
      type: 'DAILY VERSE',
      arabic: 'وَهُوَ مَعَكُمْ أَيْنَ مَا كُنتُمْ',
      text: 'And He is with you wherever you are.',
      ref: 'Surah Al-Hadid (57:4)',
    ),
    DailyVerse(
      type: 'DAILY HADITH',
      arabic: 'الطُّهُورُ شَطْرُ الْإِيمَانِ',
      text: 'Cleanliness is half of faith.',
      ref: 'Sahih Muslim 223',
    ),
    DailyVerse(
      type: 'DAILY VERSE',
      arabic: 'لَا يُكَلِّفُ اللَّهُ نَفْسًا إِلَّا وُسْعَهَا',
      text: 'Allah does not burden a soul beyond that it can bear.',
      ref: 'Surah Al-Baqarah (2:286)',
    ),
    DailyVerse(
      type: 'DAILY VERSE',
      arabic: 'وَقُل رَّبِّ زِدْنِي عِلْمًا',
      text: 'And say, "My Lord, increase me in knowledge."',
      ref: 'Surah Taha (20:114)',
    ),
    DailyVerse(
      type: 'DAILY HADITH',
      arabic: 'الدُّعَاءُ هُوَ الْعِبَادَةُ',
      text: 'Supplication (Du\'a) is the essence of worship.',
      ref: 'Jami` at-Tirmidhi 3372',
    ),
    DailyVerse(
      type: 'DAILY VERSE',
      arabic: 'إِنَّ اللَّهَ مَعَ الصَّابِرِينَ',
      text: 'Indeed, Allah is with the patient.',
      ref: 'Surah Al-Baqarah (2:153)',
    ),
    DailyVerse(
      type: 'DAILY VERSE',
      arabic: 'أَلَا بِذِكْرِ اللَّهِ تَطْمَئِنُّ الْقُلُوبُ',
      text: 'Unquestionably, by the remembrance of Allah hearts are assured.',
      ref: 'Surah Ar-Ra\'d (13:28)',
    ),
    DailyVerse(
      type: 'DAILY HADITH',
      arabic: 'تَبَسُّمُكَ فِي وَجْهِ أَخِيكَ لَكَ صَدَقَةٌ',
      text: 'Your smiling in the face of your brother is charity.',
      ref: 'Jami` at-Tirmidhi 1956',
    ),
    DailyVerse(
      type: 'DAILY VERSE',
      arabic: 'وَمَن يَتَوَكَّلْ عَلَى اللَّهِ فَهُوَ حَسْبُهُ',
      text: 'And whoever relies upon Allah – then He is sufficient for him.',
      ref: 'Surah At-Talaq (65:3)',
    ),
    DailyVerse(
      type: 'DAILY VERSE',
      arabic: 'رَبَّنَا آتِنَا فِي الدُّنْيَا حَسَنَةً وَفِي الْآخِرَةِ حَسَنَةً وَقِنَا عَذَابَ النَّارِ',
      text: 'Our Lord, give us in this world that which is good and in the Hereafter that which is good and protect us from the punishment of the Fire.',
      ref: 'Surah Al-Baqarah (2:201)',
    ),
    DailyVerse(
      type: 'DAILY HADITH',
      arabic: 'مَنْ صَلَّى الْبَرْدَيْنِ دَخَلَ الْجَنَّةَ',
      text: 'Whoever prays the two cool prayers (Fajr and Asr) will enter Paradise.',
      ref: 'Sahih al-Bukhari 574',
    ),
  ];

  /// Matches _todayReflection in dashboard_screen.dart for any calendar date
  static DailyVerse forDate(DateTime date) {
    final dayOfYear = DateTime.utc(
      date.year,
      date.month,
      date.day,
    ).difference(DateTime.utc(date.year, 1, 1)).inDays;
    return reflections[dayOfYear % reflections.length];
  }
}
