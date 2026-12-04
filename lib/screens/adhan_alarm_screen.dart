import 'dart:async' show StreamSubscription, Timer, unawaited;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';

import '../services/notification_service.dart';

class AdhanAlarmScreen extends StatefulWidget {
  final String prayerName;
  final String prayerTime;
  final int? alarmId;
  final VoidCallback? onStopAdhan;

  const AdhanAlarmScreen({
    super.key,
    required this.prayerName,
    required this.prayerTime,
    this.alarmId,
    this.onStopAdhan,
  });

  @override
  State<AdhanAlarmScreen> createState() => _AdhanAlarmScreenState();
}

class _AdhanAlarmScreenState extends State<AdhanAlarmScreen>
    with SingleTickerProviderStateMixin {
  static String? _cachedAssetPath;
  static const Duration _internalAutoCollapseDuration = Duration(seconds: 90);
  late final AnimationController _pulseController;
  final AudioPlayer _adhanPlayer = AudioPlayer();
  Timer? _internalTimeoutTimer;
  StreamSubscription<PlayerState>? _playerStateSub;
  bool _isCollapsing = false;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);
    NotificationService.dismissedAlarmIdNotifier.addListener(
      _onExternalDismiss,
    );
    _internalTimeoutTimer = Timer(
      _internalAutoCollapseDuration,
      _autoCollapseAsMissed,
    );
    unawaited(_startAdhanPlayback());
  }

  void _onExternalDismiss() {
    final dismissedId = NotificationService.dismissedAlarmIdNotifier.value;
    if (dismissedId != null &&
        (widget.alarmId == null || dismissedId == widget.alarmId)) {
      unawaited(_adhanPlayer.stop());
      if (mounted && Navigator.canPop(context)) {
        Navigator.pop(context);
      }
    }
  }

  Future<void> _startAdhanPlayback() async {
    try {
      final primaryPath = _cachedAssetPath ?? 'assets/audio/adhan.mp3';
      try {
        await _adhanPlayer.setAsset(primaryPath);
        _cachedAssetPath = primaryPath;
      } catch (_) {
        final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
        final resolved = manifest.listAssets().firstWhere((path) {
          final lower = path.toLowerCase();
          return path.startsWith('assets/audio/') &&
              (lower.contains('adhan') || lower.contains('azan'));
        }, orElse: () => primaryPath);
        await _adhanPlayer.setAsset(resolved);
        _cachedAssetPath = resolved;
      }

      _playerStateSub?.cancel();
      _playerStateSub = _adhanPlayer.playerStateStream.listen((state) {
        if (state.processingState == ProcessingState.completed) {
          _autoCollapseAsMissed();
        }
      });

      await _adhanPlayer.setVolume(1.0);
      unawaited(_adhanPlayer.play());

      if (widget.alarmId != null) {
        unawaited(NotificationService.silenceBannerOnly(widget.alarmId!));
      }
    } catch (e) {
      debugPrint('AdhanAlarmScreen audio error: $e');
    }
  }

  @override
  void dispose() {
    _internalTimeoutTimer?.cancel();
    _playerStateSub?.cancel();
    NotificationService.dismissedAlarmIdNotifier.removeListener(
      _onExternalDismiss,
    );
    _pulseController.dispose();
    unawaited(_adhanPlayer.dispose());
    super.dispose();
  }

  void _autoCollapseAsMissed() {
    if (_isCollapsing) return;
    _isCollapsing = true;
    _internalTimeoutTimer?.cancel();
    unawaited(_adhanPlayer.stop());
    unawaited(
      NotificationService.onAlarmMissedAndCollapsed(
        prayerName: widget.prayerName,
        prayerTime: widget.prayerTime,
        alarmId: widget.alarmId,
      ),
    );
    widget.onStopAdhan?.call();
    final wasLockedOrBackground =
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed;
    if (mounted && Navigator.canPop(context)) {
      Navigator.pop(context);
    }
    if (wasLockedOrBackground) {
      unawaited(SystemNavigator.pop());
    }
  }

  void _dismissAlarm() {
    if (_isCollapsing) return;
    _isCollapsing = true;
    _internalTimeoutTimer?.cancel();
    HapticFeedback.mediumImpact();
    unawaited(_adhanPlayer.stop());
    if (widget.alarmId != null) {
      unawaited(NotificationService.stopAdhan(widget.alarmId!));
    }
    widget.onStopAdhan?.call();
    final wasLockedOrBackground =
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed;
    if (mounted && Navigator.canPop(context)) {
      Navigator.pop(context);
    }
    if (wasLockedOrBackground) {
      unawaited(SystemNavigator.pop());
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0E1814),
      body: Container(
        width: double.infinity,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [Color(0xFF1E3C2F), Color(0xFF0E1412)],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF00B060).withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: const Color(0xFF00B060)
                              .withValues(alpha: 0.45),
                        ),
                      ),
                      child: const Text(
                        'ADHAN • CALL TO PRAYER',
                        style: TextStyle(
                          color: Color(0xFF00B060),
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1.2,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'حَيَّ عَلَى الصَّلَاةِ',
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 28,
                        fontFamily: 'Amiri',
                      ),
                    ),
                  ],
                ),
                AnimatedBuilder(
                  animation: _pulseController,
                  builder: (context, child) {
                    final scale = 1.0 + (_pulseController.value * 0.08);
                    return Transform.scale(
                      scale: scale,
                      child: Container(
                        width: 150,
                        height: 150,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: const Color(0xFF00B060)
                              .withValues(alpha: 0.15),
                          border: Border.all(
                            color: const Color(0xFF00B060),
                            width: 2.5,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFF00B060)
                                  .withValues(alpha: 0.25),
                              blurRadius: 30,
                              spreadRadius: 6,
                            ),
                          ],
                        ),
                        child: const Icon(
                          Icons.mosque_rounded,
                          color: Color(0xFF00B060),
                          size: 68,
                        ),
                      ),
                    );
                  },
                ),
                Column(
                  children: [
                    Text(
                      '${widget.prayerName} Prayer',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 32,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      widget.prayerTime,
                      style: const TextStyle(
                        color: Color(0xFF00B060),
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 36),
                    SizedBox(
                      width: double.infinity,
                      height: 56,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF00B060),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(18),
                          ),
                        ),
                        onPressed: _dismissAlarm,
                        icon: const Icon(Icons.volume_off_rounded, size: 24),
                        label: const Text(
                          'Stop Adhan & Dismiss',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
