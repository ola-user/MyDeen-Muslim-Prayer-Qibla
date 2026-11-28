import 'dart:async' show unawaited;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:just_audio_background/just_audio_background.dart';

import 'screens/splash_screen.dart';
import 'services/notification_service.dart';

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
bool _audioBackgroundInitialized = false;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (!kIsWeb) {
    try {
      await NotificationService.init(navKey: navigatorKey);
    } catch (e) {
      debugPrint('NotificationService init error: $e');
    }
  }

  runApp(const MuslimApp());

  if (!kIsWeb) {
    unawaited(_initBackgroundServices());
  }
}

Future<void> _initBackgroundServices() async {
  await NotificationService.requestPermission();

  if (!_audioBackgroundInitialized) {
    _audioBackgroundInitialized = true;
    try {
      await JustAudioBackground.init(
        androidNotificationChannelId: 'com.mydeen.prayer.audio.channel',
        androidNotificationChannelName: 'Audio Playback',
        androidNotificationOngoing: true,
      );
    } catch (e) {
      debugPrint('JustAudioBackground init error: $e');
    }
  }
}

class MuslimApp extends StatelessWidget {
  const MuslimApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: navigatorKey,
      title: 'MyDeen: Muslim Prayer & Qibla',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF141718),
        primaryColor: const Color(0xFF00B060),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF00B060),
          secondary: Color(0xFF00B060),
          surface: Color(0xFF1F2325),
        ),
      ),
      home: const SplashScreen(),
    );
  }
}
