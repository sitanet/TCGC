import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/image_cache_manager.dart';
import '../../../core/providers/audio_player_provider.dart';
import '../../../domain/entities/sermon.dart';
import '../../../data/services/favorites_service.dart';
import '../../../data/services/playlist_service.dart';
import '../../../data/services/download_service.dart';
import '../../../data/services/data_service.dart';
import '../../../data/services/audio_clip_service.dart';
import '../../../data/services/playback_position_service.dart';
import '../../../main.dart';
import '../../widgets/custom_app_bar.dart';
import '../../widgets/password_input_field.dart';
import '../../widgets/animated_play_button.dart';
import '../../widgets/resume_playback_sheet.dart';
import '../../widgets/auth_required_sheet.dart';
import '../../widgets/community/share_to_community_sheet.dart';

class AudioPlayerPage extends ConsumerStatefulWidget {
  final Sermon sermon;
  final Duration? initialPosition;
  final bool? startFromBeginning;

  const AudioPlayerPage({
    super.key,
    required this.sermon,
    this.initialPosition,
    this.startFromBeginning,
  });

  @override
  ConsumerState<AudioPlayerPage> createState() => _AudioPlayerPageState();

  /// Check if user can access this sermon
  static bool canAccess(
    Sermon sermon, {
    required bool isServiceTeamMember,
    bool isGeneralMarried = false,
    bool isInHouseMarried = false,
  }) {
    if (sermon.isServiceTeamOnly && !isServiceTeamMember) return false;
    if (sermon.isGeneralMarriedOnly && !isGeneralMarried) return false;
    if (sermon.isInHouseMarriedOnly && !isInHouseMarried) return false;
    return true;
  }
}

class _AudioPlayerPageState extends ConsumerState<AudioPlayerPage> {
  final FavoritesService _favoritesService = FavoritesService();
  final PlaylistService _playlistService = PlaylistService();
  final DownloadService _downloadService = DownloadService();
  final DataService _dataService = DataService();

  SpeakerModel? _speaker;
  List<Sermon> _otherMessages = [];
  List<Sermon> _relatedCategoryMessages = [];
  bool _isLoadingRelatedCategory = true;
  bool _showRemainingTime = true;
  bool _isBioExpanded = false;

  String _formatDate(DateTime date) {
    return '${date.day.toString().padLeft(2, '0')}-${date.month.toString().padLeft(2, '0')}-${date.year}';
  }

