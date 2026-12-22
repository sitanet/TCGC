import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../../../core/constants/api_constants.dart';
import '../../../core/providers/audio_player_provider.dart';
import '../../../core/theme/app_colors.dart';
import '../../../data/services/notification_service.dart';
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

class _RadioChatMessage {
  final String id;
  final String senderName;
  final String senderPhoto;
  final String text;
  final double? ts;
  final String? replyToSender;
  final String? replyToText;
  final Map<String, List<String>> reactions;
  final bool isHelpdesk;
  _RadioChatMessage({
    required this.id,
    required this.senderName,
    required this.senderPhoto,
    required this.text,
    this.ts,
    this.replyToSender,
    this.replyToText,
    this.reactions = const {},
    this.isHelpdesk = false,
  });

  factory _RadioChatMessage.fromJson(Map<String, dynamic> j) {
    final reply = j['reply_to'];
    final rawReacts = j['reactions'];
    final parsedReacts = <String, List<String>>{};
    if (rawReacts is Map) {
      rawReacts.forEach((k, v) {
        if (v is List && v.isNotEmpty) {
          parsedReacts[k.toString()] = v.map((e) => e.toString()).toList();
        }
      });
    }
    return _RadioChatMessage(
      id: j['id']?.toString() ?? '',
      senderName: (j['sender_name']?.toString() ?? 'Member').trim(),
      senderPhoto: j['sender_photo']?.toString() ?? '',
      text: j['text']?.toString() ?? '',
      ts: (j['ts'] as num?)?.toDouble(),
      replyToSender:
          reply is Map ? reply['sender_name']?.toString() : null,
      replyToText: reply is Map ? reply['text']?.toString() : null,
      reactions: parsedReacts,
      isHelpdesk: j['is_helpdesk'] == true ||
          (j['sender_name']?.toString().trim() == '@Citygate_helpdesk'),
    );
  }

  String get relativeTime {
    if (ts == null || ts! <= 0) return 'live';
    final diffSec =
        (DateTime.now().millisecondsSinceEpoch / 1000.0 - ts!).round();
    if (diffSec < 45) return 'just now';
    final mins = diffSec ~/ 60;
    if (mins < 60) return '$mins minute${mins == 1 ? '' : 's'} ago';
    final hrs = mins ~/ 60;
    return '$hrs hour${hrs == 1 ? '' : 's'} ago';
  }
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
  List<String> _restreamPlaylistUrls = const [];
  int _restreamPlaylistIndex = 0;
  int _listenerCount = 0;
  Timer? _statusPollTimer;
  Map<String, dynamic>? _nextBroadcast;
  int _countdownRemainingSec = 0;
  Timer? _countdownTimer;
  bool _reminderSet = false;
  bool _countdownTriggeredRefresh = false;
  final Map<String, int> _reactionCounts = {
    'amen': 0,
    'blessed': 0,
    'love': 0,
    'praise': 0,
  };
  int _pendingReactionTaps = 0;

