import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../../../core/constants/api_constants.dart';
import '../../../core/providers/audio_player_provider.dart';
import '../../../core/theme/app_colors.dart';
import '../../../main.dart';
import '../../widgets/custom_app_bar.dart';
import '../auth/auth_flow_page.dart';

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

class _RadioListener {
  final int? id;
  final String name;
  final String photoUrl;
  final bool isPlaying;
  _RadioListener({
    this.id,
    required this.name,
    required this.photoUrl,
    required this.isPlaying,
  });

  factory _RadioListener.fromJson(Map<String, dynamic> j) => _RadioListener(
        id: (j['id'] as num?)?.toInt(),
        name: (j['name']?.toString() ?? 'Member').trim(),
        photoUrl: j['photo_url']?.toString() ?? '',
        isPlaying: j['is_playing'] == true,
      );
}

class _RadioChatMessage {
  final String id;
  final String senderName;
  final String senderPhoto;
  final String text;
  _RadioChatMessage({
    required this.id,
    required this.senderName,
    required this.senderPhoto,
    required this.text,
  });

  factory _RadioChatMessage.fromJson(Map<String, dynamic> j) =>
      _RadioChatMessage(
        id: j['id']?.toString() ?? '',
        senderName: (j['sender_name']?.toString() ?? 'Member').trim(),
        senderPhoto: j['sender_photo']?.toString() ?? '',
        text: j['text']?.toString() ?? '',
      );
}

class LiveStreamPage extends ConsumerStatefulWidget {
  const LiveStreamPage({super.key});

  @override
  ConsumerState<LiveStreamPage> createState() => _LiveStreamPageState();
}