  @override
  void initState() {
    super.initState();
    _initializeServices();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkAccessAndPlay();
      _loadSpeakerInfo();
      Future.delayed(const Duration(milliseconds: 1200), () {
        if (!mounted) return;
        _loadRelatedCategoryMessages();
        // Pre-warm community rooms cache so Discuss opens instantly
        if (ref.read(authChangeNotifierProvider).isAuthenticated) {
          final community = ref.read(communityChangeNotifierProvider);
          if (community.rooms.isEmpty) {
            community.loadCachedData().then((_) {
              if (mounted && community.rooms.isEmpty) {
                community.fetchRooms();
              }
            });
          }
        }
      });
    });
  }

  String _normalizeSpeakerName(String input) {
    return input
        .toLowerCase()
        .replaceAll(RegExp(r'[.,]+'), ' ')
        .replaceAll(
          RegExp(r'\b(pastor|pst|rev|reverend|dr|minister|elder|evang|bishop|apostle|deacon|bro|sis)\b'),
          ' ',
        )
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  SpeakerModel? _matchSpeaker(List<SpeakerModel> speakers, String rawName) {
    final sermonSpeaker = rawName.toLowerCase().trim();
    final normSermon = _normalizeSpeakerName(rawName);
    if (sermonSpeaker.isEmpty) return null;

    // 1. Exact match
    for (final s in speakers) {
      final fullNameLower = s.fullName.toLowerCase().trim();
      final nameLower = s.name.toLowerCase().trim();
      if ((fullNameLower.isNotEmpty && fullNameLower == sermonSpeaker) ||
          (nameLower.isNotEmpty && nameLower == sermonSpeaker)) {
        return s;
      }
    }

    // 2. Normalized exact match (ignoring titles like Pastor/Pst./Rev.)
    if (normSermon.isNotEmpty) {
      for (final s in speakers) {
        final normFull = _normalizeSpeakerName(s.fullName);
        final normName = _normalizeSpeakerName(s.name);
        if ((normFull.isNotEmpty && normFull == normSermon) ||
            (normName.isNotEmpty && normName == normSermon)) {
          return s;
        }
      }

      // 3. Unordered word-set match (handles "Dimeji Elugbadebo" vs "Elugbadebo Dimeji")
      final sermonWords =
          normSermon.split(' ').where((w) => w.length > 1).toSet();
      if (sermonWords.length >= 2) {
        for (final s in speakers) {
          final speakerWords = _normalizeSpeakerName(s.name)
              .split(' ')
              .where((w) => w.length > 1)
              .toSet();
          if (speakerWords.length >= 2 &&
              (sermonWords.containsAll(speakerWords) ||
                  speakerWords.containsAll(sermonWords))) {
            return s;
          }
        }
      }
    }

    // 3. Safe non-empty contains match
    for (final s in speakers) {
      final fullNameLower = s.fullName.toLowerCase().trim();
      final nameLower = s.name.toLowerCase().trim();
      if (fullNameLower.isNotEmpty &&
          (fullNameLower.contains(sermonSpeaker) ||
              sermonSpeaker.contains(fullNameLower))) {
        return s;
      }
      if (nameLower.isNotEmpty &&
          (nameLower.contains(sermonSpeaker) ||
              sermonSpeaker.contains(nameLower))) {
        return s;
      }
    }
    return null;
  }

  Future<void> _loadSpeakerInfo() async {
    debugPrint('=== LOADING SPEAKER INFO ===');
    debugPrint('Sermon speaker: "${widget.sermon.speaker}"');
    if (widget.sermon.speaker == null || widget.sermon.speaker!.trim().isEmpty) {
      debugPrint('Speaker is null or empty, skipping');
      return;
    }

    try {
      List<SpeakerModel> speakers = [];
      try {
        speakers = await _dataService.getSpeakers();
        debugPrint('Got ${speakers.length} speakers from API');
      } catch (e) {
        debugPrint('Failed to fetch speakers: $e');
      }

      SpeakerModel? speaker = _matchSpeaker(speakers, widget.sermon.speaker!);
      if (speaker != null && mounted) {
        setState(() => _speaker = speaker);
      }

      // Retry with fresh server data if not matched or bio is empty (e.g. stale cache)
      if (speaker == null || (speaker.bio?.trim().isEmpty ?? true)) {
        try {
          final freshSpeakers = await _dataService.getSpeakers(forceRefresh: true);
          if (freshSpeakers.isNotEmpty) {
            speakers = freshSpeakers;
            speaker = _matchSpeaker(speakers, widget.sermon.speaker!) ?? speaker;
            if (speaker != null && mounted) {
              setState(() => _speaker = speaker);
            }
          }
        } catch (e) {
          debugPrint('Failed force-refresh speakers: $e');
        }
      }

      // Fallback so matched/named speaker always shows a card under the player
      if (speaker == null && mounted) {
        final rawName = widget.sermon.speaker!.trim();
        setState(() {
          _speaker = SpeakerModel(
            id: 0,
            name: rawName,
            fullName: rawName,
          );
        });
      }

      debugPrint(
        'Match result: ${speaker != null ? "id=${speaker.id}, name=${speaker.fullName}" : "fallback"}',
      );

      // Show explore section for all matched speakers
      if (speaker != null) {
        debugPrint('Speaker matched! Loading other messages...');

        // Try to load messages by speaker name
        final messages = await _dataService.getMessagesBySpeaker(
          widget.sermon.speaker!,
        );
        final otherMessages = messages
            .where((m) => m.id != widget.sermon.id)
            .take(5)
            .toList();

        if (mounted) {
          setState(() {
            _speaker = speaker;
            _otherMessages = otherMessages;
          });
        }
      } else {
        debugPrint('Speaker not found in speakers list');
        // Still try to get messages by speaker name even without a speaker profile match
        final messages = await _dataService.getMessagesBySpeaker(
          widget.sermon.speaker!,
        );
        if (messages.isNotEmpty) {
          debugPrint(
            'Found ${messages.length} messages by speaker name (no profile)',
          );
          final otherMessages = messages
              .where((m) => m.id != widget.sermon.id)
              .take(5)
              .toList();
          if (otherMessages.isNotEmpty && mounted) {
            // Create a minimal speaker model for display
            setState(() {
              _speaker = SpeakerModel(
                id: -1, // Mark as no profile
                name: widget.sermon.speaker!,
                fullName: widget.sermon.speaker!,
              );
              _otherMessages = otherMessages;
            });
          }
        }
      }
    } catch (e, st) {
      debugPrint('Error loading speaker info: $e');
      debugPrint('Stack: $st');
    }
  }

  Future<void> _loadRelatedCategoryMessages() async {
    try {
      List<Sermon> categoryMessages = [];

      // 1. Try loading by category ID / category string
      if (widget.sermon.category.isNotEmpty) {
        categoryMessages = await _dataService.getMessagesByCategory(widget.sermon.category);
      }

      // 2. Fallback to category name if category ID returned no items
      if (categoryMessages.isEmpty && widget.sermon.categoryName.isNotEmpty) {
        categoryMessages = await _dataService.getMessagesByCategoryName(widget.sermon.categoryName);
      }

      // 3. Fallback: load all messages and filter by category or categoryName
      if (categoryMessages.isEmpty) {
        final allMessages = await _dataService.getMessages();
        categoryMessages = allMessages.where((m) =>
          (widget.sermon.category.isNotEmpty && m.category == widget.sermon.category) ||
          (widget.sermon.categoryName.isNotEmpty && m.categoryName.toLowerCase() == widget.sermon.categoryName.toLowerCase())
        ).toList();
      }

      // Filter out the currently playing sermon
      final filteredCategoryMessages = categoryMessages
          .where((m) => m.id != widget.sermon.id)
          .toList();

      if (mounted) {
        setState(() {
          _relatedCategoryMessages = filteredCategoryMessages;
          _isLoadingRelatedCategory = false;
        });
      }
    } catch (e) {
      debugPrint('Error loading related category messages: $e');
      if (mounted) {
        setState(() {
          _isLoadingRelatedCategory = false;
        });
      }
    }
  }

  void _checkAccessAndPlay() {
    final authProvider = ref.read(authChangeNotifierProvider);
    final user = authProvider.user;
    final isServiceTeamMember = user?.isServiceTeamMember ?? false;
    final isGeneralMarried = user?.isGeneralMarried ?? false;
    final isInHouseMarried = user?.isInHouseMarried ?? false;

    final canAccess = AudioPlayerPage.canAccess(
      widget.sermon,
      isServiceTeamMember: isServiceTeamMember,
      isGeneralMarried: isGeneralMarried,
      isInHouseMarried: isInHouseMarried,
    );

    if (!canAccess) {
      if (!authProvider.isAuthenticated) {
        AuthRequiredSheet.show(
          context,
          title: 'Sign In to Access',
          message:
              'This message is reserved for church members. Sign in or create an account to listen.',
          featureIcon: Icons.lock_outline_rounded,
        );
        return;
      }
      _showAccessDeniedDialog();
    } else {
      _handlePlayback();
    }
  }

  String _getAccessDeniedMessage() {
    if (widget.sermon.isServiceTeamOnly) {
      return 'This message is only available for Service Team members.';
    } else if (widget.sermon.isGeneralMarriedOnly) {
      return 'This message is only available for General Married members.';
    } else if (widget.sermon.isInHouseMarriedOnly) {
      return 'This message is only available for In-House Married members.';
    }
    return 'You do not have access to this content.';
  }

  void _showAccessDeniedDialog() {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: isDark ? AppColors.cardDark : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            Icon(Icons.lock, color: AppColors.primaryGold),
            const SizedBox(width: 8),
            const Text('Restricted Content'),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.lock_outline,
              size: 64,
              color: isDark
                  ? AppColors.textSecondaryDark
                  : AppColors.textSecondaryLight,
            ),
            const SizedBox(height: 16),
            Text(_getAccessDeniedMessage(), textAlign: TextAlign.center),
            const SizedBox(height: 8),
            Text(
              'Please contact an administrator if you believe you should have access.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: isDark
                    ? AppColors.textSecondaryDark
                    : AppColors.textSecondaryLight,
                fontSize: 13,
              ),
            ),
          ],
        ),
        actions: [
          ElevatedButton(
            onPressed: () {
              Navigator.pop(dialogContext);
              Navigator.pop(context);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primaryGold,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> _handlePlayback() async {
    if (!mounted) return;

    final audioProvider = ref.read(audioPlayerChangeNotifierProvider);

    // If this sermon is already playing, don't restart
    if (audioProvider.currentSermon?.id == widget.sermon.id &&
        (audioProvider.isPlaying || audioProvider.isLoading)) {
      return;
    }

    // If explicit position or startFromBeginning was requested
    if (widget.initialPosition != null) {
      if (widget.startFromBeginning == true || widget.initialPosition == Duration.zero) {
        await audioProvider.clearSavedPosition(widget.sermon.id);
        await audioProvider.playSermon(widget.sermon);
      } else {
        await audioProvider.playSermonFromPosition(
          widget.sermon,
          widget.initialPosition!,
        );
      }
      return;
    }

    final savedPosition = audioProvider.getSavedPosition(widget.sermon.id);

    if (savedPosition != null && savedPosition.isSignificant) {
      ResumePlaybackHelper.showResumeSheet(
        context: context,
        sermon: widget.sermon,
        position: savedPosition,
        onContinue: () {
          audioProvider.playSermonFromPosition(
            widget.sermon,
            savedPosition.position,
          );
        },
        onStartOver: () {
          audioProvider.clearSavedPosition(widget.sermon.id);
          audioProvider.playSermon(widget.sermon);
        },
      );
    } else {
      await audioProvider.playSermon(widget.sermon);
    }
  }

  Future<void> _initializeServices() async {
    await _favoritesService.initialize();
    await _playlistService.initialize();
    await _downloadService.initialize();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final audioProvider = ref.watch(audioPlayerChangeNotifierProvider);
    final errorMessage = audioProvider.errorMessage;

    // Show rating dialog after first successful play
    ref.listen<AudioPlayerProvider>(audioPlayerChangeNotifierProvider, (
      previous,
      next,
    ) {
      if (next.shouldShowRatingPopup && mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            next.showRatingDialogIfNeeded(context);
          }
        });
      }
    });

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
        statusBarBrightness: Brightness.light,
      ),
      child: Scaffold(
        appBar: CustomAppBar(
          title: widget.sermon.categoryName.isNotEmpty
              ? widget.sermon.categoryName
              : widget.sermon.category,
          lightBackground: true,
          actions: [
            IconButton(
              onPressed: () => _showActionsBottomSheet(context, isDark),
              icon: const Icon(Icons.more_vert),
              tooltip: 'More options',
            ),
          ],
        ),
        body: Builder(
          builder: (context) {
            return SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              child: Column(
                children: [
                  _buildAlbumArt(isDark, audioProvider.isPlaying),
                  const SizedBox(height: 24),
                  _buildSongInfo(context),
                  const SizedBox(height: 20),
                  _buildQuickActionsRow(isDark, audioProvider),
                  const SizedBox(height: 24),
                  _buildProgressBar(isDark, audioProvider),
                  const SizedBox(height: 20),
                  _buildControlsWithSpeed(isDark, audioProvider),
                  const SizedBox(height: 16),
                  if (errorMessage != null)
                    _buildCompactDownloadNotice(isDark, audioProvider),
                  const SizedBox(height: 24),
                  _buildSpeakerProfileSection(isDark),
                  const SizedBox(height: 24),
                  _buildRelatedCategorySection(isDark),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildSpeakerProfileSection(bool isDark) {
    final speaker = _speaker;
    if (speaker == null) {
      return const SizedBox.shrink();
    }
    final bio = speaker.bio?.trim() ?? '';

    final textStyle = TextStyle(
      fontSize: 13.5,
      height: 1.55,
      color: isDark ? Colors.white.withValues(alpha: 0.88) : Colors.black87,
    );

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? [const Color(0xFF231D12), const Color(0xFF14110C)]
              : [const Color(0xFFFFFDF7), const Color(0xFFF7EED9)],
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: AppColors.primaryGold.withValues(alpha: isDark ? 0.4 : 0.55),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: AppColors.primaryGold.withValues(alpha: isDark ? 0.12 : 0.14),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Minister header
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: AppColors.primaryGold, width: 1.8),
                ),
                child: ClipOval(
                  child: speaker.photoUrl != null && speaker.photoUrl!.isNotEmpty
                      ? CachedNetworkImage(
                          imageUrl: speaker.photoUrl!,
                          cacheManager: CustomImageCacheManager.instance,
                          width: 50,
                          height: 50,
                          fit: BoxFit.cover,
                          placeholder: (_, __) => _buildMiniSpeakerInitial(speaker.fullName),
                          errorWidget: (_, __, ___) => _buildMiniSpeakerInitial(speaker.fullName),
                        )
                      : _buildMiniSpeakerInitial(speaker.fullName),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: AppColors.primaryGold.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Text(
                        'MINISTER PROFILE',
                        style: TextStyle(
                          color: AppColors.primaryGold,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.8,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      speaker.fullName,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: isDark ? Colors.white : AppColors.textPrimaryLight,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (speaker.title != null && speaker.title!.isNotEmpty) ...[
                      const SizedBox(height: 1),
                      Text(
                        speaker.title!,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.primaryGold,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (bio.isNotEmpty) ...[
            const SizedBox(height: 14),
            Divider(
              height: 1,
              color: AppColors.primaryGold.withValues(alpha: 0.22),
            ),
            const SizedBox(height: 12),
            // Bio with 5-line preview & Read more pull-down
            LayoutBuilder(
              builder: (context, constraints) {
                final painter = TextPainter(
                  text: TextSpan(text: bio, style: textStyle),
                  maxLines: 5,
                  textDirection: TextDirection.ltr,
                )..layout(maxWidth: constraints.maxWidth);
                final hasOverflow = painter.didExceedMaxLines;

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AnimatedSize(
                      duration: const Duration(milliseconds: 240),
                      curve: Curves.easeInOut,
                      alignment: Alignment.topCenter,
                      child: Text(
                        bio,
                        style: textStyle,
                        maxLines: _isBioExpanded ? null : 5,
                        overflow: _isBioExpanded ? TextOverflow.visible : TextOverflow.ellipsis,
                      ),
                    ),
                    if (hasOverflow) ...[
                      const SizedBox(height: 10),
                      GestureDetector(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() => _isBioExpanded = !_isBioExpanded);
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: AppColors.primaryGold.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: AppColors.primaryGold.withValues(alpha: 0.45),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _isBioExpanded ? 'Show less' : 'Read more',
                                style: const TextStyle(
                                  color: AppColors.primaryGold,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Icon(
                                _isBioExpanded
                                    ? Icons.keyboard_arrow_up_rounded
                                    : Icons.keyboard_arrow_down_rounded,
                                color: AppColors.primaryGold,
                                size: 16,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildMiniSpeakerInitial(String name) {
    return Container(
      width: 50,
      height: 50,
      color: AppColors.primaryGold.withValues(alpha: 0.2),
      alignment: Alignment.center,
      child: Text(
        name.isNotEmpty ? name[0].toUpperCase() : '?',
        style: const TextStyle(
          color: AppColors.primaryGold,
          fontSize: 20,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  Widget _buildRelatedCategorySection(bool isDark) {
    if (_isLoadingRelatedCategory || _relatedCategoryMessages.isEmpty) {
      return const SizedBox.shrink();
    }

    final categoryTitle = widget.sermon.categoryName.isNotEmpty
        ? widget.sermon.categoryName
        : 'Related Messages';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(),
        const SizedBox(height: 20),

        // Section Header Row
        Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppColors.primaryGold.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                Icons.grid_view_rounded,
                size: 20,
                color: AppColors.primaryGold,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'More in $categoryTitle',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    '${_relatedCategoryMessages.length} related messages',
                    style: TextStyle(
                      fontSize: 12,
                      color: isDark
                          ? AppColors.textSecondaryDark
                          : AppColors.textSecondaryLight,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),

        // Horizontal Carousel List
        SizedBox(
          height: 225,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            itemCount: _relatedCategoryMessages.length,
            itemBuilder: (context, index) {
              final message = _relatedCategoryMessages[index];
              return _buildRelatedCategoryCard(message, isDark);
            },
          ),
        ),
        const SizedBox(height: 24),
      ],
    );
  }

  Widget _buildRelatedCategoryCard(Sermon message, bool isDark) {
    final speakerName = message.speaker != null && message.speaker!.isNotEmpty
        ? message.speaker!
        : 'TCGC';

    return GestureDetector(
      onTap: () {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => AudioPlayerPage(sermon: message)),
        );
      },
      child: Container(
        width: 155,
        margin: const EdgeInsets.only(right: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 1. 1:1 Square Poster Artwork Card
            AspectRatio(
              aspectRatio: 1.0,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.12),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: message.imageUrl != null && message.imageUrl!.isNotEmpty
                            ? CachedNetworkImage(
                                imageUrl: message.imageUrl!,
                                cacheManager: CustomImageCacheManager.instance,
                                fit: BoxFit.cover,
                                alignment: Alignment.topCenter,
                                memCacheWidth: 310,
                                fadeInDuration: Duration.zero,
                                fadeOutDuration: Duration.zero,
                                placeholder: (_, __) => Container(
                                  color: isDark ? AppColors.cardDark : AppColors.dividerLight,
                                  child: const Icon(Icons.music_note, size: 32, color: AppColors.primaryGold),
                                ),
                                errorWidget: (_, __, ___) => Container(
                                  color: isDark ? AppColors.cardDark : AppColors.dividerLight,
                                  child: const Icon(Icons.music_note, size: 32, color: AppColors.primaryGold),
                                ),
                              )
                            : Container(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: [
                                      AppColors.primaryGold.withValues(alpha: 0.7),
                                      isDark ? AppColors.cardDark : const Color(0xFF1E293B),
                                    ],
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                  ),
                                ),
                                child: const Center(
                                  child: Icon(Icons.music_note, size: 36, color: Colors.white),
                                ),
                              ),
                      ),
                      // Floating Play Button
                      Positioned(
                        right: 8,
                        bottom: 8,
                        child: Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: AppColors.primaryGold,
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.3),
                                blurRadius: 6,
                                offset: const Offset(0, 2),
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.play_arrow_rounded,
                            color: Colors.white,
                            size: 20,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),

            // 2. Title directly below artwork card
            Text(
              message.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 13,
                height: 1.2,
                color: isDark ? Colors.white : AppColors.textPrimaryLight,
              ),
            ),

            const SizedBox(height: 2),

            // 3. Speaker Subtitle
            Text(
              speakerName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11,
                color: AppColors.primaryGold,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOtherMessageItem(Sermon message, bool isDark) {
    return GestureDetector(
      onTap: () {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => AudioPlayerPage(sermon: message)),
        );
      },
      child: Container(
        width: 150,
        margin: const EdgeInsets.only(right: 14),
        decoration: BoxDecoration(
          color: isDark ? AppColors.cardDark : Colors.white,
          borderRadius: BorderRadius.circular(14),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.08),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Image with play button overlay
            Stack(
              children: [
                ClipRRect(
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(14),
                  ),
                  child:
                      message.imageUrl != null && message.imageUrl!.isNotEmpty
                      ? CachedNetworkImage(
                          imageUrl: message.imageUrl!,
                          cacheManager: CustomImageCacheManager.instance,
                          width: 150,
                          height: 95,
                          fit: BoxFit.cover,
                          alignment: Alignment.topCenter,
                          memCacheWidth: 300,
                          useOldImageOnUrlChange: true,
                          fadeInDuration: Duration.zero,
                          fadeOutDuration: Duration.zero,
                          placeholder: (_, __) => Container(
                            width: 150,
                            height: 95,
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [
                                  AppColors.primaryGold.withOpacity(0.3),
                                  isDark
                                      ? AppColors.cardDark
                                      : AppColors.dividerLight,
                                ],
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                              ),
                            ),
                            child: const Icon(Icons.music_note, size: 32),
                          ),
                          errorWidget: (_, __, ___) => Container(
                            width: 150,
                            height: 95,
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [
                                  AppColors.primaryGold.withOpacity(0.3),
                                  isDark
                                      ? AppColors.cardDark
                                      : AppColors.dividerLight,
                                ],
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                              ),
                            ),
                            child: const Icon(Icons.music_note, size: 32),
                          ),
                        )
                      : Container(
                          width: 150,
                          height: 95,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                AppColors.primaryGold.withOpacity(0.3),
                                isDark
                                    ? AppColors.cardDark
                                    : AppColors.dividerLight,
                              ],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                          ),
                          child: const Icon(Icons.music_note, size: 32),
                        ),
                ),
                // Play button overlay
                Positioned.fill(
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(14),
                      ),
                      gradient: LinearGradient(
                        colors: [
                          Colors.transparent,
                          Colors.black.withOpacity(0.4),
                        ],
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                      ),
                    ),
                  ),
                ),
                Positioned(
                  bottom: 8,
                  right: 8,
                  child: Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: AppColors.primaryGold,
                      borderRadius: BorderRadius.circular(20),
                      boxShadow: [
                        BoxShadow(
                          color: AppColors.primaryGold.withOpacity(0.4),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: const Icon(
                      Icons.play_arrow,
                      color: Colors.white,
                      size: 18,
                    ),
                  ),
                ),
              ],
            ),
            // Content
            Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    message.title,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      fontSize: 12,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Icon(
                        Icons.folder_outlined,
                        size: 12,
                        color: isDark
                            ? AppColors.textSecondaryDark
                            : AppColors.textSecondaryLight,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          message.categoryName.isNotEmpty
                              ? message.categoryName
                              : message.category,
                          style: TextStyle(
                            fontSize: 10,
                            color: isDark
                                ? AppColors.textSecondaryDark
                                : AppColors.textSecondaryLight,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showSpeakerBioDialog(bool isDark) {
    if (_speaker == null) return;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.7,
        ),
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: isDark ? AppColors.cardDark : Colors.white,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(bottom: 24),
              decoration: BoxDecoration(
                color: isDark ? AppColors.dividerDark : AppColors.dividerLight,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            GestureDetector(
              onTap: () => _showFullMinisterPhoto(isDark),
              child: ClipOval(
                child:
                    _speaker!.photoUrl != null && _speaker!.photoUrl!.isNotEmpty
                    ? CachedNetworkImage(
                        imageUrl: _speaker!.photoUrl!,
                        cacheManager: CustomImageCacheManager.instance,
                        width: 100,
                        height: 100,
                        fit: BoxFit.cover,
                        useOldImageOnUrlChange: true,
                        fadeInDuration: Duration.zero,
                        fadeOutDuration: Duration.zero,
                        placeholder: (_, __) => Container(
                          width: 100,
                          height: 100,
                          color: isDark
                              ? AppColors.dividerDark
                              : AppColors.dividerLight,
                          child: const Icon(Icons.person, size: 50),
                        ),
                        errorWidget: (_, __, ___) => Container(
                          width: 100,
                          height: 100,
                          color: isDark
                              ? AppColors.dividerDark
                              : AppColors.dividerLight,
                          child: const Icon(Icons.person, size: 50),
                        ),
                      )
                    : Container(
                        width: 100,
                        height: 100,
                        color: isDark
                            ? AppColors.dividerDark
                            : AppColors.dividerLight,
                        child: Center(
                          child: Text(
                            _speaker!.fullName.isNotEmpty
                                ? _speaker!.fullName[0].toUpperCase()
                                : '?',
                            style: TextStyle(
                              fontSize: 40,
                              fontWeight: FontWeight.bold,
                              color: AppColors.primaryGold,
                            ),
                          ),
                        ),
                      ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              _speaker!.fullName,
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
              textAlign: TextAlign.center,
            ),
            if (_speaker!.title != null && _speaker!.title!.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                _speaker!.title!,
                style: TextStyle(fontSize: 14, color: AppColors.primaryGold),
                textAlign: TextAlign.center,
              ),
            ],
            if (_speaker!.bio != null && _speaker!.bio!.isNotEmpty) ...[
              const SizedBox(height: 16),
              Flexible(
                child: SingleChildScrollView(
                  child: Text(
                    _speaker!.bio!,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: isDark
                          ? AppColors.textSecondaryDark
                          : AppColors.textSecondaryLight,
                      height: 1.5,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            ] else ...[
              const SizedBox(height: 16),
              Text(
                'No bio available',
                style: TextStyle(
                  color: isDark
                      ? AppColors.textSecondaryDark
                      : AppColors.textSecondaryLight,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ],
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () => Navigator.pop(context),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primaryGold,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Text('Close'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showFullMinisterPhoto(bool isDark) {
    if (_speaker == null) return;

    Navigator.of(context).push(
      PageRouteBuilder(
        opaque: false,
        barrierColor: Colors.black87,
        barrierDismissible: true,
        pageBuilder: (context, animation, secondaryAnimation) {
          return FadeTransition(
            opacity: animation,
            child: Scaffold(
              backgroundColor: Colors.transparent,
              body: GestureDetector(
                onTap: () => Navigator.pop(context),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // Full screen photo
                    if (_speaker!.photoUrl != null &&
                        _speaker!.photoUrl!.isNotEmpty)
                      CachedNetworkImage(
                        imageUrl: _speaker!.photoUrl!,
                        cacheManager: CustomImageCacheManager.instance,
                        fit: BoxFit.cover,
                        useOldImageOnUrlChange: true,
                        fadeInDuration: Duration.zero,
                        fadeOutDuration: Duration.zero,
                        placeholder: (_, __) => Container(
                          color: Colors.black,
                          child: const Center(
                            child: CircularProgressIndicator(
                              color: Colors.white,
                            ),
                          ),
                        ),
                        errorWidget: (_, __, ___) => Container(
                          color: Colors.black,
                          child: Center(
                            child: Icon(
                              Icons.person,
                              size: 100,
                              color: Colors.white.withOpacity(0.5),
                            ),
                          ),
                        ),
                      )
                    else
                      Container(
                        color: isDark
                            ? AppColors.cardDark
                            : AppColors.dividerLight,
                        child: Center(
                          child: Text(
                            _speaker!.fullName.isNotEmpty
                                ? _speaker!.fullName[0].toUpperCase()
                                : '?',
                            style: TextStyle(
                              fontSize: 120,
                              fontWeight: FontWeight.bold,
                              color: AppColors.primaryGold,
                            ),
                          ),
                        ),
                      ),
                    // Gradient overlay at the bottom for bio
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: Container(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              Colors.transparent,
                              Colors.black.withOpacity(0.7),
                              Colors.black.withOpacity(0.9),
                            ],
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                          ),
                        ),
                        padding: const EdgeInsets.fromLTRB(24, 60, 24, 40),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Name
                            Text(
                              _speaker!.fullName,
                              style: const TextStyle(
                                fontSize: 28,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                            // Title
                            if (_speaker!.title != null &&
                                _speaker!.title!.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                _speaker!.title!,
                                style: TextStyle(
                                  fontSize: 16,
                                  color: AppColors.primaryGold,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                            // Bio
                            if (_speaker!.bio != null &&
                                _speaker!.bio!.isNotEmpty) ...[
                              const SizedBox(height: 16),
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxHeight:
                                      MediaQuery.of(context).size.height * 0.3,
                                ),
                                child: SingleChildScrollView(
                                  child: Text(
                                    _speaker!.bio!,
                                    style: TextStyle(
                                      fontSize: 14,
                                      color: Colors.white.withOpacity(0.9),
                                      height: 1.5,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    // Close button
                    Positioned(
                      top: MediaQuery.of(context).padding.top + 16,
                      right: 16,
                      child: IconButton(
                        onPressed: () => Navigator.pop(context),
                        icon: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: Colors.black.withOpacity(0.5),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.close,
                            color: Colors.white,
                            size: 24,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  void _showSpeedBottomSheet(bool isDark, AudioPlayerProvider audioProvider) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        final bottomPadding = MediaQuery.of(context).padding.bottom;
        return Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.75,
          ),
          padding: EdgeInsets.only(top: 14, bottom: 16 + bottomPadding),
          decoration: BoxDecoration(
            color: isDark ? AppColors.cardDark : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: isDark ? AppColors.dividerDark : AppColors.dividerLight,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  child: Text(
                    'Playback Speed',
                    style: Theme.of(
                      context,
                    ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                  ),
                ),
                const Divider(height: 12),
                ...AudioPlayerProvider.availableSpeeds.map(
                  (speed) => ListTile(
                    dense: true,
                    visualDensity: const VisualDensity(vertical: -1),
                    leading: Icon(
                      audioProvider.playbackSpeed == speed
                          ? Icons.check
                          : Icons.speed,
                      color: audioProvider.playbackSpeed == speed
                          ? AppColors.primaryGold
                          : (isDark
                              ? AppColors.textSecondaryDark
                              : AppColors.textSecondaryLight),
                    ),
                    title: Text(
                      '${speed}x${speed == 1.0 ? ' (Normal)' : ''}',
                      style: TextStyle(
                        fontWeight: audioProvider.playbackSpeed == speed
                            ? FontWeight.w600
                            : FontWeight.normal,
                        color: audioProvider.playbackSpeed == speed
                            ? AppColors.primaryGold
                            : null,
                      ),
                    ),
                    onTap: () {
                      audioProvider.setPlaybackSpeed(speed);
                      Navigator.pop(context);
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildAlbumArt(bool isDark, bool isPlaying) {
    final screenWidth = MediaQuery.of(context).size.width;
    final artSize = (screenWidth * 0.72).clamp(210.0, 310.0);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
      width: artSize,
      height: artSize,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        color: isDark ? AppColors.cardDark : AppColors.dividerLight,
        boxShadow: [
          BoxShadow(
            color: isPlaying
                ? AppColors.primaryGold.withOpacity(isDark ? 0.35 : 0.28)
                : (isDark
                    ? Colors.black.withOpacity(0.3)
                    : Colors.black.withOpacity(0.08)),
            blurRadius: isPlaying ? 32 : 16,
            spreadRadius: isPlaying ? 2 : 0,
            offset: Offset(0, isPlaying ? 12 : 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: _buildAlbumImage(isDark, artSize),
      ),
    );
  }

  Widget _buildAlbumImage(bool isDark, double size) {
    if (widget.sermon.imageUrl == null || widget.sermon.imageUrl!.isEmpty) {
      return _buildPlaceholderArt(isDark);
    }
    return CachedNetworkImage(
      imageUrl: widget.sermon.imageUrl!,
      cacheManager: CustomImageCacheManager.instance,
      width: size,
      height: size,
      fit: BoxFit.cover,
      alignment: Alignment.topCenter,
      memCacheWidth: 600,
      useOldImageOnUrlChange: true,
      fadeInDuration: Duration.zero,
      fadeOutDuration: Duration.zero,
      placeholder: (_, __) => _buildPlaceholderArt(isDark),
      errorWidget: (_, __, ___) => _buildPlaceholderArt(isDark),
    );
  }

  Widget _buildPlaceholderArt(bool isDark) {
    return Stack(
      children: [
        Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                AppColors.primaryGold.withOpacity(0.3),
                isDark ? AppColors.cardDark : AppColors.surfaceLight,
              ],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
        ),
        Center(
          child: Icon(
            Icons.music_note,
            size: 80,
            color: AppColors.primaryGold.withOpacity(0.5),
          ),
        ),
      ],
    );
  }

  Widget _buildSongInfo(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final speakerName = widget.sermon.speaker;
    final categoryText = widget.sermon.categoryName.isNotEmpty
        ? widget.sermon.categoryName
        : widget.sermon.category;

    return Column(
      children: [
        Text(
          widget.sermon.title,
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.bold,
            letterSpacing: -0.3,
            height: 1.25,
          ),
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 10),
        if (speakerName != null && speakerName.isNotEmpty) ...[
          InkWell(
            onTap: _speaker != null
                ? () {
                    HapticFeedback.lightImpact();
                    _showSpeakerBioDialog(isDark);
                  }
                : null,
            borderRadius: BorderRadius.circular(20),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: isDark
                    ? AppColors.primaryGold.withOpacity(0.12)
                    : AppColors.primaryGold.withOpacity(0.08),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: AppColors.primaryGold.withOpacity(0.25),
                  width: 1,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.person_outline_rounded,
                    size: 16,
                    color: AppColors.primaryGold,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      speakerName,
                      style: TextStyle(
                        color: AppColors.primaryGold,
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (categoryText.isNotEmpty) ...[
              Text(
                categoryText,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: isDark
                      ? AppColors.textSecondaryDark
                      : AppColors.textSecondaryLight,
                  fontWeight: FontWeight.w500,
                ),
              ),
              Text(
                '  •  ',
                style: TextStyle(
                  color: isDark
                      ? AppColors.textSecondaryDark.withOpacity(0.5)
                      : AppColors.textSecondaryLight.withOpacity(0.5),
                  fontSize: 10,
                ),
              ),
            ],
            Text(
              _formatDate(widget.sermon.date),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: isDark
                    ? AppColors.textSecondaryDark
                    : AppColors.textSecondaryLight,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildQuickActionButton({
    required IconData icon,
    required String label,
    required VoidCallback? onTap,
    Color? iconColor,
    Color? textColor,
    Widget? customIcon,
    bool isActive = false,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final defaultColor = isDark ? Colors.white70 : Colors.black87;

    return Expanded(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                customIcon ??
                    Icon(
                      icon,
                      size: 22,
                      color: iconColor ?? defaultColor,
                    ),
                const SizedBox(height: 5),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                      color: textColor ??
                          (isActive
                              ? AppColors.primaryGold
                              : (isDark
                                  ? AppColors.textSecondaryDark
                                  : AppColors.textSecondaryLight)),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildQuickActionsRow(bool isDark, AudioPlayerProvider audioProvider) {
    return AnimatedBuilder(
      animation: Listenable.merge([_favoritesService, _downloadService]),
      builder: (context, _) {
        final isFavorite = _favoritesService.isFavorite(widget.sermon.id);
        final isDownloaded = _downloadService.isDownloaded(widget.sermon.id);
        final isDownloading = _downloadService.isDownloading(widget.sermon.id);
        final downloadProgress = _downloadService.getProgress(widget.sermon.id);
        final isTimerActive = audioProvider.isSleepTimerActive;
        final timerRemaining = audioProvider.sleepTimerRemaining;

        return Container(
          padding: const EdgeInsets.symmetric(vertical: 4),
          decoration: BoxDecoration(
            color: isDark
                ? AppColors.cardDark.withOpacity(0.5)
                : AppColors.surfaceLight.withOpacity(0.5),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _buildQuickActionButton(
                icon: isFavorite
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
                iconColor: isFavorite ? Colors.redAccent : null,
                label: isFavorite ? 'Favorited' : 'Favorite',
                isActive: isFavorite,
                onTap: () async {
                  HapticFeedback.lightImpact();
                  if (!ref.read(authChangeNotifierProvider).isAuthenticated) {
                    AuthRequiredSheet.show(
                      context,
                      title: 'Sign In to Save Favorites',
                      message:
                          'Create a free account or sign in to save your favorite messages and access them anywhere.',
                      featureIcon: Icons.favorite_rounded,
                    );
                    return;
                  }
                  await _favoritesService.toggleFavorite(widget.sermon);
                  _trackMessageStat('favorite', !isFavorite);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          isFavorite
                              ? 'Removed from favorites'
                              : 'Added to favorites',
                        ),
                        duration: const Duration(seconds: 2),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  }
                },
              ),
              _buildQuickActionButton(
                icon: isDownloaded
                    ? Icons.download_done_rounded
                    : (isDownloading
                        ? Icons.downloading_rounded
                        : Icons.download_outlined),
                iconColor: isDownloaded
                    ? Colors.green
                    : (isDownloading ? AppColors.primaryGold : null),
                customIcon: isDownloading
                    ? SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(
                          value: downloadProgress > 0 ? downloadProgress : null,
                          strokeWidth: 2.5,
                          color: AppColors.primaryGold,
                        ),
                      )
                    : null,
                label: isDownloaded
                    ? 'Saved'
                    : (isDownloading
                        ? '${(downloadProgress * 100).toInt()}%'
                        : 'Download'),
                isActive: isDownloaded || isDownloading,
                onTap: isDownloading
                    ? null
                    : () {
                        HapticFeedback.lightImpact();
                        if (!ref.read(authChangeNotifierProvider).isAuthenticated) {
                          AuthRequiredSheet.show(
                            context,
                            title: 'Sign In to Download',
                            message:
                                'Sign in to download messages for offline listening without an internet connection.',
                            featureIcon: Icons.download_rounded,
                          );
                          return;
                        }
                        if (isDownloaded) {
                          _showDeleteDownloadDialog(context, isDark);
                        } else {
                          _showDownloadProgressDialog(context, isDark);
                        }
                      },
              ),
              _buildQuickActionButton(
                icon: Icons.playlist_add_rounded,
                label: 'Playlist',
                onTap: () {
                  HapticFeedback.lightImpact();
                  if (!ref.read(authChangeNotifierProvider).isAuthenticated) {
                    AuthRequiredSheet.show(
                      context,
                      title: 'Sign In for Playlists',
                      message:
                          'Sign in to create, edit, and organize custom message playlists.',
                      featureIcon: Icons.playlist_add_rounded,
                    );
                    return;
                  }
                  _showPlaylistBottomSheet(context, isDark);
                },
              ),
              _buildQuickActionButton(
                icon: isTimerActive
                    ? Icons.timer_rounded
                    : Icons.timer_outlined,
                iconColor: isTimerActive ? AppColors.primaryGold : null,
                label: isTimerActive
                    ? (timerRemaining != null && timerRemaining.inMinutes > 0
                        ? '${timerRemaining.inMinutes}m left'
                        : '<1m')
                    : 'Timer',
                isActive: isTimerActive,
                onTap: () {
                  HapticFeedback.lightImpact();
                  _showSleepTimerBottomSheet(isDark, audioProvider);
                },
              ),
              _buildQuickActionButton(
                icon: Icons.forum_outlined,
                label: 'Discuss',
                onTap: () {
                  HapticFeedback.lightImpact();
                  _discussInCommunity();
                },
              ),
              _buildQuickActionButton(
                icon: Icons.content_cut_rounded,
                label: 'Cut',
                onTap: () {
                  HapticFeedback.lightImpact();
                  _showCutAndShareSheet(isDark, audioProvider);
                },
              ),
              _buildQuickActionButton(
                icon: Icons.share_outlined,
                label: 'Share',
                onTap: () {
                  HapticFeedback.lightImpact();
                  _shareSermon();
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildProgressBar(bool isDark, AudioPlayerProvider audioProvider) {
    final rawDuration = audioProvider.duration;
    final sermonDuration = audioProvider.currentSermon?.duration ?? Duration.zero;
    final duration = rawDuration > Duration.zero ? rawDuration : sermonDuration;
    final position = audioProvider.position;
    final durationMs = duration.inMilliseconds.toDouble();
    final positionMs = position.inMilliseconds.toDouble();
    final sliderValue = durationMs > 0
        ? (positionMs / durationMs).clamp(0.0, 1.0)
        : 0.0;

    final remainingDuration = duration > position
        ? duration - position
        : Duration.zero;

    final isLive = audioProvider.isLiveRestream;

    return Column(
      children: [
        if (isLive)
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.redAccent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.redAccent.withValues(alpha: 0.5)),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.circle, color: Colors.redAccent, size: 8),
                SizedBox(width: 6),
                Text(
                  'LIVE REBROADCAST',
                  style: TextStyle(
                    color: Colors.redAccent,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.8,
                  ),
                ),
              ],
            ),
          ),
        if (isLive)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: durationMs > 0 ? sliderValue : null,
                minHeight: 5,
                backgroundColor: isDark
                    ? AppColors.dividerDark
                    : AppColors.dividerLight,
                valueColor: const AlwaysStoppedAnimation<Color>(
                  Colors.redAccent,
                ),
              ),
            ),
          )
        else
          SliderTheme(
            data: SliderThemeData(
              trackHeight: 4.5,
              thumbShape: const RoundSliderThumbShape(
                enabledThumbRadius: 7,
                elevation: 3,
              ),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 15),
              activeTrackColor: AppColors.primaryGold,
              inactiveTrackColor: isDark
                  ? AppColors.dividerDark
                  : AppColors.dividerLight,
              thumbColor: AppColors.primaryGold,
              overlayColor: AppColors.primaryGold.withOpacity(0.18),
            ),
            child: Slider(
              value: sliderValue,
              onChanged: (value) {
                final newPosition = Duration(
                  milliseconds: (value * durationMs).toInt(),
                );
                audioProvider.seek(newPosition);
              },
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                _formatDuration(position),
                style: TextStyle(
                  color: isDark
                      ? AppColors.textSecondaryDark
                      : AppColors.textSecondaryLight,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
              InkWell(
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() {
                    _showRemainingTime = !_showRemainingTime;
                  });
                },
                borderRadius: BorderRadius.circular(4),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                  child: Text(
                    _showRemainingTime
                        ? '-${_formatDuration(remainingDuration)}'
                        : _formatDuration(duration),
                    style: TextStyle(
                      color: isDark
                          ? AppColors.textSecondaryDark
                          : AppColors.textSecondaryLight,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildControlsWithSpeed(
    bool isDark,
    AudioPlayerProvider audioProvider,
  ) {
    final isPlaying = audioProvider.isPlaying;
    final isLoading = audioProvider.isLoading;
    final hasNext = audioProvider.hasNext;
    final hasPrevious =
        audioProvider.hasPrevious || audioProvider.position.inSeconds > 3;

    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            IconButton(
              tooltip: 'Previous',
              onPressed: isLoading || !hasPrevious
                  ? null
                  : () async {
                      HapticFeedback.lightImpact();
                      await audioProvider.skipToPrevious();
                      if (mounted &&
                          audioProvider.currentSermon != null &&
                          audioProvider.currentSermon!.id != widget.sermon.id) {
                        Navigator.pushReplacement(
                          context,
                          MaterialPageRoute(
                            builder: (_) => AudioPlayerPage(
                              sermon: audioProvider.currentSermon!,
                            ),
                          ),
                        );
                      }
                    },
              icon: Icon(
                Icons.skip_previous_rounded,
                size: 34,
                color: hasPrevious
                    ? (isDark
                        ? AppColors.textPrimaryDark
                        : AppColors.textPrimaryLight)
                    : (isDark
                        ? AppColors.textSecondaryDark.withOpacity(0.4)
                        : AppColors.textSecondaryLight.withOpacity(0.4)),
              ),
            ),
            IconButton(
              tooltip: '10s Back',
              onPressed: isLoading
                  ? null
                  : () {
                      HapticFeedback.lightImpact();
                      audioProvider.seekBackward();
                    },
              icon: Icon(
                Icons.replay_10_rounded,
                size: 30,
                color: isDark
                    ? AppColors.textPrimaryDark
                    : AppColors.textPrimaryLight,
              ),
            ),
            AnimatedPlayButton(
              isPlaying: isPlaying,
              isLoading: isLoading,
              size: 68,
              onTap: () {
                HapticFeedback.mediumImpact();
                if (isPlaying) {
                  audioProvider.pause();
                } else {
                  audioProvider.play();
                }
              },
            ),
            IconButton(
              tooltip: '10s Forward',
              onPressed: isLoading
                  ? null
                  : () {
                      HapticFeedback.lightImpact();
                      audioProvider.seekForward();
                    },
              icon: Icon(
                Icons.forward_10_rounded,
                size: 30,
                color: isDark
                    ? AppColors.textPrimaryDark
                    : AppColors.textPrimaryLight,
              ),
            ),
            IconButton(
              tooltip: 'Next',
              onPressed: isLoading || !hasNext
                  ? null
                  : () async {
                      HapticFeedback.lightImpact();
                      await audioProvider.skipToNext();
                      if (mounted && audioProvider.currentSermon != null) {
                        Navigator.pushReplacement(
                          context,
                          MaterialPageRoute(
                            builder: (_) => AudioPlayerPage(
                              sermon: audioProvider.currentSermon!,
                            ),
                          ),
                        );
                      }
                    },
              icon: Icon(
                Icons.skip_next_rounded,
                size: 34,
                color: hasNext
                    ? (isDark
                        ? AppColors.textPrimaryDark
                        : AppColors.textPrimaryLight)
                    : (isDark
                        ? AppColors.textSecondaryDark.withOpacity(0.4)
                        : AppColors.textSecondaryLight.withOpacity(0.4)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        InkWell(
          onTap: () {
            HapticFeedback.lightImpact();
            _showSpeedBottomSheet(isDark, audioProvider);
          },
          borderRadius: BorderRadius.circular(20),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            decoration: BoxDecoration(
              color: isDark ? AppColors.cardDark : AppColors.surfaceLight,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: audioProvider.playbackSpeed != 1.0
                    ? AppColors.primaryGold
                    : (isDark ? AppColors.dividerDark : AppColors.dividerLight),
                width: audioProvider.playbackSpeed != 1.0 ? 1.5 : 1.0,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.speed_rounded,
                  size: 16,
                  color: AppColors.primaryGold,
                ),
                const SizedBox(width: 6),
                Text(
                  '${audioProvider.playbackSpeed}x Speed',
                  style: TextStyle(
                    color: isDark
                        ? AppColors.textPrimaryDark
                        : AppColors.textPrimaryLight,
                    fontWeight: FontWeight.w600,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  void _showSleepTimerBottomSheet(
    bool isDark,
    AudioPlayerProvider audioProvider,
  ) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) {
        final bottomPadding = MediaQuery.of(context).padding.bottom;
        final isTimerActive = audioProvider.isSleepTimerActive;
        final remaining = audioProvider.sleepTimerRemaining;

        final options = <Map<String, dynamic>>[
          {'label': '15 minutes', 'duration': const Duration(minutes: 15)},
          {'label': '30 minutes', 'duration': const Duration(minutes: 30)},
          {'label': '45 minutes', 'duration': const Duration(minutes: 45)},
          {'label': '1 hour', 'duration': const Duration(hours: 1)},
          {
            'label': 'End of sermon',
            'duration': audioProvider.duration > audioProvider.position
                ? audioProvider.duration - audioProvider.position
                : const Duration(minutes: 5),
          },
        ];

        return Container(
          padding: EdgeInsets.only(top: 16, bottom: 20 + bottomPadding),
          decoration: BoxDecoration(
            color: isDark ? AppColors.cardDark : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: isDark ? AppColors.dividerDark : AppColors.dividerLight,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
                child: Row(
                  children: [
                    Icon(
                      Icons.timer_rounded,
                      color: AppColors.primaryGold,
                      size: 22,
                    ),
                    const SizedBox(width: 10),
                    Text(
                      'Sleep Timer',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const Spacer(),
                    if (isTimerActive && remaining != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.primaryGold.withOpacity(0.15),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          '${remaining.inMinutes}m left',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppColors.primaryGold,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const Divider(height: 24),
              ...options.map((opt) {
                final Duration duration = opt['duration'] as Duration;
                final String label = opt['label'] as String;
                return ListTile(
                  leading: Icon(
                    Icons.timer_outlined,
                    color: isDark
                        ? AppColors.textSecondaryDark
                        : AppColors.textSecondaryLight,
                  ),
                  title: Text(
                    label,
                    style: const TextStyle(fontWeight: FontWeight.w500),
                  ),
                  onTap: () {
                    HapticFeedback.mediumImpact();
                    audioProvider.setSleepTimer(duration);
                    Navigator.pop(context);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('Sleep timer set for $label'),
                        behavior: SnackBarBehavior.floating,
                        duration: const Duration(seconds: 2),
                      ),
                    );
                    setState(() {});
                  },
                );
              }),
              if (isTimerActive) ...[
                const Divider(),
                ListTile(
                  leading: const Icon(
                    Icons.timer_off_outlined,
                    color: Colors.redAccent,
                  ),
                  title: const Text(
                    'Turn off timer',
                    style: TextStyle(
                      color: Colors.redAccent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onTap: () {
                    HapticFeedback.lightImpact();
                    audioProvider.cancelSleepTimer();
                    Navigator.pop(context);
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Sleep timer turned off'),
                        behavior: SnackBarBehavior.floating,
                        duration: Duration(seconds: 2),
                      ),
                    );
                    setState(() {});
                  },
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildCompactDownloadNotice(
    bool isDark,
    AudioPlayerProvider audioProvider,
  ) {
    final isDownloaded = _downloadService.isDownloaded(widget.sermon.id);
    final isDownloading = _downloadService.isDownloading(widget.sermon.id);
    final downloadProgress = _downloadService.getProgress(widget.sermon.id);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: isDark ? AppColors.cardDark : Colors.orange.shade50,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isDark ? AppColors.dividerDark : Colors.orange.shade200,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                isDownloading ? Icons.downloading : Icons.cloud_off_outlined,
                size: 18,
                color: isDownloading
                    ? AppColors.primaryGold
                    : (isDark
                          ? AppColors.textSecondaryDark
                          : Colors.orange.shade700),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isDownloading
                      ? 'Downloading... ${(downloadProgress * 100).toInt()}%'
                      : 'Streaming issue',
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark
                        ? AppColors.textSecondaryDark
                        : Colors.orange.shade900,
                  ),
                ),
              ),
              if (!isDownloading)
                TextButton(
                  onPressed: () {
                    if (isDownloaded) {
                      _downloadService.deleteDownload(widget.sermon.id);
                    }
                    _showDownloadProgressDialog(context, isDark);
                  },
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    isDownloaded ? 'Retry' : 'Download',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.primaryGold,
                    ),
                  ),
                ),
              IconButton(
                onPressed: () => audioProvider.clearError(),
                icon: const Icon(Icons.close, size: 16),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
                color: isDark
                    ? AppColors.textSecondaryDark
                    : Colors.orange.shade700,
              ),
            ],
          ),
          // Progress bar when downloading
          if (isDownloading) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: downloadProgress,
                minHeight: 4,
                backgroundColor: isDark
                    ? AppColors.dividerDark
                    : Colors.orange.shade100,
                valueColor: AlwaysStoppedAnimation<Color>(
                  AppColors.primaryGold,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _formatDuration(Duration duration) {
    final hours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');

    if (hours > 0) {
      return '$hours:$minutes:$seconds';
    }
    return '$minutes:$seconds';
  }

  void _showActionsBottomSheet(BuildContext context, bool isDark) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) => StatefulBuilder(
        builder: (context, setModalState) {
          final isFavorite = _favoritesService.isFavorite(widget.sermon.id);
          final isDownloaded = _downloadService.isDownloaded(widget.sermon.id);
          final isDownloading = _downloadService.isDownloading(
            widget.sermon.id,
          );
          final downloadProgress = _downloadService.getProgress(
            widget.sermon.id,
          );
          final audioProvider = ref.read(audioPlayerChangeNotifierProvider);

          final bottomPadding = MediaQuery.of(context).padding.bottom;

          return Container(
            padding: EdgeInsets.only(top: 16, bottom: 24 + bottomPadding),
            decoration: BoxDecoration(
              color: isDark ? AppColors.cardDark : Colors.white,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(24),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: isDark
                        ? AppColors.dividerDark
                        : AppColors.dividerLight,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: Text(
                    '${_formatDate(widget.sermon.date)} - ${widget.sermon.title}',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const Divider(),
                // Favorite
                ListTile(
                  leading: Icon(
                    isFavorite ? Icons.favorite : Icons.favorite_border,
                    color: isFavorite ? Colors.red : null,
                  ),
                  title: Text(
                    isFavorite ? 'Remove from Favorites' : 'Add to Favorites',
                  ),
                  onTap: () async {
                    if (!ref.read(authChangeNotifierProvider).isAuthenticated) {
                      Navigator.pop(context);
                      AuthRequiredSheet.show(
                        context,
                        title: 'Sign In to Save Favorites',
                        message:
                            'Create a free account or sign in to save your favorite messages and access them anywhere.',
                        featureIcon: Icons.favorite_rounded,
                      );
                      return;
                    }
                    await _favoritesService.toggleFavorite(widget.sermon);
                    // Track favorite action to backend
                    _trackMessageStat('favorite', !isFavorite);
                    setModalState(() {});
                    setState(() {});
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            isFavorite
                                ? 'Removed from favorites'
                                : 'Added to favorites',
                          ),
                          duration: const Duration(seconds: 2),
                        ),
                      );
                    }
                  },
                ),
                // Playlist
                ListTile(
                  leading: const Icon(Icons.playlist_add),
                  title: const Text('Add to Playlist'),
                  onTap: () {
                    Navigator.pop(context);
                    if (!ref.read(authChangeNotifierProvider).isAuthenticated) {
                      AuthRequiredSheet.show(
                        context,
                        title: 'Sign In for Playlists',
                        message:
                            'Sign in to create, edit, and organize custom message playlists.',
                        featureIcon: Icons.playlist_add_rounded,
                      );
                      return;
                    }
                    _showPlaylistBottomSheet(context, isDark);
                  },
                ),
                // Download
                ListTile(
                  leading: Icon(
                    isDownloaded
                        ? Icons.download_done
                        : (isDownloading ? Icons.downloading : Icons.download),
                    color: isDownloaded ? Colors.green : null,
                  ),
                  title: Text(
                    isDownloaded
                        ? 'Downloaded'
                        : (isDownloading
                              ? 'Downloading ${(downloadProgress * 100).toInt()}%'
                              : 'Download for Offline'),
                  ),
                  subtitle: isDownloaded ? const Text('Tap to delete') : null,
                  onTap: isDownloading
                      ? null
                      : () {
                          Navigator.pop(context);
                          if (!ref.read(authChangeNotifierProvider).isAuthenticated) {
                            AuthRequiredSheet.show(
                              context,
                              title: 'Sign In to Download',
                              message:
                                  'Sign in to download messages for offline listening without an internet connection.',
                              featureIcon: Icons.download_rounded,
                            );
                            return;
                          }
                          if (isDownloaded) {
                            _showDeleteDownloadDialog(context, isDark);
                          } else {
                            _showDownloadProgressDialog(context, isDark);
                          }
                        },
                ),
                // Sleep Timer
                ListTile(
                  leading: Icon(
                    Icons.timer_outlined,
                    color: audioProvider.isSleepTimerActive ? AppColors.primaryGold : null,
                  ),
                  title: Text(
                    audioProvider.isSleepTimerActive
                        ? 'Sleep Timer (${audioProvider.sleepTimerRemaining != null && audioProvider.sleepTimerRemaining!.inMinutes > 0 ? "${audioProvider.sleepTimerRemaining!.inMinutes}m left" : "<1m left"})'
                        : 'Timer',
                  ),
                  onTap: () {
                    Navigator.pop(context);
                    _showSleepTimerBottomSheet(isDark, audioProvider);
                  },
                ),
                // Discuss in Community
                ListTile(
                  leading: const Icon(Icons.forum_outlined, color: AppColors.primaryGold),
                  title: const Text('Discuss in Community'),
                  onTap: () {
                    Navigator.pop(context);
                    _discussInCommunity();
                  },
                ),
                // Cut & Share Clip
                ListTile(
                  leading: const Icon(Icons.content_cut_rounded),
                  title: const Text('Cut & Share Audio Clip'),
                  onTap: () {
                    Navigator.pop(context);
                    _showCutAndShareSheet(
                      Theme.of(context).brightness == Brightness.dark,
                      ref.read(audioPlayerChangeNotifierProvider),
                    );
                  },
                ),
                // Share
                ListTile(
                  leading: const Icon(Icons.share),
                  title: const Text('Share'),
                  onTap: () {
                    Navigator.pop(context);
                    _shareSermon();
                  },
                ),
                SizedBox(height: 8 + bottomPadding),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _trackMessageStat(String action, bool added) async {
    try {
      await _dataService.trackMessageStat(
        messageId: widget.sermon.id,
        action: action,
        added: added,
      );
    } catch (e) {
      debugPrint('Failed to track message stat: $e');
    }
  }

  void _discussInCommunity() {
    final sermon = widget.sermon;
    ShareToCommunitySheet.show(
      context,
      resourceType: 'audio',
      resourceId: int.tryParse(sermon.id),
      resourceTitle: sermon.title,
      fallbackUrl: 'https://tcgc.thecitygatechurch.org/app/message/${sermon.id}/',
    );
  }

  void _shareSermon() {
    final sermon = widget.sermon;
    final shareUrl = 'https://tcgc.thecitygatechurch.org/app/message/${sermon.id}/';
    final formattedTitle = '${_formatDate(sermon.date)} - ${sermon.title}';
    final shareText =
        '''🎧 "$formattedTitle"

${sermon.description}

Listen now: $shareUrl''';
    Share.share(shareText, subject: formattedTitle);
    // Track share action to backend
    _trackMessageStat('share', true);
  }

  void _showCutAndShareSheet(bool isDark, AudioPlayerProvider audioProvider) {
    final sermon = widget.sermon;
    final rawTotal = audioProvider.duration.inSeconds > 0
        ? audioProvider.duration.inSeconds
        : sermon.duration.inSeconds;
    if (rawTotal <= 5) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Audio duration is still loading. Please try again in a moment.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final totalSec = rawTotal.toDouble();
    final currentPos = audioProvider.position.inSeconds.toDouble().clamp(0.0, totalSec);
    double startSec = (currentPos - 15).clamp(0.0, (totalSec - 10).clamp(0.0, totalSec));
    double endSec = (startSec + 30).clamp(startSec + 5, totalSec);
    if (endSec - startSec > 120) {
      endSec = startSec + 120;
    }

    bool isCutting = false;
    bool isPreviewing = false;
    String? clipError;

    String fmtSec(int sec) {
      final h = sec ~/ 3600;
      final m = (sec % 3600) ~/ 60;
      final s = sec % 60;
      if (h > 0) {
        return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
      }
      return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: isDark ? AppColors.cardDark : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetCtx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final clipLen = (endSec - startSec).round();

          void setPreset(int seconds) {
            setSheetState(() {
              final targetLen = seconds.toDouble().clamp(5.0, 120.0);
              endSec = (startSec + targetLen).clamp(startSec + 5, totalSec);
              if (endSec - startSec < targetLen && startSec > 0) {
                startSec = (endSec - targetLen).clamp(0.0, totalSec - 5);
              }
            });
          }

          return SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                14,
                20,
                20 + MediaQuery.of(ctx).viewInsets.bottom,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.grey.withOpacity(0.35),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppColors.primaryGold.withOpacity(0.15),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(
                          Icons.content_cut_rounded,
                          color: AppColors.primaryGold,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Cut & Share Audio Clip',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.bold,
                                color: isDark ? Colors.white : Colors.black87,
                              ),
                            ),
                            Text(
                              sermon.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: isDark ? Colors.white60 : Colors.black54,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: AppColors.primaryGold.withOpacity(0.15),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          '${fmtSec(clipLen)} / 2:00 max',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.primaryGold,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Start: ${fmtSec(startSec.round())}',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                      Text(
                        'End: ${fmtSec(endSec.round())}',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                    ],
                  ),
                  RangeSlider(
                    values: RangeValues(startSec, endSec),
                    min: 0,
                    max: totalSec,
                    activeColor: AppColors.primaryGold,
                    inactiveColor: AppColors.primaryGold.withOpacity(0.2),
                    onChanged: isCutting
                        ? null
                        : (values) {
                            setSheetState(() {
                              var s = values.start;
                              var e = values.end;
                              if (e - s < 5) {
                                if (s != startSec) {
                                  s = (e - 5).clamp(0.0, totalSec - 5);
                                } else {
                                  e = (s + 5).clamp(5.0, totalSec);
                                }
                              }
                              if (e - s > 120) {
                                if (s != startSec) {
                                  e = s + 120;
                                } else {
                                  s = e - 120;
                                }
                              }
                              startSec = s;
                              endSec = e;
                            });
                          },
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          OutlinedButton(
                            onPressed: isCutting
                                ? null
                                : () => setSheetState(() {
                                      startSec = (startSec - 5).clamp(0.0, endSec - 5);
                                    }),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(44, 32),
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                            ),
                            child: const Text('-5s', style: TextStyle(fontSize: 12)),
                          ),
                          const SizedBox(width: 6),
                          OutlinedButton(
                            onPressed: isCutting
                                ? null
                                : () => setSheetState(() {
                                      startSec = (startSec + 5).clamp(0.0, endSec - 5);
                                    }),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(44, 32),
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                            ),
                            child: const Text('+5s', style: TextStyle(fontSize: 12)),
                          ),
                        ],
                      ),
                      Row(
                        children: [
                          OutlinedButton(
                            onPressed: isCutting
                                ? null
                                : () => setSheetState(() {
                                      endSec = (endSec - 5).clamp(startSec + 5, totalSec);
                                    }),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(44, 32),
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                            ),
                            child: const Text('-5s', style: TextStyle(fontSize: 12)),
                          ),
                          const SizedBox(width: 6),
                          OutlinedButton(
                            onPressed: isCutting
                                ? null
                                : () => setSheetState(() {
                                      endSec = (endSec + 5)
                                          .clamp(startSec + 5, (startSec + 120).clamp(0.0, totalSec));
                                    }),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(44, 32),
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                            ),
                            child: const Text('+5s', style: TextStyle(fontSize: 12)),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    children: [15, 30, 60, 90].map((sec) {
                      final selected = (clipLen - sec).abs() <= 1;
                      return ChoiceChip(
                        label: Text('${sec}s'),
                        selected: selected,
                        selectedColor: AppColors.primaryGold.withOpacity(0.25),
                        onSelected: isCutting ? null : (_) => setPreset(sec),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 18),
                  if (clipError != null) ...[
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                      decoration: BoxDecoration(
                        color: Colors.red.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.red.withValues(alpha: 0.4)),
                      ),
                      child: Text(
                        clipError!,
                        style: const TextStyle(
                          color: Colors.red,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: isCutting
                              ? null
                              : () async {
                                  if (isPreviewing) {
                                    await audioProvider.pause();
                                    setSheetState(() => isPreviewing = false);
                                  } else {
                                    setSheetState(() => isPreviewing = true);
                                    await audioProvider.seek(
                                      Duration(seconds: startSec.round()),
                                    );
                                    await audioProvider.play();
                                  }
                                },
                          icon: Icon(
                            isPreviewing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                          ),
                          label: Text(isPreviewing ? 'Pause' : 'Preview'),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 2,
                        child: ElevatedButton.icon(
                          onPressed: isCutting
                              ? null
                              : () async {
                                  setSheetState(() {
                                    isCutting = true;
                                    clipError = null;
                                  });
                                  final startDur = Duration(seconds: startSec.round());
                                  final endDur = Duration(seconds: endSec.round());
                                  final result = await AudioClipService().createClip(
                                    sermon: sermon,
                                    start: startDur,
                                    end: endDur,
                                    totalDuration: Duration(seconds: totalSec.round()),
                                  );
                                  if (!ctx.mounted) return;
                                  setSheetState(() => isCutting = false);
                                  final clipFile = result.file;
                                  if (clipFile == null) {
                                    setSheetState(() {
                                      clipError = result.error ??
                                          'Could not cut this audio clip. Please try again.';
                                    });
                                    return;
                                  }
                                  Navigator.pop(ctx);
                                  final shareUrl =
                                      'https://tcgc.thecitygatechurch.org/app/message/${sermon.id}/';
                                  final caption =
                                      '🎧 "${sermon.title}" (${fmtSec(startSec.round())} - ${fmtSec(endSec.round())})\n\nListen to the full message: $shareUrl';
                                  await Share.shareXFiles(
                                    [XFile(clipFile.path, mimeType: 'audio/mpeg')],
                                    text: caption,
                                    subject: sermon.title,
                                  );
                                  _trackMessageStat('share', true);
                                },
                          icon: isCutting
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.black,
                                  ),
                                )
                              : const Icon(Icons.share_rounded),
                          label: Text(isCutting ? 'Cutting...' : 'Cut & Share'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.primaryGold,
                            foregroundColor: Colors.black,
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                            textStyle: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _showDeleteDownloadDialog(BuildContext context, bool isDark) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Download?'),
        content: const Text(
          'This will remove the downloaded file from your device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () async {
              await _downloadService.deleteDownload(widget.sermon.id);
              if (mounted) {
                Navigator.pop(context);
                setState(() {});
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Download deleted')),
                );
              }
            },
            child: const Text('Delete', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }

  void _showDownloadProgressDialog(BuildContext context, bool isDark) {
    if (!ref.read(authChangeNotifierProvider).isAuthenticated) {
      AuthRequiredSheet.show(
        context,
        title: 'Sign In to Download',
        message:
            'Sign in to download messages for offline listening without an internet connection.',
        featureIcon: Icons.download_rounded,
      );
      return;
    }

    // Start the download
    _downloadService.downloadSermon(widget.sermon);

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return ListenableBuilder(
              listenable: _downloadService,
              builder: (context, child) {
                final progress = _downloadService.getProgress(widget.sermon.id);
                final isDownloading = _downloadService.isDownloading(
                  widget.sermon.id,
                );
                final isDownloaded = _downloadService.isDownloaded(
                  widget.sermon.id,
                );
                final progressPercent = (progress * 100).toInt();

                // Auto close when done
                if (isDownloaded && !isDownloading) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (Navigator.canPop(dialogContext)) {
                      Navigator.pop(dialogContext);
                    }
                    if (mounted) {
                      setState(() {});
                      ScaffoldMessenger.of(this.context).showSnackBar(
                        SnackBar(
                          content: const Row(
                            children: [
                              Icon(Icons.check_circle, color: Colors.white),
                              SizedBox(width: 12),
                              Expanded(child: Text('Download complete!')),
                            ],
                          ),
                          backgroundColor: Colors.green,
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                    }
                  });
                }

                return AlertDialog(
                  backgroundColor: isDark ? AppColors.cardDark : Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                  ),
                  content: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(height: 8),
                      // Circular progress indicator with percentage
                      SizedBox(
                        width: 120,
                        height: 120,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            SizedBox(
                              width: 100,
                              height: 100,
                              child: CircularProgressIndicator(
                                value: progress,
                                strokeWidth: 8,
                                backgroundColor: isDark
                                    ? AppColors.dividerDark
                                    : AppColors.dividerLight,
                                valueColor: AlwaysStoppedAnimation<Color>(
                                  isDownloaded
                                      ? Colors.green
                                      : AppColors.primaryGold,
                                ),
                              ),
                            ),
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  isDownloaded
                                      ? Icons.check_circle
                                      : Icons.downloading,
                                  size: 32,
                                  color: isDownloaded
                                      ? Colors.green
                                      : AppColors.primaryGold,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '$progressPercent%',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                    color: isDownloaded
                                        ? Colors.green
                                        : AppColors.primaryGold,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),
                      // Title
                      Text(
                        isDownloaded ? 'Download Complete!' : 'Downloading...',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 8),
                      // Sermon title
                      Text(
                        '${_formatDate(widget.sermon.date)} - ${widget.sermon.title}',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: isDark
                              ? AppColors.textSecondaryDark
                              : AppColors.textSecondaryLight,
                        ),
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 16),
                      // Linear progress bar
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 8,
                          backgroundColor: isDark
                              ? AppColors.dividerDark
                              : AppColors.dividerLight,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            isDownloaded ? Colors.green : AppColors.primaryGold,
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      // Status text
                      Text(
                        isDownloaded
                            ? 'Available for offline playback'
                            : 'Please wait while downloading...',
                        style: TextStyle(
                          fontSize: 12,
                          color: isDark
                              ? AppColors.textSecondaryDark
                              : AppColors.textSecondaryLight,
                        ),
                      ),
                    ],
                  ),
                  actions: isDownloading
                      ? null
                      : [
                          Center(
                            child: ElevatedButton(
                              onPressed: () {
                                Navigator.pop(dialogContext);
                                if (mounted) setState(() {});
                              },
                              style: ElevatedButton.styleFrom(
                                backgroundColor: isDownloaded
                                    ? Colors.green
                                    : AppColors.primaryGold,
                                foregroundColor: Colors.white,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 32,
                                  vertical: 12,
                                ),
                              ),
                              child: Text(isDownloaded ? 'Done' : 'Close'),
                            ),
                          ),
                        ],
                );
              },
            );
          },
        );
      },
    );
  }

  void _showPlaylistBottomSheet(BuildContext context, bool isDark) {
    if (!ref.read(authChangeNotifierProvider).isAuthenticated) {
      AuthRequiredSheet.show(
        context,
        title: 'Sign In for Playlists',
        message:
            'Sign in to create, edit, and organize custom message playlists.',
        featureIcon: Icons.playlist_add_rounded,
      );
      return;
    }

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setModalState) => Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: isDark ? AppColors.cardDark : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 24),
                  decoration: BoxDecoration(
                    color: isDark
                        ? AppColors.dividerDark
                        : AppColors.dividerLight,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Add to Playlist',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () => _showCreatePlaylistDialog(
                      context,
                      isDark,
                      setModalState,
                    ),
                    icon: const Icon(Icons.add),
                    label: const Text('New'),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (_playlistService.playlists.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 32),
                  child: Center(
                    child: Column(
                      children: [
                        Icon(
                          Icons.playlist_play,
                          size: 48,
                          color: isDark
                              ? AppColors.textSecondaryDark
                              : AppColors.textSecondaryLight,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'No playlists yet',
                          style: TextStyle(
                            color: isDark
                                ? AppColors.textSecondaryDark
                                : AppColors.textSecondaryLight,
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextButton(
                          onPressed: () => _showCreatePlaylistDialog(
                            context,
                            isDark,
                            setModalState,
                          ),
                          child: const Text('Create your first playlist'),
                        ),
                      ],
                    ),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(context).size.height * 0.4,
                  ),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: _playlistService.playlists.length,
                    itemBuilder: (context, index) {
                      final playlist = _playlistService.playlists[index];
                      final isInPlaylist = _playlistService.isInPlaylist(
                        playlist.id,
                        widget.sermon.id,
                      );
                      return ListTile(
                        leading: Icon(
                          isInPlaylist
                              ? Icons.playlist_add_check
                              : Icons.playlist_play,
                          color: isInPlaylist ? AppColors.primaryGold : null,
                        ),
                        title: Text(playlist.name),
                        subtitle: Text('${playlist.count} songs'),
                        trailing: isInPlaylist
                            ? const Icon(Icons.check, color: Colors.green)
                            : null,
                        onTap: () async {
                          if (isInPlaylist) {
                            await _playlistService.removeFromPlaylist(
                              playlist.id,
                              widget.sermon.id,
                            );
                          } else {
                            await _playlistService.addToPlaylist(
                              playlist.id,
                              widget.sermon,
                            );
                          }
                          setModalState(() {});
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  isInPlaylist
                                      ? 'Removed from ${playlist.name}'
                                      : 'Added to ${playlist.name}',
                                ),
                              ),
                            );
                          }
                        },
                      );
                    },
                  ),
                ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }

  void _showCreatePlaylistDialog(
    BuildContext context,
    bool isDark,
    StateSetter setModalState,
  ) {
    final controller = TextEditingController();
    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Create Playlist'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'Playlist name',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () async {
              final name = controller.text.trim();
              if (name.isNotEmpty) {
                final playlist = await _playlistService.createPlaylist(name);
                await _playlistService.addToPlaylist(
                  playlist.id,
                  widget.sermon,
                );
                if (mounted) {
                  Navigator.pop(dialogContext);
                  setModalState(() {});
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(SnackBar(content: Text('Added to "$name"')));
                }
              }
            },
            child: const Text('Create & Add'),
          ),
        ],
      ),
    );
  }

}