  // Live Radio Chat & Connected Listeners state
  final TextEditingController _chatController = TextEditingController();
  final ValueNotifier<int> _chatRefreshNotifier = ValueNotifier<int>(0);
  String? _replyingToId;
  String? _replyingToSender;
  String? _replyingToText;
  String? _reactingToMessageId;
  bool _showChatEmojis = false;
  bool _canSendAsHelpdesk = false;
  bool _sendAsHelpdesk = false;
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
      (_) {
        final audioProvider = ref.read(audioPlayerChangeNotifierProvider);
        if (audioProvider.isLiveStream && audioProvider.isPlaying) {
          _sendRadioHeartbeat();
        }
      },
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final audioProvider = ref.read(audioPlayerChangeNotifierProvider);
      if (audioProvider.isLiveStream && audioProvider.isPlaying) {
        _sendRadioHeartbeat();
      }
    });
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
          playlistUrls: _isRadioRestream && _restreamPlaylistUrls.length > 1
              ? _restreamPlaylistUrls
              : null,
          initialPlaylistIndex: _restreamPlaylistIndex,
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
      await http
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
    } catch (_) {}
  }

  Future<void> _fetchRadioChat() async {
    try {
      final token = await _getAuthToken();
      final headers = <String, String>{};
      if (token != null && token.isNotEmpty) {
        headers['Authorization'] = 'Bearer $token';
      }
      final resp = await http
          .get(
            Uri.parse('${ApiConstants.baseUrl}/livestream/chat/'),
            headers: headers,
          )
          .timeout(const Duration(seconds: 6));
      if (resp.statusCode == 200 && mounted) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final rawMsgs = (data['messages'] as List?) ?? const [];
        setState(() {
          _canSendAsHelpdesk = data['can_send_as_helpdesk'] == true;
          _radioChatMessages = rawMsgs
              .whereType<Map<String, dynamic>>()
              .map(_RadioChatMessage.fromJson)
              .toList();
        });
        _chatRefreshNotifier.value++;
      }
    } catch (_) {}
  }

  Future<void> _shareRadio() async {
    final title = _isLive ? (_broadcastTitle ?? 'Citygate Radio') : 'Citygate Radio';
    await Share.share(
      'Tune in to $title on Citygate Radio: https://thecitygatechurch.org/citygate-radio/',
    );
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

  Future<void> _toggleChatMessageReaction(
      String messageId, String emoji) async {
    final auth = ref.read(authChangeNotifierProvider);
    final me = auth.user;
    final token = await _getAuthToken();
    if (!auth.isAuthenticated || me == null || token == null || token.isEmpty) {
      if (mounted) AuthFlowPage.open(context);
      return;
    }
    HapticFeedback.selectionClick();
    // Optimistic local toggle for instant UI response
    final uid = me.id.toString();
    final idx = _radioChatMessages.indexWhere((m) => m.id == messageId);
    if (idx != -1) {
      final old = _radioChatMessages[idx];
      final nextReacts = <String, List<String>>{};
      old.reactions.forEach((k, v) => nextReacts[k] = List<String>.from(v));
      final list = nextReacts[emoji] ?? <String>[];
      if (list.contains(uid)) {
        list.remove(uid);
      } else {
        list.add(uid);
      }
      if (list.isEmpty) {
        nextReacts.remove(emoji);
      } else {
        nextReacts[emoji] = list;
      }
      setState(() {
        _radioChatMessages[idx] = _RadioChatMessage(
          id: old.id,
          senderName: old.senderName,
          senderPhoto: old.senderPhoto,
          text: old.text,
          ts: old.ts,
          replyToSender: old.replyToSender,
          replyToText: old.replyToText,
          reactions: nextReacts,
        );
        _reactingToMessageId = null;
      });
      _chatRefreshNotifier.value++;
    }
    try {
      final resp = await http
          .post(
            Uri.parse('${ApiConstants.baseUrl}/livestream/chat/'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
            },
            body: jsonEncode({
              'action': 'react',
              'message_id': messageId,
              'emoji': emoji,
            }),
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
          _reactingToMessageId = null;
        });
        _chatRefreshNotifier.value++;
      }
    } catch (_) {}
  }

  Future<void> _sendLiveChatMessage() async {
    if (!_isLive) return;
    final text = _chatController.text.trim();
    if (text.isEmpty) return;
    final auth = ref.read(authChangeNotifierProvider);
    final me = auth.user;
    if (!auth.isAuthenticated || me == null) {
      if (mounted) AuthFlowPage.open(context);
      return;
    }

    final replyId = _replyingToId;
    final replySender = _replyingToSender;
    final replyText = _replyingToText;
    final tempId = 'temp_${DateTime.now().microsecondsSinceEpoch}';
    final sendAsHd = _canSendAsHelpdesk && _sendAsHelpdesk;
    final senderName = sendAsHd
        ? '@Citygate_helpdesk'
        : (me.fullName.trim().isNotEmpty
            ? me.fullName.trim()
            : me.email.split('@').first);
    final optimisticMsg = _RadioChatMessage(
      id: tempId,
      senderName: senderName,
      senderPhoto: sendAsHd ? '' : (me.photoUrl ?? ''),
      text: text,
      ts: DateTime.now().millisecondsSinceEpoch / 1000.0,
      replyToSender: replySender,
      replyToText: replyText,
      reactions: const {},
      isHelpdesk: sendAsHd,
    );

    HapticFeedback.lightImpact();
    _chatController.clear();
    _replyingToId = null;
    _replyingToSender = null;
    _replyingToText = null;
    setState(() {
      _radioChatMessages = [..._radioChatMessages, optimisticMsg];
    });
    _chatRefreshNotifier.value++;

    try {
      final token = await _getAuthToken();
      if (token == null || token.isEmpty) {
        if (mounted) AuthFlowPage.open(context);
        return;
      }
      final payload = <String, dynamic>{'text': text};
      if (sendAsHd) {
        payload['as_helpdesk'] = true;
      }
      if (replyId != null && replyId.isNotEmpty) {
        payload['reply_to_id'] = replyId;
        payload['reply_to_sender'] = replySender ?? '';
        payload['reply_to_text'] = replyText ?? '';
      }
      final resp = await http
          .post(
            Uri.parse('${ApiConstants.baseUrl}/livestream/chat/'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
            },
            body: jsonEncode(payload),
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
        _chatRefreshNotifier.value++;
      } else if (resp.statusCode == 403 && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Connect to Citygate Radio to send messages.'),
          ),
        );
      }
    } catch (_) {}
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
        final rawPlaylist = data['playlist'];
        final playlistUrls = <String>[];
        if (rawPlaylist is List) {
          for (final item in rawPlaylist) {
            if (item is Map && item['stream_url'] != null) {
              final u = item['stream_url'].toString().trim();
              if (u.isNotEmpty) playlistUrls.add(u);
            }
          }
        }
        final playlistIdx = (data['playlist_index'] as num?)?.toInt() ?? 0;
        final rawNextBroadcast = data['next_broadcast'];
        final nextBroadcastMap = rawNextBroadcast is Map
            ? Map<String, dynamic>.from(rawNextBroadcast)
            : null;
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
            _restreamPlaylistUrls = playlistUrls;
            _restreamPlaylistIndex = playlistIdx;
            _broadcastTitle = (title != null && title.isNotEmpty)
                ? title
                : 'Citygate Radio';
            _listenerCount = listeners;
            _nextBroadcast = nextBroadcastMap;
            if (rawReactions is Map) {
              _applyServerReactions(rawReactions);
            }
            _isCheckingStatus = false;
          });
          _syncCountdownTimer();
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

  String _reminderPrefKey(Map<String, dynamic> bcast) {
    final id = (bcast['id'] ?? 'svc').toString();
    final epoch = (bcast['starts_at_epoch'] ?? 0).toString();
    return 'radio_reminder_${id}_$epoch';
  }

  int _reminderNotificationId(Map<String, dynamic> bcast) {
    final key = _reminderPrefKey(bcast);
    return (key.hashCode & 0x7FFFFFFF) % 900000 + 50000;
  }

  void _syncCountdownTimer() {
    _countdownTimer?.cancel();
    final bcast = _nextBroadcast;
    if (_isLive || bcast == null) {
      if (mounted && _countdownRemainingSec != 0) {
        setState(() => _countdownRemainingSec = 0);
      }
      return;
    }

    _countdownTriggeredRefresh = false;
    _loadReminderState(bcast);

    void updateTick() {
      final epoch = (bcast['starts_at_epoch'] as num?)?.toInt() ?? 0;
      final remaining = epoch > 0
          ? max(0, epoch - (DateTime.now().millisecondsSinceEpoch ~/ 1000))
          : max(0, (bcast['seconds_remaining'] as num?)?.toInt() ?? 0);
      if (mounted) {
        setState(() => _countdownRemainingSec = remaining);
      }
      if (remaining == 0 && !_countdownTriggeredRefresh) {
        _countdownTriggeredRefresh = true;
        _fetchLiveStatus(silent: true);
      }
    }

    updateTick();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _isLive || _nextBroadcast == null) {
        _countdownTimer?.cancel();
        return;
      }
      updateTick();
    });
  }

  Future<void> _loadReminderState(Map<String, dynamic> bcast) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getBool(_reminderPrefKey(bcast)) ?? false;
      if (mounted) setState(() => _reminderSet = saved);
    } catch (_) {}
  }

  Future<void> _toggleBroadcastReminder() async {
    final bcast = _nextBroadcast;
    if (bcast == null) return;
    HapticFeedback.lightImpact();

    final prefs = await SharedPreferences.getInstance();
    final prefKey = _reminderPrefKey(bcast);
    final notifId = _reminderNotificationId(bcast);
    final serviceTitle = (bcast['title']?.toString() ?? 'Citygate Radio').trim();

    if (_reminderSet) {
      await NotificationService().cancelNotificationById(notifId);
      await prefs.setBool(prefKey, false);
      if (mounted) {
        setState(() => _reminderSet = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Broadcast reminder removed.'),
            duration: Duration(seconds: 2),
          ),
        );
      }
      return;
    }

    final epoch = (bcast['starts_at_epoch'] as num?)?.toInt() ?? 0;
    if (epoch <= 0) return;
    final startUtc = DateTime.fromMillisecondsSinceEpoch(epoch * 1000, isUtc: true);
    final nowUtc = DateTime.now().toUtc();
    DateTime fireUtc = startUtc.subtract(const Duration(minutes: 15));
    String whenText = '15 minutes before $serviceTitle starts';
    if (!fireUtc.isAfter(nowUtc)) {
      fireUtc = startUtc.isAfter(nowUtc.add(const Duration(seconds: 10)))
          ? startUtc
          : nowUtc.add(const Duration(seconds: 10));
      whenText = 'when $serviceTitle begins';
    }

    final ok = await NotificationService().scheduleBroadcastReminder(
      notificationId: notifId,
      title: 'Citygate Radio Starting Soon',
      body: '$serviceTitle starts shortly — tap to tune in live!',
      fireAtUtc: fireUtc,
    );
    await prefs.setBool(prefKey, ok);
    if (mounted) {
      setState(() => _reminderSet = ok);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ok
                ? 'Reminder set! We will notify you $whenText.'
                : 'Could not schedule reminder for a past time.',
          ),
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  Widget _buildUpcomingCountdownCard() {
    final bcast = _nextBroadcast;
    if (bcast == null) return const SizedBox.shrink();
    final title = (bcast['title']?.toString() ?? 'Upcoming Service').trim();
    final whenDisplay = (bcast['starts_at_display']?.toString() ?? '').trim();

    final total = max(0, _countdownRemainingSec);
    final days = total ~/ 86400;
    final hrs = (total % 86400) ~/ 3600;
    final mins = (total % 3600) ~/ 60;
    final secs = total % 60;
    String two(int n) => n.toString().padLeft(2, '0');

    return Container(
      width: 300,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.34),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: AppColors.primaryGold.withValues(alpha: 0.38),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(Icons.schedule_rounded,
                  size: 13, color: Color(0xFFFFE082)),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  whenDisplay.isNotEmpty
                      ? 'NEXT • $whenDisplay'
                      : 'UPCOMING SERVICE',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFFFFE082),
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              GestureDetector(
                onTap: _toggleBroadcastReminder,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: _reminderSet
                        ? AppColors.primaryGold
                        : Colors.white.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _reminderSet
                            ? Icons.notifications_active_rounded
                            : Icons.notifications_none_rounded,
                        size: 12,
                        color: _reminderSet ? Colors.black : Colors.white,
                      ),
                      const SizedBox(width: 3),
                      Text(
                        _reminderSet ? 'Reminded' : 'Remind Me',
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: _reminderSet ? Colors.black : Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 7),
          total == 0
              ? Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppColors.primaryGold.withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Text(
                    'Broadcast Starting Soon...',
                    style: TextStyle(
                      color: Color(0xFFFFE082),
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                )
              : Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _countdownDigitBox(two(days), 'DAYS'),
                    const SizedBox(width: 6),
                    _countdownDigitBox(two(hrs), 'HRS'),
                    const SizedBox(width: 6),
                    _countdownDigitBox(two(mins), 'MIN'),
                    const SizedBox(width: 6),
                    _countdownDigitBox(two(secs), 'SEC'),
                  ],
                ),
        ],
      ),
    );
  }

  Widget _countdownDigitBox(String value, String label) {
    return Container(
      width: 50,
      padding: const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            value,
            style: const TextStyle(
              color: Color(0xFFFFE082),
              fontSize: 14,
              fontWeight: FontWeight.w900,
              height: 1.05,
            ),
          ),
          const SizedBox(height: 1),
          Text(
            label,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.65),
              fontSize: 7.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
            ),
          ),
        ],
      ),
    );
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
    _countdownTimer?.cancel();
    _radioHeartbeatTimer?.cancel();
    _waveStyleTimer?.cancel();
    _pulseController.dispose();
    _waveController.dispose();
    _chatController.dispose();
    _chatRefreshNotifier.dispose();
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
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: _buildHeroStudioCard(
                      isDark: isDark,
                      isPlayingThis: isPlayingThis,
                      isLoadingThis: isLoadingThis,
                      audioProvider: audioProvider,
                    ),
                  ),
                  const SizedBox(height: 8),
                  _buildCompactReactionsAndListenersRow(isDark),
                  const SizedBox(height: 8),
                  _buildLiveChatLauncherBar(isDark),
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
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
          // Top Status Pill + Quick Refresh/Share
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                icon: const Icon(Icons.refresh_rounded,
                    size: 18, color: Colors.white70),
                tooltip: 'Refresh status',
                onPressed: () => _fetchLiveStatus(),
              ),
              AnimatedBuilder(
                animation: _pulseController,
                builder: (_, __) {
                  final dotScale =
                      _isLive ? (0.85 + _pulseController.value * 0.35) : 1.0;
                  return Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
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
                                blurRadius: 10,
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
                            size: _isLive ? 8 : 12,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(width: 6),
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
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.7,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                icon: const Icon(Icons.share_rounded,
                    size: 18, color: Colors.white70),
                tooltip: 'Share radio',
                onPressed: () {
                  HapticFeedback.lightImpact();
                  _shareRadio();
                },
              ),
            ],
          ),

          // Pulsing Studio Emblem with expanding acoustic rings when playing
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
          AnimatedBuilder(
            animation: Listenable.merge([_pulseController, _waveController]),
            builder: (_, __) {
              final haloScale = isPlayingThis
                  ? (1.0 + _pulseController.value * 0.12)
                  : (_isLive ? 1.0 + _pulseController.value * 0.05 : 1.0);
              final ring1 = _waveController.value;
              final ring2 = (_waveController.value + 0.5) % 1.0;
              return Stack(
                alignment: Alignment.center,
                children: [
                  if (isPlayingThis) ...[
                    Transform.scale(
                      scale: 0.95 + ring1 * 0.55,
                      child: Container(
                        width: 92,
                        height: 92,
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
                      scale: 0.95 + ring2 * 0.55,
                      child: Container(
                        width: 92,
                        height: 92,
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
                      width: 118,
                      height: 118,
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
                      width: 92,
                      height: 92,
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
                          width: 2.0,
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
                                size: 42,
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
          const SizedBox(height: 8),

          // Title & Subtitle
          Text(
            _isLive ? (_broadcastTitle ?? 'Citygate Radio') : 'Citygate Radio',
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 19,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.2,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            _isLive
                ? 'The CityGate Church • $_streamSourceLabel'
                : 'The Citygate Live • Tap refresh to check',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.70),
              fontSize: 12,
            ),
          ),
          if (!_isLive && _nextBroadcast != null) ...[
            const SizedBox(height: 10),
            _buildUpcomingCountdownCard(),
          ],
                ],
              ),
            ),
          ),

          if (isPlayingThis) ...[
            const SizedBox(height: 6),
            _buildLiveWaveStrip(),
          ],
          const SizedBox(height: 8),

          // Single Play / Stop Toggle Icon Button
          Center(
            child: GestureDetector(
              onTap: () async {
                HapticFeedback.mediumImpact();
                if (isLoadingThis || isPlayingThis) {
                  await audioProvider.stopLiveStream();
                  _sendRadioHeartbeat(leaving: true);
                  return;
                }
                if (!_isLive || _streamUrl == null) {
                  await _fetchLiveStatus();
                  if (!_isLive || _streamUrl == null) {
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Citygate Radio is currently off air.'),
                          duration: Duration(seconds: 2),
                        ),
                      );
                    }
                    return;
                  }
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
                    initialPosition:
                        _isRadioRestream && _restreamOffsetSeconds > 0
                            ? Duration(seconds: _restreamOffsetSeconds)
                            : null,
                    isLooping: _isRadioRestream && _isRadioLooping,
                    playlistUrls:
                        _isRadioRestream && _restreamPlaylistUrls.length > 1
                            ? _restreamPlaylistUrls
                            : null,
                    initialPlaylistIndex: _restreamPlaylistIndex,
                  );
                  _sendRadioHeartbeat();
                } catch (_) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                            'Could not connect right now. Tap Play to try again.'),
                        duration: Duration(seconds: 3),
                      ),
                    );
                  }
                }
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: (isPlayingThis || isLoadingThis)
                      ? Colors.redAccent
                      : AppColors.primaryGold,
                  boxShadow: [
                    BoxShadow(
                      color: ((isPlayingThis || isLoadingThis)
                              ? Colors.redAccent
                              : AppColors.primaryGold)
                          .withValues(alpha: 0.42),
                      blurRadius: 16,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Center(
                  child: (isLoadingThis || _isCheckingStatus)
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.5,
                            color: Colors.white,
                          ),
                        )
                      : Icon(
                          isPlayingThis
                              ? Icons.stop_rounded
                              : Icons.play_arrow_rounded,
                          size: 36,
                          color: isPlayingThis ? Colors.white : Colors.black,
                        ),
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
                    final next = audioProvider.radioVolume > 0 ? 0.0 : 1.0;
                    audioProvider.setRadioVolume(next);
                  },
                  child: Icon(
                    audioProvider.radioVolume <= 0.01
                        ? Icons.volume_off_rounded
                        : (audioProvider.radioVolume >= 0.5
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
                      value: audioProvider.radioVolume.clamp(0.0, 1.0),
                      min: 0.0,
                      max: 1.0,
                      onChanged: (val) => audioProvider.setRadioVolume(val),
                    ),
                  ),
                ),
                GestureDetector(
                  onTap: () => audioProvider.setRadioVolume(1.0),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '${(audioProvider.radioVolume.clamp(0.0, 1.0) * 100).round()}%',
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: Colors.white70,
                      ),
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

  Widget _buildCompactReactionsAndListenersRow(bool isDark) {
    const reactions = [
      ('amen', '🙏'),
      ('blessed', '🔥'),
      ('love', '❤️'),
      ('praise', '🙌'),
    ];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF18181D) : Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: AppColors.primaryGold.withValues(alpha: 0.22),
        ),
      ),
      child: Row(
        children: [
          ...reactions.map((item) {
            final count = _reactionCounts[item.$1] ?? 0;
            return Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: _isLive ? () => _sendReaction(item.$1, item.$2) : null,
                  child: Opacity(
                    opacity: _isLive ? 1.0 : 0.45,
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      decoration: BoxDecoration(
                        color: AppColors.primaryGold
                            .withValues(alpha: isDark ? 0.10 : 0.08),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(item.$2, style: const TextStyle(fontSize: 15)),
                          const SizedBox(width: 4),
                          Text(
                            _isLive ? _formatReactionCount(count) : '0',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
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
          }),
          const SizedBox(width: 6),
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () {
              HapticFeedback.lightImpact();
              ref.read(mainTabIndexProvider.notifier).state = 1;
            },
            child: Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.07)
                    : const Color(0xFFF6F4EF),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(Icons.library_music_rounded,
                  size: 15, color: AppColors.primaryGold),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLiveChatLauncherBar(bool isDark) {
    final msgCount = _radioChatMessages.length;
    final latest = _radioChatMessages.isNotEmpty ? _radioChatMessages.last : null;
    final preview = !_isLive
        ? 'Chat is active when Citygate Radio is on air'
        : (latest != null
            ? '${latest.senderName.split(' ').first}: ${latest.text}'
            : 'Tap to join fellowship chat & react live');
    return Opacity(
      opacity: _isLive ? 1.0 : 0.55,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: _isLive
              ? () {
                  HapticFeedback.lightImpact();
                  _openLiveChatSheet(isDark);
                }
              : () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                          'Live chat is only active when Citygate Radio is on air.'),
                      duration: Duration(seconds: 2),
                    ),
                  );
                },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: isDark
                  ? const [Color(0xFF231918), Color(0xFF15121B)]
                  : const [Color(0xFFFFFCF6), Color(0xFFF6EFE0)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: AppColors.primaryGold.withValues(alpha: 0.42),
            ),
            boxShadow: [
              BoxShadow(
                color: AppColors.primaryGold.withValues(alpha: isDark ? 0.12 : 0.10),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFFFFE082), AppColors.primaryGold],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.forum_rounded,
                    size: 18, color: Colors.black),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: _isLive ? Colors.redAccent : Colors.grey,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'Live Chat',
                          style: TextStyle(
                            color: isDark ? const Color(0xFFFFE082) : const Color(0xFF8A6508),
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        if (msgCount > 0) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 1.5),
                            decoration: BoxDecoration(
                              color: AppColors.primaryGold.withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              '$msgCount',
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                color: AppColors.primaryGold,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      preview,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: isDark ? Colors.white70 : Colors.black54,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                decoration: BoxDecoration(
                  gradient: _isLive
                      ? const LinearGradient(
                          colors: [Color(0xFFFFE082), AppColors.primaryGold],
                        )
                      : null,
                  color: _isLive
                      ? null
                      : Colors.white.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _isLive ? 'Join' : 'Off Air',
                      style: TextStyle(
                        color: _isLive ? Colors.black : Colors.white60,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    if (_isLive) ...[
                      const SizedBox(width: 2),
                      const Icon(Icons.keyboard_arrow_up_rounded,
                          size: 16, color: Colors.black),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
    );
  }

  void _openLiveChatSheet(bool isDark) {
    _fetchRadioChat();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(sheetCtx).viewInsets.bottom,
          ),
          child: DraggableScrollableSheet(
            initialChildSize: 0.78,
            minChildSize: 0.52,
            maxChildSize: 0.94,
            expand: false,
            builder: (_, scrollController) {
              return StatefulBuilder(
                builder: (ctx, setSheetState) {
                  return ValueListenableBuilder<int>(
                    valueListenable: _chatRefreshNotifier,
                    builder: (_, __, ___) {
                      final allMsgs = _radioChatMessages;
                      final sheetBg =
                          isDark ? const Color(0xFF15121D) : Colors.white;
                      final textPrimary =
                          isDark ? Colors.white : Colors.black87;
                      final textSecondary =
                          isDark ? Colors.white60 : Colors.black54;

                      return Container(
                        decoration: BoxDecoration(
                          color: sheetBg,
                          borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(22)),
                          border: Border.all(
                            color: AppColors.primaryGold.withValues(alpha: 0.2),
                          ),
                        ),
                        child: Column(
                          children: [
                            const SizedBox(height: 10),
                            Container(
                              width: 40,
                              height: 4,
                              decoration: BoxDecoration(
                                color: Colors.grey.withValues(alpha: 0.45),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                            Container(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  colors: isDark
                                      ? const [Color(0xFF251A17), Color(0xFF17131F)]
                                      : const [Color(0xFFFDF8ED), Color(0xFFFFFFFF)],
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                ),
                                borderRadius: const BorderRadius.vertical(
                                    top: Radius.circular(22)),
                              ),
                              padding:
                                  const EdgeInsets.fromLTRB(16, 12, 12, 12),
                              child: Row(
                                children: [
                                  Container(
                                    width: 36,
                                    height: 36,
                                    decoration: BoxDecoration(
                                      gradient: const LinearGradient(
                                        colors: [
                                          Color(0xFFFFE082),
                                          AppColors.primaryGold
                                        ],
                                      ),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: const Icon(Icons.forum_rounded,
                                        size: 18, color: Colors.black),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            const Text(
                                              'Citygate Radio Chat',
                                              style: TextStyle(
                                                color: AppColors.primaryGold,
                                                fontSize: 15,
                                                fontWeight: FontWeight.w800,
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 7,
                                                      vertical: 2),
                                              decoration: BoxDecoration(
                                                color: _isLive
                                                    ? Colors.redAccent
                                                        .withValues(alpha: 0.2)
                                                    : Colors.grey
                                                        .withValues(alpha: 0.2),
                                                borderRadius:
                                                    BorderRadius.circular(10),
                                              ),
                                              child: Text(
                                                _isLive ? 'ON AIR' : 'STANDBY',
                                                style: TextStyle(
                                                  fontSize: 9.5,
                                                  fontWeight: FontWeight.w800,
                                                  color: _isLive
                                                      ? Colors.redAccent
                                                      : textSecondary,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          _isLive
                                              ? (_broadcastTitle ??
                                                  'Citygate Radio')
                                              : 'Citygate Radio',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: textSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    icon: Icon(Icons.close_rounded,
                                        color: textSecondary),
                                    onPressed: () => Navigator.pop(sheetCtx),
                                  ),
                                ],
                              ),
                            ),
                            Divider(
                              height: 1,
                              color: isDark ? Colors.white12 : Colors.black12,
                            ),
                            Expanded(
                              child: allMsgs.isEmpty
                                  ? Center(
                                      child: Padding(
                                        padding: const EdgeInsets.all(24),
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Container(
                                              width: 56,
                                              height: 56,
                                              decoration: BoxDecoration(
                                                color: AppColors.primaryGold
                                                    .withValues(alpha: 0.14),
                                                shape: BoxShape.circle,
                                              ),
                                              child: const Icon(
                                                Icons.forum_outlined,
                                                color: AppColors.primaryGold,
                                                size: 28,
                                              ),
                                            ),
                                            const SizedBox(height: 12),
                                            Text(
                                              'Welcome to Live Chat',
                                              style: TextStyle(
                                                fontSize: 15,
                                                fontWeight: FontWeight.w800,
                                                color: textPrimary,
                                              ),
                                            ),
                                            const SizedBox(height: 4),
                                            Text(
                                              'Say Amen or share a word while listening live.',
                                              textAlign: TextAlign.center,
                                              style: TextStyle(
                                                fontSize: 13,
                                                color: textSecondary,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    )
                                  : ListView.builder(
                                      controller: scrollController,
                                      padding: const EdgeInsets.fromLTRB(
                                          14, 12, 14, 12),
                                      itemCount: allMsgs.length,
                                      itemBuilder: (_, idx) {
                                        final msg = allMsgs[idx];
                                        final initials = msg.senderName.isNotEmpty
                                            ? msg.senderName
                                                .split(' ')
                                                .where((w) => w.isNotEmpty)
                                                .take(2)
                                                .map((w) => w[0].toUpperCase())
                                                .join()
                                            : '?';
                                        return Container(
                                          margin: const EdgeInsets.only(bottom: 10),
                                          padding: const EdgeInsets.all(11),
                                          decoration: BoxDecoration(
                                            color: isDark
                                                ? const Color(0xFF1E1A2A)
                                                : const Color(0xFFF9F6EE),
                                            borderRadius: BorderRadius.circular(16),
                                            border: Border.all(
                                              color: isDark
                                                  ? AppColors.primaryGold.withValues(alpha: 0.14)
                                                  : AppColors.primaryGold.withValues(alpha: 0.22),
                                            ),
                                          ),
                                          child: Row(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Container(
                                                padding: const EdgeInsets.all(1.5),
                                                decoration: BoxDecoration(
                                                  shape: BoxShape.circle,
                                                  border: Border.all(
                                                    color: AppColors.primaryGold.withValues(alpha: 0.55),
                                                    width: 1.3,
                                                  ),
                                                ),
                                                child: CircleAvatar(
                                                  radius: 16,
                                                  backgroundColor: isDark
                                                      ? Colors.white
                                                          .withValues(alpha: 0.12)
                                                      : AppColors.primaryGold
                                                          .withValues(alpha: 0.2),
                                                  backgroundImage: msg
                                                          .senderPhoto.isNotEmpty
                                                      ? NetworkImage(
                                                          msg.senderPhoto)
                                                      : null,
                                                  child: msg.senderPhoto.isEmpty
                                                      ? Text(
                                                          initials,
                                                          style: TextStyle(
                                                            fontSize: 11.5,
                                                            fontWeight:
                                                                FontWeight.w800,
                                                            color: isDark
                                                                ? const Color(0xFFFFE082)
                                                                : const Color(0xFF8A6508),
                                                          ),
                                                        )
                                                      : null,
                                                ),
                                              ),
                                              const SizedBox(width: 10),
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Row(
                                                      children: [
                                                        Flexible(
                                                          child: Row(
                                                            mainAxisSize:
                                                                MainAxisSize
                                                                    .min,
                                                            children: [
                                                              if (msg
                                                                  .isHelpdesk) ...[
                                                                const Icon(
                                                                  Icons
                                                                      .verified_rounded,
                                                                  size: 13,
                                                                  color: AppColors
                                                                      .primaryGold,
                                                                ),
                                                                const SizedBox(
                                                                    width: 4),
                                                              ],
                                                              Flexible(
                                                                child: Text(
                                                                  msg.senderName,
                                                                  maxLines: 1,
                                                                  overflow:
                                                                      TextOverflow
                                                                          .ellipsis,
                                                                  style:
                                                                      TextStyle(
                                                                    fontSize:
                                                                        13,
                                                                    fontWeight:
                                                                        FontWeight
                                                                            .w700,
                                                                    color: msg
                                                                            .isHelpdesk
                                                                        ? AppColors
                                                                            .primaryGold
                                                                        : textPrimary,
                                                                  ),
                                                                ),
                                                              ),
                                                            ],
                                                          ),
                                                        ),
                                                        const SizedBox(
                                                            width: 6),
                                                        Container(
                                                          padding:
                                                              const EdgeInsets
                                                                  .symmetric(
                                                                  horizontal: 5,
                                                                  vertical:
                                                                      1.5),
                                                          decoration:
                                                              BoxDecoration(
                                                            color: Colors
                                                                .redAccent
                                                                .withValues(
                                                                    alpha:
                                                                        0.22),
                                                            borderRadius:
                                                                BorderRadius
                                                                    .circular(
                                                                        4),
                                                          ),
                                                          child: const Text(
                                                            'LIVE',
                                                            style: TextStyle(
                                                              color: Colors
                                                                  .redAccent,
                                                              fontSize: 9,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w800,
                                                            ),
                                                          ),
                                                        ),
                                                        const SizedBox(
                                                            width: 6),
                                                        Text(
                                                          msg.relativeTime,
                                                          style: TextStyle(
                                                            fontSize: 11,
                                                            color:
                                                                textSecondary,
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                    if (msg.replyToSender != null &&
                                                        msg.replyToSender!
                                                            .isNotEmpty) ...[
                                                      const SizedBox(height: 4),
                                                      Container(
                                                        padding: const EdgeInsets
                                                            .symmetric(
                                                            horizontal: 8,
                                                            vertical: 4),
                                                        decoration:
                                                            BoxDecoration(
                                                          color: isDark
                                                              ? Colors.white
                                                                  .withValues(
                                                                      alpha:
                                                                          0.06)
                                                              : const Color(
                                                                  0xFFF4F1EA),
                                                          borderRadius:
                                                              BorderRadius
                                                                  .circular(6),
                                                          border: const Border(
                                                            left: BorderSide(
                                                              color: AppColors
                                                                  .primaryGold,
                                                              width: 2.5,
                                                            ),
                                                          ),
                                                        ),
                                                        child: Text(
                                                          '${msg.replyToSender}: ${msg.replyToText ?? ''}',
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style: TextStyle(
                                                            fontSize: 11.5,
                                                            color:
                                                                textSecondary,
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                    const SizedBox(height: 3),
                                                    Text(
                                                      msg.text,
                                                      style: TextStyle(
                                                        fontSize: 13.5,
                                                        height: 1.35,
                                                        color: textPrimary,
                                                      ),
                                                    ),
                                                    if (msg.reactions
                                                        .isNotEmpty) ...[
                                                      const SizedBox(height: 6),
                                                      Wrap(
                                                        spacing: 6,
                                                        runSpacing: 4,
                                                        children: msg.reactions
                                                            .entries
                                                            .map((entry) {
                                                          final myId = ref
                                                              .read(
                                                                  authChangeNotifierProvider)
                                                              .user
                                                              ?.id;
                                                          final iReacted =
                                                              myId != null &&
                                                                  entry.value
                                                                      .contains(
                                                                          myId);
                                                          return InkWell(
                                                            borderRadius:
                                                                BorderRadius
                                                                    .circular(
                                                                        12),
                                                            onTap: () =>
                                                                _toggleChatMessageReaction(
                                                                    msg.id,
                                                                    entry.key),
                                                            child: Container(
                                                              padding:
                                                                  const EdgeInsets
                                                                      .symmetric(
                                                                      horizontal:
                                                                          7,
                                                                      vertical:
                                                                          3),
                                                              decoration:
                                                                  BoxDecoration(
                                                                color: iReacted
                                                                    ? AppColors
                                                                        .primaryGold
                                                                        .withValues(
                                                                            alpha:
                                                                                0.22)
                                                                    : (isDark
                                                                        ? Colors.white.withValues(
                                                                            alpha:
                                                                                0.08)
                                                                        : const Color(
                                                                            0xFFF3F0EA)),
                                                                borderRadius:
                                                                    BorderRadius
                                                                        .circular(
                                                                            12),
                                                                border: iReacted
                                                                    ? Border.all(
                                                                        color: AppColors
                                                                            .primaryGold,
                                                                        width:
                                                                            1)
                                                                    : null,
                                                              ),
                                                              child: Text(
                                                                '${entry.key} ${entry.value.length}',
                                                                style:
                                                                    TextStyle(
                                                                  fontSize:
                                                                      11.5,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .w700,
                                                                  color:
                                                                      textPrimary,
                                                                ),
                                                              ),
                                                            ),
                                                          );
                                                        }).toList(),
                                                      ),
                                                    ],
                                                    const SizedBox(height: 5),
                                                    Row(
                                                      children: [
                                                        InkWell(
                                                          onTap: () {
                                                            setSheetState(() {
                                                              _reactingToMessageId =
                                                                  _reactingToMessageId ==
                                                                          msg.id
                                                                      ? null
                                                                      : msg.id;
                                                            });
                                                          },
                                                          child: Row(
                                                            mainAxisSize:
                                                                MainAxisSize
                                                                    .min,
                                                            children: [
                                                              Icon(
                                                                Icons
                                                                    .add_reaction_outlined,
                                                                size: 15,
                                                                color: _reactingToMessageId ==
                                                                        msg.id
                                                                    ? AppColors
                                                                        .primaryGold
                                                                    : textSecondary,
                                                              ),
                                                              const SizedBox(
                                                                  width: 4),
                                                              Text(
                                                                'React',
                                                                style:
                                                                    TextStyle(
                                                                  fontSize:
                                                                      11.5,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .w600,
                                                                  color: _reactingToMessageId ==
                                                                          msg.id
                                                                      ? AppColors
                                                                          .primaryGold
                                                                      : textSecondary,
                                                                ),
                                                              ),
                                                            ],
                                                          ),
                                                        ),
                                                        const SizedBox(
                                                            width: 16),
                                                        InkWell(
                                                          onTap: () {
                                                            setSheetState(() {
                                                              _replyingToId =
                                                                  msg.id;
                                                              _replyingToSender =
                                                                  msg.senderName;
                                                              _replyingToText =
                                                                  msg.text;
                                                            });
                                                          },
                                                          child: Row(
                                                            mainAxisSize:
                                                                MainAxisSize
                                                                    .min,
                                                            children: [
                                                              Icon(
                                                                Icons
                                                                    .reply_rounded,
                                                                size: 15,
                                                                color:
                                                                    textSecondary,
                                                              ),
                                                              const SizedBox(
                                                                  width: 4),
                                                              Text(
                                                                'Reply',
                                                                style:
                                                                    TextStyle(
                                                                  fontSize:
                                                                      11.5,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .w600,
                                                                  color:
                                                                      textSecondary,
                                                                ),
                                                              ),
                                                            ],
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                    if (_reactingToMessageId ==
                                                        msg.id) ...[
                                                      const SizedBox(height: 6),
                                                      SizedBox(
                                                        height: 34,
                                                        child:
                                                            ListView.separated(
                                                          scrollDirection:
                                                              Axis.horizontal,
                                                          itemCount: 16,
                                                          separatorBuilder:
                                                              (_, __) =>
                                                                  const SizedBox(
                                                                      width: 6),
                                                          itemBuilder:
                                                              (_, rIdx) {
                                                            final rEmoji =
                                                                _chatEmojis[
                                                                    rIdx];
                                                            return InkWell(
                                                              borderRadius:
                                                                  BorderRadius
                                                                      .circular(
                                                                          16),
                                                              onTap: () =>
                                                                  _toggleChatMessageReaction(
                                                                      msg.id,
                                                                      rEmoji),
                                                              child: Container(
                                                                padding:
                                                                    const EdgeInsets
                                                                        .symmetric(
                                                                        horizontal:
                                                                            8,
                                                                        vertical:
                                                                            4),
                                                                decoration:
                                                                    BoxDecoration(
                                                                  color: isDark
                                                                      ? Colors
                                                                          .white
                                                                          .withValues(
                                                                              alpha: 0.08)
                                                                      : const Color(
                                                                          0xFFF3F0EA),
                                                                  borderRadius:
                                                                      BorderRadius
                                                                          .circular(
                                                                              16),
                                                                ),
                                                                child: Text(
                                                                    rEmoji,
                                                                    style: const TextStyle(
                                                                        fontSize:
                                                                            17)),
                                                              ),
                                                            );
                                                          },
                                                        ),
                                                      ),
                                                    ],
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ),
                                        );
                                      },
                                    ),
                            ),
                            Divider(
                              height: 1,
                              color: isDark ? Colors.white12 : Colors.black12,
                            ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: SingleChildScrollView(
                                      scrollDirection: Axis.horizontal,
                                      child: Row(
                                        children: [
                                          ('amen', '🙏'),
                                          ('praise', '🙌'),
                                          ('love', '❤️'),
                                          ('blessed', '🔥'),
                                        ].map((item) {
                                          return Padding(
                                            padding: const EdgeInsets.only(
                                                right: 8),
                                            child: InkWell(
                                              borderRadius:
                                                  BorderRadius.circular(18),
                                              onTap: () {
                                                if (_isLive) {
                                                  _sendReaction(
                                                      item.$1, item.$2);
                                                }
                                                _insertChatEmoji(item.$2);
                                              },
                                              child: Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 11,
                                                        vertical: 6),
                                                decoration: BoxDecoration(
                                                  color: isDark
                                                      ? Colors.white.withValues(
                                                          alpha: 0.08)
                                                      : const Color(0xFFF3F0EA),
                                                  borderRadius:
                                                      BorderRadius.circular(18),
                                                ),
                                                child: Text(item.$2,
                                                    style: const TextStyle(
                                                        fontSize: 17)),
                                              ),
                                            ),
                                          );
                                        }).toList()
                                          ..add(
                                            Padding(
                                              padding: const EdgeInsets.only(
                                                  right: 8),
                                              child: InkWell(
                                                borderRadius:
                                                    BorderRadius.circular(18),
                                                onTap: () {
                                                  _insertChatEmoji('🙏 Amen! ');
                                                },
                                                child: Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                      horizontal: 13,
                                                      vertical: 7),
                                                  decoration: BoxDecoration(
                                                    color: isDark
                                                        ? Colors.white
                                                            .withValues(
                                                                alpha: 0.08)
                                                        : const Color(
                                                            0xFFF3F0EA),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            18),
                                                  ),
                                                  child: const Text(
                                                    'Amen',
                                                    style: TextStyle(
                                                      fontSize: 12.5,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color:
                                                          AppColors.primaryGold,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                      ),
                                    ),
                                  ),
                                  InkWell(
                                    borderRadius: BorderRadius.circular(20),
                                    onTap: () => setSheetState(
                                        () => _showChatEmojis = !_showChatEmojis),
                                    child: Container(
                                      padding: const EdgeInsets.all(7),
                                      decoration: BoxDecoration(
                                        color: _showChatEmojis
                                            ? AppColors.primaryGold
                                                .withValues(alpha: 0.22)
                                            : (isDark
                                                ? Colors.white
                                                    .withValues(alpha: 0.08)
                                                : const Color(0xFFF3F0EA)),
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(
                                        Icons.add_reaction_outlined,
                                        size: 19,
                                        color: AppColors.primaryGold,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (_showChatEmojis)
                              Container(
                                height: 140,
                                margin:
                                    const EdgeInsets.fromLTRB(12, 0, 12, 6),
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.05)
                                      : const Color(0xFFF6F4EF),
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: GridView.builder(
                                  gridDelegate:
                                      const SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: 8,
                                    mainAxisSpacing: 6,
                                    crossAxisSpacing: 6,
                                  ),
                                  itemCount: _chatEmojis.length,
                                  itemBuilder: (_, idx) {
                                    final emoji = _chatEmojis[idx];
                                    return InkWell(
                                      borderRadius: BorderRadius.circular(8),
                                      onTap: () => _insertChatEmoji(emoji),
                                      child: Center(
                                        child: Text(emoji,
                                            style:
                                                const TextStyle(fontSize: 20)),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            if (_replyingToSender != null)
                              Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(16, 2, 12, 2),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        'Replying to $_replyingToSender',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: textSecondary,
                                        ),
                                      ),
                                    ),
                                    InkWell(
                                      onTap: () => setSheetState(() {
                                        _replyingToId = null;
                                        _replyingToSender = null;
                                        _replyingToText = null;
                                      }),
                                      child: Icon(Icons.close_rounded,
                                          size: 16, color: textSecondary),
                                    ),
                                  ],
                                ),
                              ),
                            if (_canSendAsHelpdesk && _isLive)
                              Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(12, 2, 12, 2),
                                child: Row(
                                  children: [
                                    GestureDetector(
                                      onTap: () => setSheetState(() {
                                        _sendAsHelpdesk = !_sendAsHelpdesk;
                                      }),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 10, vertical: 4),
                                        decoration: BoxDecoration(
                                          color: _sendAsHelpdesk
                                              ? AppColors.primaryGold
                                              : (isDark
                                                  ? Colors.white
                                                      .withValues(alpha: 0.08)
                                                  : Colors.grey.shade200),
                                          borderRadius:
                                              BorderRadius.circular(14),
                                          border: Border.all(
                                            color: AppColors.primaryGold
                                                .withValues(alpha: 0.5),
                                          ),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              Icons.support_agent_rounded,
                                              size: 13,
                                              color: _sendAsHelpdesk
                                                  ? Colors.black
                                                  : AppColors.primaryGold,
                                            ),
                                            const SizedBox(width: 5),
                                            Text(
                                              _sendAsHelpdesk
                                                  ? 'Sending as @Citygate_helpdesk'
                                                  : 'Send as @Citygate_helpdesk',
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                                color: _sendAsHelpdesk
                                                    ? Colors.black
                                                    : (isDark
                                                        ? Colors.white70
                                                        : Colors.black87),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            SafeArea(
                              top: false,
                              child: Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(12, 4, 12, 10),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: TextField(
                                        controller: _chatController,
                                        enabled: _isLive,
                                        textInputAction: TextInputAction.send,
                                        onSubmitted: (_) =>
                                            _sendLiveChatMessage(),
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          color: textPrimary,
                                        ),
                                        decoration: InputDecoration(
                                          hintText: !_isLive
                                              ? 'Chat is active when radio is on air'
                                              : (_replyingToSender != null
                                                  ? 'Write a reply...'
                                                  : 'Say Amen or share a thought...'),
                                          hintStyle: TextStyle(
                                            fontSize: 13,
                                            color: isDark
                                                ? Colors.white38
                                                : Colors.black45,
                                          ),
                                          isDense: true,
                                          contentPadding:
                                              const EdgeInsets.symmetric(
                                                  horizontal: 14, vertical: 10),
                                          filled: true,
                                          fillColor: isDark
                                              ? Colors.white
                                                  .withValues(alpha: 0.08)
                                              : const Color(0xFFF6F4EF),
                                          border: OutlineInputBorder(
                                            borderRadius:
                                                BorderRadius.circular(22),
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
                                        icon: const Icon(Icons.send_rounded,
                                            size: 18, color: Colors.black),
                                        onPressed: _sendLiveChatMessage,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  );
                },
              );
            },
          ),
        );
      },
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