class _LiveStreamPageState extends ConsumerState<LiveStreamPage>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _pulseController;
  late final AnimationController _waveController;
  final List<_FloatingRadioReaction> _floatingReactions = [];
  final Random _rng = Random();
  int _reactionSeq = 0;
  int _waveStyleIndex = 0;
  Timer? _waveStyleTimer;

  bool _isLive = false;
  bool _isCheckingStatus = true;
  String? _broadcastTitle;
  String? _streamUrl;
  String? _lowStreamUrl;
  bool _dataSaverEnabled = false;
  int _pollTick = 0;
  String? _broadcastThumbnailUrl;
  bool _hasCustomThumbnail = false;
  String _streamSourceLabel = 'Citygate Radio';
  bool _isRadioRestream = false;
  int _restreamOffsetSeconds = 0;
  bool _isRadioLooping = false;
  int _listenerCount = 0;
  Timer? _statusPollTimer;
  final Map<String, int> _reactionCounts = {
    'amen': 0,
    'blessed': 0,
    'love': 0,
    'praise': 0,
  };
  int _pendingReactionTaps = 0;

  // Live Radio Chat & Connected Listeners state
  final TextEditingController _chatController = TextEditingController();
  bool _showLiveChat = true;
  bool _showAllPeople = false;
  bool _chatSending = false;
  bool _showChatEmojis = false;
  static const List<String> _chatEmojis = [
    '🙏', '🔥', '❤️', '🙌', '👏', '✨', '😊', '😂',
    '🥹', '😭', '🕊️', '💯', '🎶', '⛪', '📖', '💪',
    '🎉', '🥳', '😍', '🤩', '😇', '🤗', '🫶', '🤝',
    '💃', '🕺', '🎺', '🎹', '🥁', '🎤', '🌟', '⭐',
    '💛', '🧡', '💜', '💙', '💚', '🤍', '💖', '💕',
    '👑', '🌈', '☀️', '🌅', '🌿', '🌸', '🌺', '🌹',
    '👍', '👌', '✌️', '☝️', '🤲', '🙇', '🧎', '🔊',
    '🎧', '📻', '✍️', '📝', '💬', '🗣️', '🔔', '🎊',
  ];
  List<_RadioListener> _radioListeners = [];
  int _radioGuestCount = 0;
  List<_RadioChatMessage> _radioChatMessages = [];
  Timer? _radioHeartbeatTimer;
  late final String _radioClientId =
      'app_${DateTime.now().microsecondsSinceEpoch}_${_rng.nextInt(9999)}';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WakelockPlus.enable();

    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat(reverse: true);

    _waveController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    )..repeat();

    _waveStyleTimer = Timer.periodic(
      const Duration(seconds: 10),
      (_) {
        if (mounted) {
          setState(() => _waveStyleIndex = (_waveStyleIndex + 1) % 4);
        }
      },
    );

    _loadDataSaverPref();
    _fetchLiveStatus();
    _fetchRadioChat();
    _statusPollTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) {
        _pollTick++;
        if (_dataSaverEnabled) {
          if (_pollTick % 4 == 0) {
            _fetchLiveStatus(silent: true);
          }
          return;
        }
        _fetchLiveStatus(silent: true);
        if (_isLive) {
          _fetchRadioChat();
        }
      },
    );
    _radioHeartbeatTimer = Timer.periodic(
      const Duration(seconds: 45),
      (_) => _sendRadioHeartbeat(),
    );
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _sendRadioHeartbeat());
  }

  Future<void> _loadDataSaverPref() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getBool('radio_data_saver') ?? false;
      if (mounted && saved != _dataSaverEnabled) {
        setState(() => _dataSaverEnabled = saved);
      }
    } catch (_) {}
  }

  Future<void> _toggleDataSaver(bool value) async {
    HapticFeedback.selectionClick();
    setState(() => _dataSaverEnabled = value);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('radio_data_saver', value);
    } catch (_) {}
    final audioProvider = ref.read(audioPlayerChangeNotifierProvider);
    if (_isLive &&
        audioProvider.isLiveStream &&
        audioProvider.isPlaying &&
        _lowStreamUrl != null &&
        _lowStreamUrl!.isNotEmpty) {
      final targetUrl = value ? _lowStreamUrl! : _streamUrl!;
      try {
        await audioProvider.playLiveStream(
          targetUrl,
          title: _broadcastTitle ?? 'Citygate Radio',
          subtitle: 'Citygate Radio',
          artworkUrl: _broadcastThumbnailUrl,
          initialPosition: _isRadioRestream && _restreamOffsetSeconds > 0
              ? Duration(seconds: _restreamOffsetSeconds)
              : null,
          isLooping: _isRadioRestream && _isRadioLooping,
        );
      } catch (_) {}
    }
  }

  Future<String?> _getAuthToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('access_token');
  }

  Future<void> _sendRadioHeartbeat({bool leaving = false}) async {
    try {
      final token = await _getAuthToken();
      final isPlaying = !leaving &&
          ref.read(audioPlayerChangeNotifierProvider).isLiveStream &&
          ref.read(audioPlayerChangeNotifierProvider).isPlaying;
      final headers = <String, String>{'Content-Type': 'application/json'};
      if (token != null && token.isNotEmpty) {
        headers['Authorization'] = 'Bearer $token';
      }
      final resp = await http
          .post(
            Uri.parse('${ApiConstants.baseUrl}/livestream/heartbeat/'),
            headers: headers,
            body: jsonEncode({
              'client_id': _radioClientId,
              'is_playing': isPlaying,
              'leaving': leaving,
            }),
          )
          .timeout(const Duration(seconds: 6));
      if (!leaving && resp.statusCode == 200 && mounted) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final rawList = (data['listeners'] as List?) ?? const [];
        setState(() {
          _radioListeners = rawList
              .whereType<Map<String, dynamic>>()
              .map(_RadioListener.fromJson)
              .toList();
          _radioGuestCount = (data['guest_count'] as num?)?.toInt() ?? 0;
        });
      }
    } catch (_) {}
  }

  Future<void> _fetchRadioChat() async {
    try {
      final resp = await http
          .get(Uri.parse('${ApiConstants.baseUrl}/livestream/chat/'))
          .timeout(const Duration(seconds: 6));
      if (resp.statusCode == 200 && mounted) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final rawMsgs = (data['messages'] as List?) ?? const [];
        setState(() {
          _radioChatMessages = rawMsgs
              .whereType<Map<String, dynamic>>()
              .map(_RadioChatMessage.fromJson)
              .toList();
        });
      }
    } catch (_) {}
  }

  void _insertChatEmoji(String emoji) {
    HapticFeedback.selectionClick();
    final text = _chatController.text;
    final sel = _chatController.selection;
    final start = sel.isValid && sel.start >= 0 ? sel.start : text.length;
    final end = sel.isValid && sel.end >= 0 ? sel.end : text.length;
    final updated = text.replaceRange(start, end, emoji);
    _chatController.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: start + emoji.length),
    );
  }

  Future<void> _sendLiveChatMessage() async {
    final text = _chatController.text.trim();
    if (text.isEmpty || _chatSending) return;
    final auth = ref.read(authChangeNotifierProvider);
    final me = auth.user;
    final token = await _getAuthToken();
    if (!auth.isAuthenticated || me == null || token == null || token.isEmpty) {
      if (mounted) AuthFlowPage.open(context);
      return;
    }

    HapticFeedback.lightImpact();
    _chatController.clear();
    setState(() => _chatSending = true);
    try {
      // Ensure this user's active radio connection heartbeat is registered
      final isRegistered =
          _radioListeners.any((l) => l.id?.toString() == me.id);
      if (!isRegistered) {
        await _sendRadioHeartbeat();
      }
      final resp = await http
          .post(
            Uri.parse('${ApiConstants.baseUrl}/livestream/chat/'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
            },
            body: jsonEncode({'text': text}),
          )
          .timeout(const Duration(seconds: 6));
      if ((resp.statusCode == 200 || resp.statusCode == 201) && mounted) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final rawMsgs = (data['messages'] as List?) ?? const [];
        setState(() {
          _radioChatMessages = rawMsgs
              .whereType<Map<String, dynamic>>()
              .map(_RadioChatMessage.fromJson)
              .toList();
        });
      } else if (resp.statusCode == 403 && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Connect to Citygate Radio to send messages.'),
          ),
        );
      }
    } catch (_) {}
    if (mounted) {
      setState(() => _chatSending = false);
    }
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
        final lowUrl = data['low_stream_url']?.toString().trim();
        final title = data['title']?.toString().trim();
        final listeners = (data['listener_count'] as num?)?.toInt() ?? 0;
        final rawSource = data['source']?.toString().trim().toLowerCase() ?? '';
        final thumbUrl = data['thumbnail_url']?.toString().trim();
        final hasCustomThumb = data['has_custom_thumbnail'] == true;
        final isRestream = data['is_restream'] == true;
        final offsetSec = (data['offset_seconds'] as num?)?.toInt() ?? 0;
        final isLooping = data['is_looping'] == true;
        final rawReactions = data['reactions'];
        if (mounted) {
          setState(() {
            _isLive = isLive && url != null && url.isNotEmpty;
            _streamUrl = url;
            _lowStreamUrl = (lowUrl != null && lowUrl.isNotEmpty) ? lowUrl : null;
            _broadcastThumbnailUrl =
                (thumbUrl != null && thumbUrl.isNotEmpty) ? thumbUrl : null;
            _hasCustomThumbnail = hasCustomThumb;
            _streamSourceLabel =
                rawSource == 'mixlr' ? 'Mixlr' : 'Citygate Radio';
            _isRadioRestream = isRestream;
            _restreamOffsetSeconds = offsetSec;
            _isRadioLooping = isLooping;
            _broadcastTitle = (title != null && title.isNotEmpty)
                ? title
                : 'Citygate Radio';
            _listenerCount = listeners;
            if (rawReactions is Map) {
              _applyServerReactions(rawReactions);
            }
            final rawListeners = data['radio_listeners'];
            if (rawListeners is List) {
              _radioListeners = rawListeners
                  .whereType<Map<String, dynamic>>()
                  .map(_RadioListener.fromJson)
                  .toList();
            }
            if (data['radio_guest_count'] != null) {
              _radioGuestCount =
                  (data['radio_guest_count'] as num?)?.toInt() ?? 0;
            }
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

  void _applyServerReactions(Map rawReactions) {
    for (final key in ['amen', 'blessed', 'love', 'praise']) {
      final serverVal = (rawReactions[key] as num?)?.toInt() ?? 0;
      final currentVal = _reactionCounts[key] ?? 0;
      _reactionCounts[key] =
          _pendingReactionTaps > 0 ? max(serverVal, currentVal) : serverVal;
    }
  }

  String _formatReactionCount(int count) {
    if (count >= 1000000) {
      return '${(count / 1000000).toStringAsFixed(1)}M';
    }
    if (count >= 1000) {
      return '${(count / 1000).toStringAsFixed(1)}K';
    }
    return '$count';
  }

  Future<void> _sendReaction(String key, String emoji) async {
    if (!_isLive) return;
    _spawnReaction(emoji);
    setState(() {
      _reactionCounts[key] = (_reactionCounts[key] ?? 0) + 1;
      _pendingReactionTaps++;
    });

    try {
      final resp = await http
          .post(
            Uri.parse('${ApiConstants.baseUrl}/livestream/react/'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'reaction': key}),
          )
          .timeout(const Duration(seconds: 6));
      if (resp.statusCode == 200 && mounted) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final rawReactions = data['reactions'];
        setState(() {
          _pendingReactionTaps = max(0, _pendingReactionTaps - 1);
          if (rawReactions is Map) {
            _applyServerReactions(rawReactions);
          }
        });
        return;
      }
    } catch (_) {}

    if (mounted) {
      setState(() {
        _pendingReactionTaps = max(0, _pendingReactionTaps - 1);
      });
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
    _radioHeartbeatTimer?.cancel();
    _waveStyleTimer?.cancel();
    _pulseController.dispose();
    _waveController.dispose();
    _chatController.dispose();
    _sendRadioHeartbeat(leaving: true);
    super.dispose();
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
                  const SizedBox(height: 16),
                  _buildInteractiveListenersBar(isDark),
                  const SizedBox(height: 16),
                  _buildLiveChatCard(isDark),
                  const SizedBox(height: 16),
                  _buildQuickActionTile(
                    isDark: isDark,
                    icon: Icons.library_music_rounded,
                    title: 'Past Messages',
                    subtitle: 'Messages library',
                    onTap: () {
                      HapticFeedback.lightImpact();
                      ref.read(mainTabIndexProvider.notifier).state = 1;
                    },
                  ),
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
      width: double.infinity,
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
      child: ClipRRect(
        borderRadius: BorderRadius.circular(27),
        child: Stack(
          children: [
            if (isPlayingThis)
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedBuilder(
                    animation: _waveController,
                    builder: (_, __) => CustomPaint(
                      painter: _RadioWavePainter(
                        progress: _waveController.value,
                        styleIndex: _waveStyleIndex,
                        ambient: true,
                      ),
                    ),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 24, 22, 24),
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

          // Pulsing Studio Emblem with expanding acoustic rings when playing
          AnimatedBuilder(
            animation: Listenable.merge([_pulseController, _waveController]),
            builder: (_, __) {
              final haloScale = isPlayingThis
                  ? (1.0 + _pulseController.value * 0.14)
                  : (_isLive ? 1.0 + _pulseController.value * 0.06 : 1.0);
              final ring1 = _waveController.value;
              final ring2 = (_waveController.value + 0.5) % 1.0;
              return Stack(
                alignment: Alignment.center,
                children: [
                  if (isPlayingThis) ...[
                    Transform.scale(
                      scale: 0.95 + ring1 * 0.65,
                      child: Container(
                        width: 112,
                        height: 112,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: AppColors.primaryGold
                                .withValues(alpha: (1.0 - ring1) * 0.55),
                            width: 1.8,
                          ),
                        ),
                      ),
                    ),
                    Transform.scale(
                      scale: 0.95 + ring2 * 0.65,
                      child: Container(
                        width: 112,
                        height: 112,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: const Color(0xFFFFD56B)
                                .withValues(alpha: (1.0 - ring2) * 0.45),
                            width: 1.4,
                          ),
                        ),
                      ),
                    ),
                  ],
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
                  GestureDetector(
                    onTap: isPlayingThis
                        ? () {
                            HapticFeedback.selectionClick();
                            setState(() => _waveStyleIndex = (_waveStyleIndex + 1) % 4);
                          }
                        : null,
                    child: Container(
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
                      child: ClipOval(
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            if (_hasCustomThumbnail &&
                                _broadcastThumbnailUrl != null)
                              Positioned.fill(
                                child: Image.network(
                                  _broadcastThumbnailUrl!,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) =>
                                      const SizedBox.shrink(),
                                ),
                              ),
                            if (isPlayingThis &&
                                _hasCustomThumbnail &&
                                _broadcastThumbnailUrl != null)
                              Positioned.fill(
                                child: Container(
                                  color: Colors.black.withValues(alpha: 0.38),
                                ),
                              ),
                            if (isPlayingThis)
                              _buildAnimatedEqualizer()
                            else if (!_hasCustomThumbnail ||
                                _broadcastThumbnailUrl == null)
                              Icon(
                                _isLive
                                    ? Icons.podcasts_rounded
                                    : Icons.radio_rounded,
                                size: 50,
                                color: AppColors.primaryGold,
                              ),
                          ],
                        ),
                      ),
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
                : 'The Citygate Live • Pull down to refresh',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.72),
              fontSize: 13.5,
              height: 1.4,
            ),
          ),
          if (_isLive) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
              decoration: BoxDecoration(
                color: AppColors.primaryGold.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: AppColors.primaryGold.withValues(alpha: 0.35),
                ),
              ),
              child: Text(
                'Source: $_streamSourceLabel',
                style: const TextStyle(
                  color: AppColors.primaryGold,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.3,
                ),
              ),
            ),
          ],
          const SizedBox(height: 18),

          if (isPlayingThis) ...[
            _buildLiveWaveStrip(),
            const SizedBox(height: 18),
          ] else
            const SizedBox(height: 8),

          // Primary CTA Button
          SizedBox(
            width: double.infinity,
            height: 54,
            child: ElevatedButton.icon(
              onPressed: () async {
                HapticFeedback.mediumImpact();
                if (isLoadingThis || isPlayingThis) {
                  await audioProvider.stopLiveStream();
                  return;
                }
                if (!_isLive || _streamUrl == null) {
                  await _fetchLiveStatus();
                  return;
                }
                try {
                  final playUrl = (_dataSaverEnabled &&
                          _lowStreamUrl != null &&
                          _lowStreamUrl!.isNotEmpty)
                      ? _lowStreamUrl!
                      : _streamUrl!;
                  await audioProvider.playLiveStream(
                    playUrl,
                    title: _broadcastTitle ?? 'Citygate Radio',
                    subtitle: 'Citygate Radio',
                    artworkUrl: _broadcastThumbnailUrl,
                    initialPosition: _isRadioRestream && _restreamOffsetSeconds > 0
                        ? Duration(seconds: _restreamOffsetSeconds)
                        : null,
                    isLooping: _isRadioRestream && _isRadioLooping,
                  );
                } catch (_) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                            'Could not connect right now. Tap Listen Live to try again.'),
                        duration: Duration(seconds: 3),
                      ),
                    );
                  }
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
                            ? 'Connecting... (Tap to cancel)'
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
          const SizedBox(height: 14),
          // Volume & Audio Boost Slider
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.10),
              ),
            ),
            child: Row(
              children: [
                GestureDetector(
                  onTap: () {
                    final next = audioProvider.radioVolume > 0 ? 0.0 : 1.5;
                    audioProvider.setRadioVolume(next);
                  },
                  child: Icon(
                    audioProvider.radioVolume <= 0.01
                        ? Icons.volume_off_rounded
                        : (audioProvider.radioVolume > 1.05
                            ? Icons.volume_up_rounded
                            : Icons.volume_down_rounded),
                    color: AppColors.primaryGold,
                    size: 20,
                  ),
                ),
                Expanded(
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 3.5,
                      thumbShape:
                          const RoundSliderThumbShape(enabledThumbRadius: 7),
                      overlayShape:
                          const RoundSliderOverlayShape(overlayRadius: 14),
                      activeTrackColor: AppColors.primaryGold,
                      inactiveTrackColor: Colors.white.withValues(alpha: 0.18),
                      thumbColor: const Color(0xFFFFE082),
                    ),
                    child: Slider(
                      value: audioProvider.radioVolume,
                      min: 0.0,
                      max: 2.0,
                      onChanged: (val) => audioProvider.setRadioVolume(val),
                    ),
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: audioProvider.radioVolume > 1.05
                        ? AppColors.primaryGold.withValues(alpha: 0.22)
                        : Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    '${(audioProvider.radioVolume * 100).round()}%',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: audioProvider.radioVolume > 1.05
                          ? const Color(0xFFFFE082)
                          : Colors.white70,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          // Radio Data Saver Toggle
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => _toggleDataSaver(!_dataSaverEnabled),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: _dataSaverEnabled
                    ? Colors.greenAccent.withValues(alpha: 0.14)
                    : Colors.white.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: _dataSaverEnabled
                      ? Colors.greenAccent.withValues(alpha: 0.5)
                      : Colors.white.withValues(alpha: 0.10),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.data_saver_on_rounded,
                    size: 18,
                    color: _dataSaverEnabled
                        ? Colors.greenAccent
                        : Colors.white60,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _dataSaverEnabled
                          ? ((_lowStreamUrl != null && _lowStreamUrl!.isNotEmpty)
                              ? 'Data Saver ON • 48 kbps low-data audio'
                              : 'Data Saver ON • Reduced background data')
                          : 'Data Saver (Use less mobile data)',
                      style: TextStyle(
                        color: _dataSaverEnabled
                            ? Colors.greenAccent
                            : Colors.white70,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  SizedBox(
                    height: 24,
                    child: Switch(
                      value: _dataSaverEnabled,
                      onChanged: _toggleDataSaver,
                      activeThumbColor: Colors.greenAccent,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLiveWaveStrip() {
    const waveNames = ['Aurora', 'Spectrum', 'Helix', 'Pulse'];
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        setState(() => _waveStyleIndex = (_waveStyleIndex + 1) % 4);
      },
      child: Container(
        width: double.infinity,
        height: 62,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.26),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: AppColors.primaryGold.withValues(alpha: 0.28),
          ),
        ),
        child: Stack(
          children: [
            Positioned.fill(
              child: AnimatedBuilder(
                animation: _waveController,
                builder: (_, __) => CustomPaint(
                  painter: _RadioWavePainter(
                    progress: _waveController.value,
                    styleIndex: _waveStyleIndex,
                    ambient: false,
                  ),
                ),
              ),
            ),
            Positioned(
              top: 0,
              right: 2,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: AppColors.primaryGold.withValues(alpha: 0.3),
                  ),
                ),
                child: Text(
                  '${waveNames[_waveStyleIndex]} • Tap',
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primaryGold.withValues(alpha: 0.95),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAnimatedEqualizer() {
    final t = _waveController.value;
    final heights = [
      14.0 + (sin(t * pi * 2 * 1) + 1) * 10.0,
      18.0 + (cos(t * pi * 2 * 2 + 0.5) + 1) * 14.0,
      24.0 + (sin(t * pi * 2 * 2 + 1.1) + 1) * 15.0,
      28.0 + (cos(t * pi * 2 * 3 + 0.3) + 1) * 14.0,
      24.0 + (sin(t * pi * 2 * 2 + 2.0) + 1) * 15.0,
      18.0 + (cos(t * pi * 2 * 2 + 2.7) + 1) * 14.0,
      14.0 + (sin(t * pi * 2 * 1 + 3.4) + 1) * 10.0,
    ];
    return Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: heights
          .map(
            (h) => Container(
              width: 4.2,
              height: h.clamp(10.0, 52.0),
              margin: const EdgeInsets.symmetric(horizontal: 2.3),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFFFFE082), AppColors.primaryGold],
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                ),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          )
          .toList(),
    );
  }

  Widget _buildReactionsStrip(bool isDark) {
    const reactions = [
      ('amen', '🙏', 'Amen'),
      ('blessed', '🔥', 'Blessed'),
      ('love', '❤️', 'Love'),
      ('praise', '🙌', 'Praise'),
    ];
    final totalReactions =
        _reactionCounts.values.fold<int>(0, (sum, v) => sum + v);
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
          Row(
            children: [
              Text(
                'LIVE REACTIONS',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.8,
                  color: AppColors.primaryGold.withValues(alpha: 0.9),
                ),
              ),
              const Spacer(),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: _isLive
                      ? AppColors.primaryGold.withValues(alpha: 0.14)
                      : (isDark
                          ? Colors.white.withValues(alpha: 0.08)
                          : Colors.black.withValues(alpha: 0.06)),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _isLive
                      ? '${_formatReactionCount(totalReactions)} total'
                      : 'Active when live',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: _isLive
                        ? AppColors.primaryGold
                        : (isDark ? Colors.white54 : Colors.black45),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Opacity(
            opacity: _isLive ? 1.0 : 0.45,
            child: Row(
              children: reactions.map((item) {
                final count = _reactionCounts[item.$1] ?? 0;
                return Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: Material(
                      color: _isLive
                          ? AppColors.primaryGold
                              .withValues(alpha: isDark ? 0.12 : 0.09)
                          : (isDark
                              ? Colors.white.withValues(alpha: 0.05)
                              : Colors.black.withValues(alpha: 0.04)),
                      borderRadius: BorderRadius.circular(14),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: _isLive
                            ? () => _sendReaction(item.$1, item.$2)
                            : null,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 9),
                          child: Column(
                            children: [
                              Text(item.$2, style: const TextStyle(fontSize: 18)),
                              const SizedBox(height: 2),
                              Text(
                                item.$3,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: isDark ? Colors.white : Colors.black87,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 7, vertical: 1.5),
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? Colors.black.withValues(alpha: 0.28)
                                      : Colors.white.withValues(alpha: 0.85),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  _isLive ? _formatReactionCount(count) : '0',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    color: _isLive && count > 0
                                        ? AppColors.primaryGold
                                        : (isDark
                                            ? Colors.white54
                                            : Colors.black45),
                                  ),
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
          ),
        ],
      ),
    );
  }

  Widget _buildInteractiveListenersBar(bool isDark) {
    final activePeople = _radioListeners;
    final totalConnected = activePeople.length + _radioGuestCount;
    if (totalConnected == 0) return const SizedBox.shrink();

    const maxPreview = 6;
    final hasMany = activePeople.length > maxPreview;
    final visiblePeople =
        _showAllPeople ? activePeople : activePeople.take(maxPreview).toList();

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF18181D) : Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: AppColors.primaryGold.withValues(alpha: 0.2),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.people_alt_rounded,
                  size: 16, color: AppColors.primaryGold),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  'LISTENERS ONLINE ($totalConnected)',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8,
                    color: AppColors.primaryGold.withValues(alpha: 0.95),
                  ),
                ),
              ),
              if (hasMany)
                GestureDetector(
                  onTap: () => setState(() => _showAllPeople = !_showAllPeople),
                  child: Text(
                    _showAllPeople
                        ? 'Show less'
                        : '+${activePeople.length - maxPreview} more',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primaryGold,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ...visiblePeople.map((m) {
                return Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: AppColors.primaryGold
                        .withValues(alpha: isDark ? 0.12 : 0.08),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: m.isPlaying
                          ? Colors.redAccent.withValues(alpha: 0.55)
                          : AppColors.primaryGold.withValues(alpha: 0.25),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircleAvatar(
                        radius: 10,
                        backgroundColor:
                            AppColors.primaryGold.withValues(alpha: 0.25),
                        backgroundImage: m.photoUrl.isNotEmpty
                            ? NetworkImage(m.photoUrl)
                            : null,
                        child: m.photoUrl.isEmpty
                            ? Text(
                                m.name.isNotEmpty
                                    ? m.name[0].toUpperCase()
                                    : '?',
                                style: const TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: AppColors.primaryGold,
                                ),
                              )
                            : null,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        m.name.split(' ').first,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: m.isPlaying
                              ? Colors.redAccent
                              : const Color(0xFF22C55E),
                        ),
                      ),
                    ],
                  ),
                );
              }),
              if (_radioGuestCount > 0)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.06)
                        : Colors.black.withValues(alpha: 0.05),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '+ $_radioGuestCount guest${_radioGuestCount == 1 ? '' : 's'}',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white70 : Colors.black54,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLiveChatCard(bool isDark) {
    final auth = ref.watch(authChangeNotifierProvider);
    final allMsgs = _radioChatMessages;
    final visibleMsgs = allMsgs.length > 25
        ? allMsgs.sublist(allMsgs.length - 25)
        : allMsgs;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF18181D) : Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: AppColors.primaryGold.withValues(alpha: 0.22),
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
          Row(
            children: [
              const Icon(Icons.forum_rounded,
                  size: 16, color: AppColors.primaryGold),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  'LIVE CHAT',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8,
                    color: AppColors.primaryGold.withValues(alpha: 0.95),
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: () => setState(() => _showLiveChat = !_showLiveChat),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: Icon(
                  _showLiveChat
                      ? Icons.visibility_off_rounded
                      : Icons.visibility_rounded,
                  size: 14,
                  color: AppColors.primaryGold,
                ),
                label: Text(
                  _showLiveChat ? 'Hide' : 'Show (${allMsgs.length})',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primaryGold,
                  ),
                ),
              ),
            ],
          ),
          if (_showLiveChat) ...[
            const SizedBox(height: 10),
            if (!auth.isAuthenticated)
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: TextButton.icon(
                    onPressed: () => AuthFlowPage.open(context),
                    icon: const Icon(Icons.login_rounded,
                        size: 16, color: AppColors.primaryGold),
                    label: const Text(
                      'Sign in to chat live with members',
                      style: TextStyle(
                        color: AppColors.primaryGold,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              )
            else ...[
              if (visibleMsgs.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    'Be the first to say Amen or share a word during the broadcast!',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: isDark ? Colors.white54 : Colors.black54,
                    ),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(
                    minHeight: 120,
                    maxHeight: 280,
                  ),
                  child: ShaderMask(
                    shaderCallback: (bounds) => const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.transparent, Colors.white, Colors.white],
                      stops: [0.0, 0.08, 1.0],
                    ).createShader(bounds),
                    blendMode: BlendMode.dstIn,
                    child: SingleChildScrollView(
                      reverse: true,
                      child: Column(
                        children: visibleMsgs.map((msg) {
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 7),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            CircleAvatar(
                              radius: 11,
                              backgroundColor:
                                  AppColors.primaryGold.withValues(alpha: 0.2),
                              child: Text(
                                msg.senderName.isNotEmpty
                                    ? msg.senderName[0].toUpperCase()
                                    : '?',
                                style: const TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: AppColors.primaryGold,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.06)
                                      : const Color(0xFFF6F4EF),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: RichText(
                                  text: TextSpan(
                                    children: [
                                      TextSpan(
                                        text: '${msg.senderName.split(' ').first}: ',
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.primaryGold,
                                        ),
                                      ),
                                      TextSpan(
                                        text: msg.text,
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          color: isDark
                                              ? Colors.white
                                              : Colors.black87,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              // Quick reaction emojis in chat (always visible)
              SizedBox(
                height: 32,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: 12,
                  separatorBuilder: (_, __) => const SizedBox(width: 6),
                  itemBuilder: (context, idx) {
                    final emoji = _chatEmojis[idx];
                    return InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () => _insertChatEmoji(emoji),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 9, vertical: 4),
                        decoration: BoxDecoration(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.06)
                              : const Color(0xFFF6F4EF),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Text(
                          emoji,
                          style: const TextStyle(fontSize: 16),
                        ),
                      ),
                    );
                  },
                ),
              ),
              if (_showChatEmojis) ...[
                const SizedBox(height: 8),
                Container(
                  height: 148,
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.04)
                        : const Color(0xFFF6F4EF),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: isDark ? Colors.white12 : Colors.black12,
                    ),
                  ),
                  child: GridView.builder(
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 8,
                      mainAxisSpacing: 6,
                      crossAxisSpacing: 6,
                    ),
                    itemCount: _chatEmojis.length,
                    itemBuilder: (context, idx) {
                      final emoji = _chatEmojis[idx];
                      return InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => _insertChatEmoji(emoji),
                        child: Center(
                          child: Text(
                            emoji,
                            style: const TextStyle(fontSize: 20),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
              const SizedBox(height: 8),
              Row(
                children: [
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                        minWidth: 34, minHeight: 34),
                    icon: Icon(
                      _showChatEmojis
                          ? Icons.keyboard_alt_outlined
                          : Icons.emoji_emotions_outlined,
                      size: 21,
                      color: _showChatEmojis
                          ? AppColors.primaryGold
                          : (isDark ? Colors.white60 : Colors.black54),
                    ),
                    tooltip: 'More emojis',
                    onPressed: () {
                      setState(() => _showChatEmojis = !_showChatEmojis);
                    },
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: TextField(
                      controller: _chatController,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _sendLiveChatMessage(),
                      style: TextStyle(
                        fontSize: 13.5,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                      decoration: InputDecoration(
                        hintText: 'Say Amen or share a thought...',
                        hintStyle: TextStyle(
                          fontSize: 13,
                          color: isDark ? Colors.white38 : Colors.black45,
                        ),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 10),
                        filled: true,
                        fillColor: isDark
                            ? Colors.white.withValues(alpha: 0.06)
                            : const Color(0xFFF6F4EF),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(22),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  CircleAvatar(
                    radius: 19,
                    backgroundColor: AppColors.primaryGold,
                    child: IconButton(
                      padding: EdgeInsets.zero,
                      icon: _chatSending
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.black,
                              ),
                            )
                          : const Icon(Icons.send_rounded,
                              size: 18, color: Colors.black),
                      onPressed: _chatSending ? null : _sendLiveChatMessage,
                    ),
                  ),
                ],
              ),
            ],
          ],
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
}

class _RadioWavePainter extends CustomPainter {
  final double progress;
  final int styleIndex;
  final bool ambient;

  const _RadioWavePainter({
    required this.progress,
    required this.styleIndex,
    required this.ambient,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final phase = progress * pi * 2;
    if (ambient) {
      _paintAuroraWaves(canvas, size, phase, opacityScale: 0.16);
      return;
    }

    switch (styleIndex % 4) {
      case 0:
        _paintAuroraWaves(canvas, size, phase, opacityScale: 1.0);
        break;
      case 1:
        _paintSpectrumBars(canvas, size, phase);
        break;
      case 2:
        _paintHarmonicHelix(canvas, size, phase);
        break;
      default:
        _paintAcousticPulse(canvas, size, phase);
        break;
    }
  }

  void _paintAuroraWaves(
    Canvas canvas,
    Size size,
    double phase, {
    required double opacityScale,
  }) {
    final midY = size.height * (ambient ? 0.62 : 0.55);
    final configs = [
      (amp: size.height * 0.24, freq: 2.0, speed: 1.0, alpha: 0.90, width: 2.4, color: AppColors.primaryGold),
      (amp: size.height * 0.18, freq: 3.0, speed: -1.0, alpha: 0.60, width: 1.8, color: const Color(0xFFFFE082)),
      (amp: size.height * 0.13, freq: 4.0, speed: 2.0, alpha: 0.40, width: 1.4, color: const Color(0xFFFFB74D)),
    ];

    for (final cfg in configs) {
      final path = Path();
      for (double x = 0; x <= size.width; x += 3) {
        final norm = x / size.width;
        final envelope = sin(norm * pi);
        final y = midY +
            sin(norm * pi * 2 * cfg.freq + phase * cfg.speed) *
                cfg.amp *
                envelope;
        if (x == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      final paint = Paint()
        ..color = cfg.color.withValues(alpha: cfg.alpha * opacityScale)
        ..style = PaintingStyle.stroke
        ..strokeWidth = cfg.width
        ..strokeCap = StrokeCap.round;
      canvas.drawPath(path, paint);
    }
  }

  void _paintSpectrumBars(Canvas canvas, Size size, double phase) {
    const barCount = 24;
    final slotWidth = size.width / barCount;
    final barWidth = (slotWidth * 0.52).clamp(2.5, 6.0);
    final midY = size.height * 0.54;

    for (int i = 0; i < barCount; i++) {
      final norm = i / (barCount - 1);
      final envelope = 0.35 + 0.65 * sin(norm * pi);
      final wave = 0.5 +
          0.5 *
              sin(phase * 2 + i * 0.55) *
              cos(phase + i * 0.25);
      final barH = (6.0 + wave * size.height * 0.64 * envelope)
          .clamp(6.0, size.height * 0.82);

      final rect = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(i * slotWidth + slotWidth / 2, midY),
          width: barWidth,
          height: barH,
        ),
        const Radius.circular(4),
      );
      final paint = Paint()
        ..shader = const LinearGradient(
          colors: [Color(0xFFFFE082), AppColors.primaryGold],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ).createShader(rect.outerRect);
      canvas.drawRRect(rect, paint);
    }
  }

  void _paintHarmonicHelix(Canvas canvas, Size size, double phase) {
    final midY = size.height * 0.54;
    final amp = size.height * 0.28;
    final pathA = Path();
    final pathB = Path();

    for (double x = 0; x <= size.width; x += 3) {
      final norm = x / size.width;
      final env = sin(norm * pi);
      final yA = midY + sin(norm * pi * 4 + phase * 2) * amp * env;
      final yB = midY + sin(norm * pi * 4 + phase * 2 + pi) * amp * env;
      if (x == 0) {
        pathA.moveTo(x, yA);
        pathB.moveTo(x, yB);
      } else {
        pathA.lineTo(x, yA);
        pathB.lineTo(x, yB);
      }
    }

    canvas.drawPath(
      pathA,
      Paint()
        ..color = AppColors.primaryGold.withValues(alpha: 0.92)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawPath(
      pathB,
      Paint()
        ..color = const Color(0xFFFFE082).withValues(alpha: 0.65)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round,
    );

    final dotPaint = Paint()..color = const Color(0xFFFFF3C4);
    for (int i = 1; i < 8; i++) {
      final norm = i / 8.0;
      final x = norm * size.width;
      final env = sin(norm * pi);
      final y = midY + sin(norm * pi * 4 + phase * 2) * amp * env;
      canvas.drawCircle(Offset(x, y), 2.3, dotPaint);
    }
  }

  void _paintAcousticPulse(Canvas canvas, Size size, double phase) {
    final midY = size.height * 0.54;
    final upper = Path();
    final lower = Path();

    for (double x = 0; x <= size.width; x += 3) {
      final norm = x / size.width;
      final env = pow(sin(norm * pi), 1.4).toDouble();
      final mod = (0.45 + 0.55 * sin(norm * pi * 6 - phase * 2).abs()) *
          size.height *
          0.34 *
          env;
      if (x == 0) {
        upper.moveTo(x, midY - mod);
        lower.moveTo(x, midY + mod);
      } else {
        upper.lineTo(x, midY - mod);
        lower.lineTo(x, midY + mod);
      }
    }

    final fillPath = Path.from(upper);
    for (double x = size.width; x >= 0; x -= 3) {
      final norm = x / size.width;
      final env = pow(sin(norm * pi), 1.4).toDouble();
      final mod = (0.45 + 0.55 * sin(norm * pi * 6 - phase * 2).abs()) *
          size.height *
          0.34 *
          env;
      fillPath.lineTo(x, midY + mod);
    }
    fillPath.close();

    canvas.drawPath(
      fillPath,
      Paint()
        ..shader = LinearGradient(
          colors: [
            AppColors.primaryGold.withValues(alpha: 0.12),
            AppColors.primaryGold.withValues(alpha: 0.42),
            AppColors.primaryGold.withValues(alpha: 0.12),
          ],
        ).createShader(Rect.fromLTWH(0, 0, size.width, size.height)),
    );

    final strokePaint = Paint()
      ..color = const Color(0xFFFFE082).withValues(alpha: 0.9)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8;
    canvas.drawPath(upper, strokePaint);
    canvas.drawPath(lower, strokePaint);
  }

  @override
  bool shouldRepaint(covariant _RadioWavePainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.styleIndex != styleIndex ||
        oldDelegate.ambient != ambient;
  }
}
