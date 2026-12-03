import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:share_plus/share_plus.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../../../core/constants/api_constants.dart';
import '../../../core/providers/audio_player_provider.dart';
import '../../../core/theme/app_colors.dart';
import '../../../main.dart';
import '../../widgets/custom_app_bar.dart';

class _FloatingRadioReaction {
  final int id;
  final String emoji;
  final double xOffset;
  _FloatingRadioReaction({
    required this.id,
    required this.emoji,
    required this.xOffset,
  });
}

class LiveStreamPage extends ConsumerStatefulWidget {
  const LiveStreamPage({super.key});

  @override
  ConsumerState<LiveStreamPage> createState() => _LiveStreamPageState();
}

class _LiveStreamPageState extends ConsumerState<LiveStreamPage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _pulseController;
  final List<_FloatingRadioReaction> _floatingReactions = [];
  final Random _rng = Random();
  int _reactionSeq = 0;

  bool _isLive = false;
  bool _isCheckingStatus = true;
  String? _broadcastTitle;
  String? _streamUrl;
  int _listenerCount = 0;
  Timer? _statusPollTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WakelockPlus.enable();

    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat(reverse: true);

    _fetchLiveStatus();
    _statusPollTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => _fetchLiveStatus(silent: true),
    );
  }

  Future<void> _fetchLiveStatus({bool silent = false}) async {
    if (!silent && mounted) {
      setState(() => _isCheckingStatus = true);
    }
    try {
      final resp = await http
          .get(Uri.parse('${ApiConstants.baseUrl}/livestream/status/'))
          .timeout(const Duration(seconds: 6));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final isLive = data['is_live'] == true;
        final url = data['stream_url']?.toString().trim();
        final title = data['title']?.toString().trim();
        final listeners = (data['listener_count'] as num?)?.toInt() ?? 0;
        if (mounted) {
          setState(() {
            _isLive = isLive && url != null && url.isNotEmpty;
            _streamUrl = url;
            _broadcastTitle = (title != null && title.isNotEmpty)
                ? title
                : 'Citygate Radio';
            _listenerCount = listeners;
            _isCheckingStatus = false;
          });
          return;
        }
      }
    } catch (_) {}
    if (mounted) {
      setState(() => _isCheckingStatus = false);
    }
  }

  void _spawnReaction(String emoji) {
    HapticFeedback.selectionClick();
    final id = ++_reactionSeq;
    final xOffset = (_rng.nextDouble() - 0.5) * 140;
    setState(() {
      _floatingReactions.add(
        _FloatingRadioReaction(id: id, emoji: emoji, xOffset: xOffset),
      );
    });
    Future.delayed(const Duration(milliseconds: 1650), () {
      if (mounted) {
        setState(() {
          _floatingReactions.removeWhere((r) => r.id == id);
        });
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      WakelockPlus.enable();
      _fetchLiveStatus(silent: true);
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      WakelockPlus.disable();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    WakelockPlus.disable();
    _statusPollTimer?.cancel();
    _pulseController.dispose();
    super.dispose();
  }

  void _shareRadio() {
    HapticFeedback.lightImpact();
    Share.share(
      '📻 Tune in live to Citygate Radio (The CityGate Church)!\n\nListen now: https://tcgc.thecitygatechurch.org/live-stream/live',
      subject: 'Citygate Radio Live',
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fgColor = isDark ? Colors.white : const Color(0xFF151515);
    final audioProvider = ref.watch(audioPlayerChangeNotifierProvider);
    final isPlayingThis = audioProvider.isLiveStream && audioProvider.isPlaying;
    final isLoadingThis = audioProvider.isLiveStream && audioProvider.isLoading;

    return Scaffold(
      backgroundColor: isDark ? const Color(0xFF0E0E11) : const Color(0xFFFBF9F5),
      appBar: CustomAppBar(
        title: 'Citygate Radio',
        showBackButton: true,
        lightBackground: !isDark,
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: fgColor),
          tooltip: 'Back to Home',
          onPressed: () => ref.read(mainTabIndexProvider.notifier).state = 0,
        ),
        onBackPressed: () => ref.read(mainTabIndexProvider.notifier).state = 0,
        actions: [
          IconButton(
            tooltip: 'Share Citygate Radio',
            icon: Icon(Icons.share_rounded, size: 20, color: fgColor),
            onPressed: _shareRadio,
          ),
          IconButton(
            tooltip: 'Refresh Status',
            icon: Icon(Icons.refresh_rounded, size: 22, color: fgColor),
            onPressed: () {
              HapticFeedback.mediumImpact();
              _fetchLiveStatus();
            },
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Stack(
        children: [
          RefreshIndicator(
            onRefresh: _fetchLiveStatus,
            color: AppColors.primaryGold,
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 36),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildHeroStudioCard(
                    isDark: isDark,
                    isPlayingThis: isPlayingThis,
                    isLoadingThis: isLoadingThis,
                    audioProvider: audioProvider,
                  ),
                  const SizedBox(height: 18),
                  _buildReactionsStrip(isDark),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Expanded(
                        child: _buildQuickActionTile(
                          isDark: isDark,
                          icon: Icons.share_rounded,
                          title: 'Share Radio',
                          subtitle: 'Invite friends',
                          onTap: _shareRadio,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _buildQuickActionTile(
                          isDark: isDark,
                          icon: Icons.library_music_rounded,
                          title: 'Past Messages',
                          subtitle: 'Sermon library',
                          onTap: () {
                            HapticFeedback.lightImpact();
                            ref.read(mainTabIndexProvider.notifier).state = 1;
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  _buildStudioFeaturesCard(isDark),
                ],
              ),
            ),
          ),
          // Floating emoji reactions overlay
          IgnorePointer(
            child: SizedBox.expand(
              child: Stack(
                alignment: Alignment.bottomCenter,
                children: _floatingReactions.map((r) {
                  return TweenAnimationBuilder<double>(
                    key: ValueKey(r.id),
                    tween: Tween(begin: 0.0, end: 1.0),
                    duration: const Duration(milliseconds: 1600),
                    curve: Curves.easeOutCubic,
                    builder: (_, t, __) {
                      return Transform.translate(
                        offset: Offset(r.xOffset, -120 - (t * 280)),
                        child: Opacity(
                          opacity: (1.0 - t).clamp(0.0, 1.0),
                          child: Transform.scale(
                            scale: 0.9 + (t * 0.45),
                            child: Text(
                              r.emoji,
                              style: const TextStyle(fontSize: 32),
                            ),
                          ),
                        ),
                      );
                    },
                  );
                }).toList(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeroStudioCard({
    required bool isDark,
    required bool isPlayingThis,
    required bool isLoadingThis,
    required AudioPlayerProvider audioProvider,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(22, 24, 22, 24),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: _isLive
              ? const [Color(0xFF281913), Color(0xFF140F0D)]
              : (isDark
                  ? const [Color(0xFF1B1A20), Color(0xFF121116)]
                  : const [Color(0xFF211B16), Color(0xFF14110F)]),
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(
          color: _isLive
              ? AppColors.primaryGold.withValues(alpha: 0.65)
              : AppColors.primaryGold.withValues(alpha: 0.25),
          width: 1.4,
        ),
        boxShadow: [
          BoxShadow(
            color: (_isLive ? AppColors.primaryGold : Colors.black)
                .withValues(alpha: _isLive ? 0.22 : 0.16),
            blurRadius: 26,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: Column(
        children: [
          // Top Status Pill
          AnimatedBuilder(
            animation: _pulseController,
            builder: (_, __) {
              final dotScale = _isLive ? (0.85 + _pulseController.value * 0.35) : 1.0;
              return Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                decoration: BoxDecoration(
                  color: _isLive
                      ? Colors.redAccent
                      : Colors.white.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(24),
                  boxShadow: _isLive
                      ? [
                          BoxShadow(
                            color: Colors.redAccent.withValues(
                                alpha: 0.3 + _pulseController.value * 0.25),
                            blurRadius: 12,
                          ),
                        ]
                      : null,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Transform.scale(
                      scale: dotScale,
                      child: Icon(
                        _isLive ? Icons.circle : Icons.radio_rounded,
                        size: _isLive ? 9 : 13,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 7),
                    Text(
                      _isLive
                          ? (_listenerCount > 0
                              ? 'ON AIR • $_listenerCount LISTENING'
                              : 'ON AIR • CITYGATE RADIO')
                          : (_isCheckingStatus
                              ? 'CHECKING STUDIO...'
                              : 'OFF AIR • STANDBY'),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.8,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 26),

          // Pulsing Studio Emblem
          AnimatedBuilder(
            animation: _pulseController,
            builder: (_, __) {
              final haloScale = isPlayingThis
                  ? (1.0 + _pulseController.value * 0.14)
                  : (_isLive ? 1.0 + _pulseController.value * 0.06 : 1.0);
              return Stack(
                alignment: Alignment.center,
                children: [
                  Transform.scale(
                    scale: haloScale,
                    child: Container(
                      width: 148,
                      height: 148,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          colors: [
                            AppColors.primaryGold.withValues(
                                alpha: isPlayingThis ? 0.34 : (_isLive ? 0.20 : 0.10)),
                            Colors.transparent,
                          ],
                        ),
                      ),
                    ),
                  ),
                  Container(
                    width: 112,
                    height: 112,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        colors: [
                          AppColors.primaryGold.withValues(alpha: 0.28),
                          AppColors.primaryGold.withValues(alpha: 0.08),
                        ],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      border: Border.all(
                        color: AppColors.primaryGold.withValues(
                            alpha: _isLive ? 0.85 : 0.4),
                        width: 2.2,
                      ),
                    ),
                    child: isPlayingThis
                        ? _buildAnimatedEqualizer()
                        : Icon(
                            _isLive ? Icons.podcasts_rounded : Icons.radio_rounded,
                            size: 50,
                            color: AppColors.primaryGold,
                          ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 22),

          // Title & Subtitle
          Text(
            _isLive ? (_broadcastTitle ?? 'Citygate Radio') : 'Citygate Radio',
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 22,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.2,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            _isLive
                ? 'The CityGate Church • Live Audio Broadcast'
                : 'Worship, Word & Prayer • Pull down to refresh',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.72),
              fontSize: 13.5,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 26),

          // Primary CTA Button
          SizedBox(
            width: double.infinity,
            height: 54,
            child: ElevatedButton.icon(
              onPressed: isLoadingThis
                  ? null
                  : () async {
                      HapticFeedback.mediumImpact();
                      if (!_isLive || _streamUrl == null) {
                        await _fetchLiveStatus();
                        return;
                      }
                      if (isPlayingThis) {
                        await audioProvider.stopLiveStream();
                      } else {
                        await audioProvider.playLiveStream(
                          _streamUrl!,
                          title: _broadcastTitle ?? 'Citygate Radio',
                          subtitle: 'Citygate Radio',
                        );
                      }
                    },
              icon: isLoadingThis || _isCheckingStatus
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: Colors.black,
                      ),
                    )
                  : Icon(
                      !_isLive
                          ? Icons.refresh_rounded
                          : (isPlayingThis
                              ? Icons.stop_rounded
                              : Icons.play_arrow_rounded),
                      size: 26,
                      color: Colors.black,
                    ),
              label: Text(
                _isCheckingStatus
                    ? 'Checking Studio...'
                    : (!_isLive
                        ? 'Check Broadcast Status'
                        : (isLoadingThis
                            ? 'Connecting...'
                            : (isPlayingThis
                                ? 'Stop Listening'
                                : 'Listen Live'))),
                style: const TextStyle(
                  color: Colors.black,
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primaryGold,
                elevation: 4,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAnimatedEqualizer() {
    final t = _pulseController.value;
    final heights = [
      18.0 + sin(t * pi * 2) * 12.0,
      26.0 + cos(t * pi * 2) * 14.0,
      34.0 + sin((t + 0.3) * pi * 2) * 12.0,
      24.0 + cos((t + 0.5) * pi * 2) * 13.0,
      18.0 + sin((t + 0.7) * pi * 2) * 12.0,
    ];
    return Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: heights
          .map(
            (h) => Container(
              width: 5,
              height: h.clamp(10.0, 44.0),
              margin: const EdgeInsets.symmetric(horizontal: 3),
              decoration: BoxDecoration(
                color: AppColors.primaryGold,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          )
          .toList(),
    );
  }

  Widget _buildReactionsStrip(bool isDark) {
    const reactions = [
      ('🙏', 'Amen'),
      ('🔥', 'Blessed'),
      ('❤️', 'Love'),
      ('🙌', 'Praise'),
    ];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF18181D) : Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: AppColors.primaryGold.withValues(alpha: 0.2),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.04),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'LIVE FELLOWSHIP REACTIONS',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.8,
              color: AppColors.primaryGold.withValues(alpha: 0.9),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: reactions.map((item) {
              return Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: Material(
                    color: AppColors.primaryGold
                        .withValues(alpha: isDark ? 0.12 : 0.09),
                    borderRadius: BorderRadius.circular(14),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => _spawnReaction(item.$1),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        child: Column(
                          children: [
                            Text(item.$1, style: const TextStyle(fontSize: 18)),
                            const SizedBox(height: 2),
                            Text(
                              item.$2,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: isDark ? Colors.white : Colors.black87,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildQuickActionTile({
    required bool isDark,
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return Material(
      color: isDark ? const Color(0xFF18181D) : Colors.white,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: AppColors.primaryGold.withValues(alpha: 0.22),
            ),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: AppColors.primaryGold.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, size: 19, color: AppColors.primaryGold),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: isDark ? Colors.white60 : Colors.black54,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStudioFeaturesCard(bool isDark) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF16161B) : Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.06),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'About Citygate Radio',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: isDark ? Colors.white : Colors.black87,
            ),
          ),
          const SizedBox(height: 10),
          _buildFeatureRow(
            isDark,
            Icons.high_quality_rounded,
            'Crystal-clear 128 kbps live audio stream',
          ),
          const SizedBox(height: 8),
          _buildFeatureRow(
            isDark,
            Icons.lock_clock_rounded,
            'Continues playing when screen is locked',
          ),
          const SizedBox(height: 8),
          _buildFeatureRow(
            isDark,
            Icons.phone_callback_rounded,
            'Automatically resumes after phone calls',
          ),
        ],
      ),
    );
  }

  Widget _buildFeatureRow(bool isDark, IconData icon, String text) {
    return Row(
      children: [
        Icon(icon, size: 17, color: AppColors.primaryGold),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 12.5,
              color: isDark ? Colors.white70 : Colors.black54,
            ),
          ),
        ),
      ],
    );
  }
}
