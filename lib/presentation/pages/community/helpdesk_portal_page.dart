import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers/community_provider.dart';
import '../../../core/theme/app_colors.dart';
import '../../../data/services/api_service.dart';
import '../../../main.dart';
import '../../widgets/app_image.dart';

class HelpDeskPortalPage extends ConsumerStatefulWidget {
  const HelpDeskPortalPage({super.key});

  @override
  ConsumerState<HelpDeskPortalPage> createState() => _HelpDeskPortalPageState();
}

class _HelpDeskPortalPageState extends ConsumerState<HelpDeskPortalPage>
    with SingleTickerProviderStateMixin {
  final ApiService _api = ApiService();
  late final TabController _tabController;

  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _dmThreads = [];
  List<Map<String, dynamic>> _communityRooms = [];

  // Radio chat state
  bool _radioLive = false;
  bool _radioLoading = false;
  bool _sendingRadio = false;
  List<Map<String, dynamic>> _radioMessages = [];
  final TextEditingController _radioController = TextEditingController();
  Timer? _radioPollTimer;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _tabController.addListener(() {
      if (_tabController.index == 2 && _radioPollTimer == null) {
        _loadRadioChat();
        _radioPollTimer = Timer.periodic(
          const Duration(seconds: 4),
          (_) => _loadRadioChat(silent: true),
        );
      }
    });
    _loadInbox();
  }

  @override
  void dispose() {
    _radioPollTimer?.cancel();
    _radioController.dispose();
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadInbox() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await _api.get('/community/helpdesk/inbox/');
      if (!mounted) return;
      if (res.isSuccess) {
        final dms = (res.data['dm_threads'] as List? ?? [])
            .whereType<Map<String, dynamic>>()
            .toList();
        final rooms = (res.data['community_rooms'] as List? ?? [])
            .whereType<Map<String, dynamic>>()
            .toList();
        setState(() {
          _dmThreads = dms;
          _communityRooms = rooms;
          _loading = false;
        });
      } else {
        setState(() {
          _error = res.data['error']?.toString() ??
              'Could not load Help Desk inbox';
          _loading = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Failed to load Help Desk inbox: $e';
        _loading = false;
      });
    }
  }

  Future<void> _loadRadioChat({bool silent = false}) async {
    if (!silent && mounted) setState(() => _radioLoading = true);
    try {
      final res = await _api.get('/livestream/chat/');
      if (!mounted) return;
      if (res.isSuccess) {
        final msgs = (res.data['messages'] as List? ?? [])
            .whereType<Map<String, dynamic>>()
            .toList();
        final isLive = res.data['broadcast_id'] != null;
        setState(() {
          _radioLive = isLive;
          _radioMessages = msgs;
          _radioLoading = false;
        });
      } else {
        setState(() => _radioLoading = false);
      }
    } catch (_) {
      if (mounted) setState(() => _radioLoading = false);
    }
  }

  Future<void> _sendRadioAsHelpdesk() async {
    final text = _radioController.text.trim();
    if (text.isEmpty || _sendingRadio) return;
    setState(() => _sendingRadio = true);
    _radioController.clear();
    try {
      final res = await _api.post('/livestream/chat/', {
        'text': text,
        'as_helpdesk': true,
      });
      if (!mounted) return;
      if (res.isSuccess) {
        final msgs = (res.data['messages'] as List? ?? [])
            .whereType<Map<String, dynamic>>()
            .toList();
        setState(() {
          _radioMessages = msgs;
          _radioLive = true;
        });
      } else {
        final err = res.data['error']?.toString() ?? 'Could not send message';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(err), backgroundColor: Colors.red.shade700),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red.shade700),
        );
      }
    } finally {
      if (mounted) setState(() => _sendingRadio = false);
    }
  }

  Future<void> _startNewHelpdeskDm() async {
    final p = ref.read(communityChangeNotifierProvider);
    final members = p.allMembers
        .where((m) => !m.isHelpdeskAccount)
        .toList();
    String query = '';
    final selected = await showModalBottomSheet<OnlineMember>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final filtered = query.isEmpty
                ? members
                : members
                    .where((m) =>
                        m.name.toLowerCase().contains(query.toLowerCase()))
                    .toList();
            return DraggableScrollableSheet(
              initialChildSize: 0.72,
              minChildSize: 0.45,
              maxChildSize: 0.92,
              expand: false,
              builder: (_, ctrl) => Column(
                children: [
                  const SizedBox(height: 12),
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.grey.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 14, 16, 8),
                    child: Text(
                      'Message Member as @Citygate_helpdesk',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: TextField(
                      onChanged: (v) => setModalState(() => query = v),
                      decoration: InputDecoration(
                        hintText: 'Search member...',
                        prefixIcon: const Icon(Icons.search, size: 20),
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ListView.builder(
                      controller: ctrl,
                      itemCount: filtered.length,
                      itemBuilder: (_, i) {
                        final m = filtered[i];
                        return ListTile(
                          leading: CircleAvatar(
                            backgroundColor:
                                AppColors.primaryGold.withValues(alpha: 0.2),
                            child: m.photoUrl != null
                                ? ClipOval(
                                    child: AppImage(
                                        imagePath: m.photoUrl!,
                                        width: 40,
                                        height: 40))
                                : Text(m.name.isNotEmpty
                                    ? m.name[0].toUpperCase()
                                    : '?'),
                          ),
                          title: Text(m.name,
                              style: const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: Text(m.department ?? 'Member'),
                          trailing: m.isOnline
                              ? const Icon(Icons.circle,
                                  color: Colors.green, size: 10)
                              : null,
                          onTap: () => Navigator.pop(ctx, m),
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );

    if (selected == null || !mounted) return;
    final res = await _api.post('/community/helpdesk/dm/${selected.id}/', {});
    if (!mounted) return;
    if (res.isSuccess) {
      final roomId = (res.data['id'] as num?)?.toInt();
      if (roomId != null) {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => HelpDeskRoomChatPage(
              roomId: roomId,
              title: selected.name,
              subtitle: 'DM as @Citygate_helpdesk',
            ),
          ),
        );
        _loadInbox();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            Icon(Icons.support_agent_rounded, color: AppColors.primaryGold),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                '@Citygate_helpdesk Portal',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'New DM as @Citygate_helpdesk',
            icon: const Icon(Icons.edit_square, color: AppColors.primaryGold),
            onPressed: _startNewHelpdeskDm,
          ),
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _loadInbox,
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: AppColors.primaryGold,
          labelColor: AppColors.primaryGold,
          unselectedLabelColor:
              isDark ? Colors.white60 : Colors.black54,
          tabs: [
            Tab(text: 'Inbox (${_dmThreads.length})'),
            Tab(text: 'Rooms (${_communityRooms.length})'),
            const Tab(text: 'Radio Chat'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildDmTab(isDark),
          _buildRoomsTab(isDark),
          _buildRadioTab(isDark),
        ],
      ),
    );
  }

  Widget _buildDmTab(bool isDark) {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.primaryGold),
      );
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: _loadInbox,
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }
    if (_dmThreads.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.mark_chat_unread_outlined,
                  size: 52, color: AppColors.primaryGold.withValues(alpha: 0.7)),
              const SizedBox(height: 12),
              const Text(
                'No member messages yet',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text(
                'Members who message @Citygate_helpdesk will appear here, or tap + above to start a conversation.',
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: isDark ? Colors.white60 : Colors.black54,
                    fontSize: 13),
              ),
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadInbox,
      color: AppColors.primaryGold,
      child: ListView.separated(
        padding: const EdgeInsets.all(12),
        itemCount: _dmThreads.length,
        separatorBuilder: (_, __) => const SizedBox(height: 8),
        itemBuilder: (context, index) {
          final t = _dmThreads[index];
          final roomId = (t['room_id'] as num?)?.toInt() ?? 0;
          final name = (t['member_name'] ?? 'Member').toString();
          final photo = t['member_photo']?.toString();
          final isOnline = t['is_online'] == true;
          final lastMsg = (t['last_message'] ?? '').toString();
          final fromHd = t['last_sender_is_helpdesk'] == true;
          final unread = (t['unread_count'] as num?)?.toInt() ?? 0;

          return Card(
            elevation: 0,
            color: isDark ? const Color(0xFF1A1921) : Colors.grey.shade50,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(
                color: unread > 0
                    ? AppColors.primaryGold.withValues(alpha: 0.6)
                    : (isDark ? Colors.white12 : Colors.grey.shade200),
              ),
            ),
            child: ListTile(
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              leading: Stack(
                children: [
                  CircleAvatar(
                    radius: 22,
                    backgroundColor:
                        AppColors.primaryGold.withValues(alpha: 0.2),
                    child: photo != null && photo.isNotEmpty
                        ? ClipOval(
                            child: AppImage(
                                imagePath: photo, width: 44, height: 44))
                        : Text(name.isNotEmpty ? name[0].toUpperCase() : '?'),
                  ),
                  if (isOnline)
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: Container(
                        width: 11,
                        height: 11,
                        decoration: BoxDecoration(
                          color: Colors.green,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: isDark
                                ? const Color(0xFF1A1921)
                                : Colors.white,
                            width: 1.8,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              title: Text(
                name,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(
                lastMsg.isEmpty
                    ? 'Tap to chat as @Citygate_helpdesk'
                    : (fromHd ? '@Citygate_helpdesk: $lastMsg' : lastMsg),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  color: isDark ? Colors.white70 : Colors.black54,
                ),
              ),
              trailing: unread > 0
                  ? CircleAvatar(
                      radius: 12,
                      backgroundColor: AppColors.primaryGold,
                      child: Text(
                        '$unread',
                        style: const TextStyle(
                          color: Colors.black,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    )
                  : const Icon(Icons.chevron_right_rounded),
              onTap: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => HelpDeskRoomChatPage(
                      roomId: roomId,
                      title: name,
                      subtitle: 'Replying as @Citygate_helpdesk',
                    ),
                  ),
                );
                _loadInbox();
              },
            ),
          );
        },
      ),
    );
  }

  Widget _buildRoomsTab(bool isDark) {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.primaryGold),
      );
    }
    if (_communityRooms.isEmpty) {
      return const Center(child: Text('No active community rooms.'));
    }
    return ListView.separated(
      padding: const EdgeInsets.all(12),
      itemCount: _communityRooms.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final r = _communityRooms[index];
        final roomId = (r['room_id'] as num?)?.toInt() ?? 0;
        final name = (r['name'] ?? 'Room').toString();
        final desc = (r['description'] ?? '').toString();
        return Card(
          elevation: 0,
          color: isDark ? const Color(0xFF1A1921) : Colors.grey.shade50,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(
              color: isDark ? Colors.white12 : Colors.grey.shade200,
            ),
          ),
          child: ListTile(
            leading: const CircleAvatar(
              backgroundColor: AppColors.primaryGold,
              child: Icon(Icons.forum_rounded, color: Colors.black, size: 20),
            ),
            title: Text(name, style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: desc.isNotEmpty
                ? Text(desc, maxLines: 1, overflow: TextOverflow.ellipsis)
                : const Text('Post as @Citygate_helpdesk'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => HelpDeskRoomChatPage(
                    roomId: roomId,
                    title: name,
                    subtitle: 'Posting as @Citygate_helpdesk',
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildRadioTab(bool isDark) {
    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          color: _radioLive
              ? Colors.green.withValues(alpha: 0.14)
              : Colors.orange.withValues(alpha: 0.14),
          child: Row(
            children: [
              Icon(
                Icons.radio_rounded,
                size: 18,
                color: _radioLive ? Colors.green : Colors.orange,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _radioLive
                      ? 'Citygate Radio is ON AIR — send official messages as @Citygate_helpdesk'
                      : 'Citygate Radio is currently OFF AIR',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: _radioLive ? Colors.green.shade300 : Colors.orange,
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.refresh, size: 18),
                onPressed: _loadRadioChat,
              ),
            ],
          ),
        ),
        Expanded(
          child: _radioLoading
              ? const Center(
                  child: CircularProgressIndicator(color: AppColors.primaryGold),
                )
              : _radioMessages.isEmpty
                  ? Center(
                      child: Text(
                        _radioLive
                            ? 'No radio chat messages yet.'
                            : 'Start a live broadcast to chat with listeners.',
                        style: TextStyle(
                          color: isDark ? Colors.white60 : Colors.black54,
                        ),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.all(12),
                      itemCount: _radioMessages.length,
                      itemBuilder: (context, i) {
                        final m = _radioMessages[i];
                        final isHd = m['is_helpdesk'] == true ||
                            m['sender_name'] == '@Citygate_helpdesk';
                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: isHd
                                ? AppColors.primaryGold.withValues(alpha: 0.15)
                                : (isDark
                                    ? const Color(0xFF1A1921)
                                    : Colors.grey.shade100),
                            borderRadius: BorderRadius.circular(12),
                            border: isHd
                                ? Border.all(
                                    color: AppColors.primaryGold
                                        .withValues(alpha: 0.5))
                                : null,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  if (isHd) ...[
                                    const Icon(Icons.verified_rounded,
                                        size: 14, color: AppColors.primaryGold),
                                    const SizedBox(width: 4),
                                  ],
                                  Text(
                                    (m['sender_name'] ?? 'Member').toString(),
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 12.5,
                                      color: isHd
                                          ? AppColors.primaryGold
                                          : (isDark
                                              ? Colors.white
                                              : Colors.black87),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text((m['text'] ?? '').toString()),
                            ],
                          ),
                        );
                      },
                    ),
        ),
        SafeArea(
          top: false,
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF14141A) : Colors.white,
              border: Border(
                top: BorderSide(
                  color: isDark ? Colors.white12 : Colors.grey.shade200,
                ),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _radioController,
                    enabled: _radioLive,
                    decoration: InputDecoration(
                      hintText: _radioLive
                          ? 'Send to Radio as @Citygate_helpdesk...'
                          : 'Radio is off air',
                      isDense: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(24),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                    ),
                    onSubmitted: (_) => _sendRadioAsHelpdesk(),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  onPressed:
                      (_radioLive && !_sendingRadio) ? _sendRadioAsHelpdesk : null,
                  style: IconButton.styleFrom(
                    backgroundColor: AppColors.primaryGold,
                    foregroundColor: Colors.black,
                  ),
                  icon: _sendingRadio
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.black),
                        )
                      : const Icon(Icons.send_rounded),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class HelpDeskRoomChatPage extends StatefulWidget {
  final int roomId;
  final String title;
  final String subtitle;

  const HelpDeskRoomChatPage({
    super.key,
    required this.roomId,
    required this.title,
    required this.subtitle,
  });

  @override
  State<HelpDeskRoomChatPage> createState() => _HelpDeskRoomChatPageState();
}

class _HelpDeskRoomChatPageState extends State<HelpDeskRoomChatPage> {
  final ApiService _api = ApiService();
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  bool _loading = true;
  bool _sending = false;
  int? _helpdeskUserId;
  List<Map<String, dynamic>> _messages = [];
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    _loadMessages();
    _pollTimer = Timer.periodic(
      const Duration(seconds: 4),
      (_) => _loadMessages(silent: true),
    );
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadMessages({bool silent = false}) async {
    if (!silent && mounted) setState(() => _loading = true);
    try {
      final res =
          await _api.get('/community/helpdesk/rooms/${widget.roomId}/messages/');
      if (!mounted) return;
      if (res.isSuccess) {
        final list = (res.data['messages'] as List? ?? [])
            .whereType<Map<String, dynamic>>()
            .toList();
        final hdId = (res.data['helpdesk_user_id'] as num?)?.toInt();
        setState(() {
          _helpdeskUserId = hdId;
          _messages = list;
          _loading = false;
        });
        if (!silent) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (_scrollController.hasClients) {
              _scrollController.jumpTo(
                  _scrollController.position.maxScrollExtent);
            }
          });
        }
      } else {
        setState(() => _loading = false);
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    _controller.clear();
    try {
      final res = await _api.post(
        '/community/helpdesk/rooms/${widget.roomId}/messages/',
        {'text': text},
      );
      if (!mounted) return;
      if (res.isSuccess) {
        setState(() {
          _messages.add(res.data);
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_scrollController.hasClients) {
            _scrollController.animateTo(
              _scrollController.position.maxScrollExtent,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOut,
            );
          }
        });
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.title,
                style:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            Text(
              widget.subtitle,
              style: const TextStyle(
                  fontSize: 11.5, color: AppColors.primaryGold),
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: _loading
                ? const Center(
                    child: CircularProgressIndicator(
                        color: AppColors.primaryGold),
                  )
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.all(14),
                    itemCount: _messages.length,
                    itemBuilder: (context, i) {
                      final m = _messages[i];
                      final sender = m['sender'] is Map
                          ? m['sender'] as Map
                          : const {};
                      final senderId = (sender['id'] as num?)?.toInt();
                      final senderName =
                          (sender['name'] ?? 'Member').toString();
                      final isHd = (_helpdeskUserId != null &&
                              senderId == _helpdeskUserId) ||
                          senderName == '@Citygate_helpdesk';

                      return Align(
                        alignment: isHd
                            ? Alignment.centerRight
                            : Alignment.centerLeft,
                        child: Container(
                          constraints: BoxConstraints(
                            maxWidth: MediaQuery.sizeOf(context).width * 0.78,
                          ),
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 10),
                          decoration: BoxDecoration(
                            color: isHd
                                ? AppColors.primaryGold
                                : (isDark
                                    ? const Color(0xFF1F1E28)
                                    : Colors.grey.shade200),
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                isHd ? '@Citygate_helpdesk' : senderName,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: isHd
                                      ? Colors.black87
                                      : AppColors.primaryGold,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                (m['text'] ?? '').toString(),
                                style: TextStyle(
                                  fontSize: 14,
                                  color: isHd
                                      ? Colors.black
                                      : (isDark
                                          ? Colors.white
                                          : Colors.black87),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF14141A) : Colors.white,
                border: Border(
                  top: BorderSide(
                    color: isDark ? Colors.white12 : Colors.grey.shade200,
                  ),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _send(),
                      decoration: InputDecoration(
                        hintText: 'Reply as @Citygate_helpdesk...',
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24),
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 10),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _sending ? null : _send,
                    style: IconButton.styleFrom(
                      backgroundColor: AppColors.primaryGold,
                      foregroundColor: Colors.black,
                    ),
                    icon: _sending
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.black),
                          )
                        : const Icon(Icons.send_rounded),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
