import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:cached_network_image/cached_network_image.dart';
import '../../../core/constants/api_constants.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/responsive.dart';
import '../../../core/utils/image_cache_manager.dart';
import '../../../main.dart';
import '../../../data/services/data_service.dart';
import '../../../data/services/interests_service.dart';
import '../../../domain/entities/sermon.dart';
import '../../../domain/entities/beginner_category.dart';
import '../../../data/services/played_audio_service.dart';

import '../../widgets/resume_playback_sheet.dart';
import '../audio/audio_list_page.dart';
import '../audio/word_quiz_page.dart';
import '../profile/profile_page.dart';
import '../notifications/notifications_page.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../ask_wing_ai/ask_wing_ai_chat_page.dart';
import '../../bloc/ask_wing_ai/ask_wing_ai_cubit.dart';
import '../../widgets/ask_wing_ai/ai_consent_dialog.dart';
import '../../../data/services/church_announcement_service.dart';
import '../../widgets/church_announcement_dialog.dart';
import '../../widgets/home_flyer_modal.dart';
import '../../widgets/auth_required_sheet.dart';
import '../auth/auth_flow_page.dart';
import '../../../data/services/restream_service.dart';
import '../audio/audio_player_page.dart';
import '../support/complaint_page.dart';
import '../support/testimony_page.dart';
import '../../../data/services/picnic_service.dart';
import '../../widgets/picnic_welcome_modal.dart';
import '../picnic/picnic_arena_page.dart';

class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  final DataService _dataService = DataService();
  final InterestsService _interestsService = InterestsService();
  static bool _hasShownHomeModalThisSession = false;
  static bool _hasShownPicnicModalThisSession = false;

  String _formatDateClean(DateTime date) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    final monthName = months[date.month - 1];
    return '${date.day} $monthName ${date.year}';
  }

  String _formatDuration(Duration duration) {
    if (duration.inSeconds <= 0) return '45:00';
    final hours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60);
    final seconds = duration.inSeconds.remainder(60);
    if (hours > 0) {
      return '$hours:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
    }
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }


  // Persistent in-memory cache for instant display across tab switches / navigation
  static List<Sermon> _staticSermons = [];
  static List<BeginnerCategory> _staticBeginnerCategories = [];
  static List<Sermon> _staticRecommendedSermons = [];
  static List<Sermon> _staticTrendingSermons = [];
  static List<Sermon> _staticCitygateSongs = [];
  static List<Sermon> _staticRecentlyPlayedSermons = [];
  static AudioRestreamInfo? _staticActiveRestream;
  static bool _staticIsMixlrLive = false;
  static String? _staticMixlrTitle;
  static String? _staticLiveStreamUrl;
  static String? _staticLiveSource;
  static int _staticLiveListeners = 0;
  static String? _staticLiveThumbnailUrl;
  static int _staticLiveOffsetSeconds = 0;
  static bool _staticLiveIsLooping = false;
  static List<String> _staticLivePlaylistUrls = const [];
  static int _staticLivePlaylistIndex = 0;

  List<Sermon> _sermons = [];
  List<BeginnerCategory> _beginnerCategories = [];
  List<Sermon> _recommendedSermons = [];
  List<Sermon> _trendingSermons = [];
  List<Sermon> _citygateSongs = [];
  List<Sermon> _recentlyPlayedSermons = [];
  AudioRestreamInfo? _activeRestream;
  bool _isMixlrLive = false;
  String? _mixlrTitle;
  String? _liveStreamUrl;
  String? _liveSource;
  int _liveListenerCount = 0;
  String? _liveThumbnailUrl;
  int _liveOffsetSeconds = 0;
  bool _liveIsLooping = false;
  List<String> _livePlaylistUrls = _staticLivePlaylistUrls;
  int _livePlaylistIndex = _staticLivePlaylistIndex;
  Timer? _liveStatusTimer;
  bool _isLoading = true;
  bool _isFabMenuOpen = true;
  late final ScrollController _homeScrollController;
  bool _isScrolledPastHeader = false;

  @override
  void initState() {
    super.initState();
    _activeRestream = _staticActiveRestream;
    _isMixlrLive = _staticIsMixlrLive;
    _mixlrTitle = _staticMixlrTitle;
    _liveStreamUrl = _staticLiveStreamUrl;
    _liveSource = _staticLiveSource;
    _liveListenerCount = _staticLiveListeners;
    _liveThumbnailUrl = _staticLiveThumbnailUrl;
    _liveOffsetSeconds = _staticLiveOffsetSeconds;
    _liveIsLooping = _staticLiveIsLooping;
    // 1. Immediately show cached data from memory if previously loaded (instant 0ms)
    if (_staticSermons.isNotEmpty) {
      _sermons = _staticSermons;
      _beginnerCategories = _staticBeginnerCategories;
      _recommendedSermons = _staticRecommendedSermons;
      _trendingSermons = _staticTrendingSermons;
      _citygateSongs = _staticCitygateSongs;
      _recentlyPlayedSermons = _staticRecentlyPlayedSermons;
      _isLoading = false;
    }

    _homeScrollController = ScrollController();
    _homeScrollController.addListener(_onHomeScroll);
    _loadActiveRestream();
    _loadMixlrLiveStatus();
    _liveStatusTimer = Timer.periodic(const Duration(seconds: 45), (_) {
      if (mounted) _loadMixlrLiveStatus();
    });
    // Load data after first frame
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _initServices();
      _loadData();
      await _checkChurchAnnouncement();
      await _checkHomeFlyerModal();
      await _checkPicnicStatusAndModal();
    });
  }

  Future<void> _initServices() async {
    await _interestsService.initialize();
    await PlayedAudioService.instance.initialize();
  }



  Future<void> _checkChurchAnnouncement() async {

    try {

      await Future.delayed(const Duration(milliseconds: 800));

      if (!mounted) return;



      final announcement =

          await ChurchAnnouncementService().getLatestAnnouncement();

      if (announcement != null && mounted) {

        await ChurchAnnouncementDialog.show(context, announcement);

      }

    } catch (e) {

      debugPrint('Error checking church announcement: ');

    }

  }

  Future<void> _checkHomeFlyerModal() async {
    if (_hasShownHomeModalThisSession) return;
    try {
      final resp = await http
          .get(Uri.parse('${ApiConstants.baseUrl}/home-modal/'))
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200 || !mounted) return;
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      if (data['enabled'] != true) return;
      final rawSlides = data['slides'];
      if (rawSlides is! List || rawSlides.isEmpty) return;
      final slides = rawSlides
          .whereType<Map<String, dynamic>>()
          .map(HomeFlyerSlide.fromJson)
          .where((s) => s.imageUrl.isNotEmpty)
          .toList();
      if (slides.isEmpty || !mounted) return;
      _hasShownHomeModalThisSession = true;
      await HomeFlyerModal.show(context, slides);
    } catch (e) {
      debugPrint('Error checking home flyer modal: $e');
    }
  }

  Future<void> _checkPicnicStatusAndModal() async {
    try {
      final picnic = PicnicService();
      await picnic.fetchStatus(silent: true);
      if (!mounted || !picnic.isEnabled) return;
      if (picnic.modalEnabled && !_hasShownPicnicModalThisSession) {
        _hasShownPicnicModalThisSession = true;
        await PicnicWelcomeModal.show(context);
      }
    } catch (e) {
      debugPrint('Error checking picnic modal: $e');
    }
  }



  Future<void> _loadActiveRestream() async {
    final result = await RestreamService().fetchActiveRestreamResult();
    if (!result.requestSucceeded) return;
    _staticActiveRestream = result.info;
    if (mounted) {
      setState(() {
        _activeRestream = result.info;
      });
    }
  }

  Future<void> _loadMixlrLiveStatus() async {
    try {
      // Check backend /api/livestream/status/ first (supports Self-Hosted Icecast2 + Mixlr)
      final backendResp = await http
          .get(Uri.parse('${ApiConstants.baseUrl}/livestream/status/'))
          .timeout(const Duration(seconds: 6));
      if (backendResp.statusCode == 200) {
        final data = jsonDecode(backendResp.body) as Map<String, dynamic>;
        final isLive = data['is_live'] == true;
        final rawTitle = data['title']?.toString().trim();
        final title = (rawTitle != null && rawTitle.isNotEmpty) ? rawTitle : null;
        final streamUrl = data['stream_url']?.toString().trim();
        final source = data['source']?.toString().trim();
        final listeners = (data['listener_count'] as num?)?.toInt() ?? 0;
        final thumbUrl = data['thumbnail_url']?.toString().trim();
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

        _staticIsMixlrLive = isLive;
        _staticMixlrTitle = title;
        _staticLiveStreamUrl = streamUrl;
        _staticLiveSource = source;
        _staticLiveListeners = listeners;
        _staticLiveThumbnailUrl = (thumbUrl != null && thumbUrl.isNotEmpty) ? thumbUrl : null;
        _staticLiveOffsetSeconds = offsetSec;
        _staticLiveIsLooping = isLooping;
        _staticLivePlaylistUrls = playlistUrls;
        _staticLivePlaylistIndex = playlistIdx;
        if (mounted) {
          setState(() {
            _isMixlrLive = isLive;
            _mixlrTitle = title;
            _liveStreamUrl = streamUrl;
            _liveSource = source;
            _liveListenerCount = listeners;
            _liveThumbnailUrl = _staticLiveThumbnailUrl;
            _liveOffsetSeconds = offsetSec;
            _liveIsLooping = isLooping;
            _livePlaylistUrls = playlistUrls;
            _livePlaylistIndex = playlistIdx;
          });
        }
        return;
      }
    } catch (e) {
      debugPrint('Backend livestream status check error: $e');
    }

    try {
      final resp = await http
          .get(Uri.parse('https://api.mixlr.com/users/dcitygatechurch'))
          .timeout(const Duration(seconds: 6));
      if (resp.statusCode != 200) return;
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final isLive = data['is_live'] == true;
      String? title;
      if (isLive) {
        final bcastIds = data['broadcast_ids'];
        if (bcastIds is List && bcastIds.isNotEmpty) {
          try {
            final bResp = await http
                .get(Uri.parse('https://api.mixlr.com/broadcasts/${bcastIds.first}'))
                .timeout(const Duration(seconds: 5));
            if (bResp.statusCode == 200) {
              final bData = jsonDecode(bResp.body) as Map<String, dynamic>;
              final rawTitle = bData['title']?.toString().trim();
              if (rawTitle != null && rawTitle.isNotEmpty) {
                title = rawTitle;
              }
            }
          } catch (_) {}
        }
      }
      _staticIsMixlrLive = isLive;
      _staticMixlrTitle = title;
      _staticLiveSource = 'mixlr';
      if (mounted) {
        setState(() {
          _isMixlrLive = isLive;
          _mixlrTitle = title;
          _liveSource = 'mixlr';
        });
      }
    } catch (e) {
      debugPrint('Mixlr live status check error: $e');
    }
  }

  Future<void> _loadData({bool forceRefresh = false}) async {
    _loadActiveRestream();
    _loadMixlrLiveStatus();
    _liveStatusTimer = Timer.periodic(const Duration(seconds: 45), (_) {
      if (mounted) _loadMixlrLiveStatus();
    });
    if (!mounted) return;
    // Only show full loading spinner if we have NO cached data at all
    if (_sermons.isEmpty && _staticSermons.isEmpty) {
      setState(() => _isLoading = true);
    }

    try {
      // Get user permissions for filtering
      final authProvider = ref.read(authChangeNotifierProvider);
      final user = authProvider.user;
      final isServiceTeamMember = user?.isServiceTeamMember ?? false;
      final isGeneralMarried = user?.isGeneralMarried ?? false;
      final isInHouseMarried = user?.isInHouseMarried ?? false;

      // Filter function to avoid code duplication
      bool canAccessSermon(Sermon sermon) {
        if (sermon.isServiceTeamOnly && !isServiceTeamMember) return false;
        if (sermon.isGeneralMarriedOnly && !isGeneralMarried) return false;
        if (sermon.isInHouseMarriedOnly && !isInHouseMarried) return false;
        return true;
      }

      // Load sermons and beginner categories in parallel
      final results = await Future.wait([
        _dataService.getMessages(forceRefresh: forceRefresh),
        _dataService.getBeginnerCategories(forceRefresh: forceRefresh),
      ]);
      final allSermons = results[0] as List<Sermon>;
      final sermons = allSermons.where(canAccessSermon).toList();
      final beginnerCats = results[1] as List<BeginnerCategory>;

      // If no custom beginner categories are returned from API, automatically group existing sermons into categories
      List<BeginnerCategory> resolvedCategories = beginnerCats;
      if (resolvedCategories.isEmpty && sermons.isNotEmpty) {
        final Map<String, List<Sermon>> grouped = {};
        for (final s in sermons) {
          final catName = s.categoryName.isNotEmpty ? s.categoryName : 'Spiritual Growth';
          grouped.putIfAbsent(catName, () => []).add(s);
        }
        resolvedCategories = grouped.entries.map((e) {
          return BeginnerCategory(
            id: e.value.first.category.isNotEmpty ? e.value.first.category : e.key,
            name: e.key,
            description: 'Foundational teachings on ${e.key}',
            imageUrl: e.value.first.imageUrl,
            sermonCount: e.value.length,
            sermons: e.value,
          );
        }).toList();
      }

      if (mounted) {
        setState(() {
          _sermons = sermons;
          _beginnerCategories = resolvedCategories;
          _isLoading = false; // Show content immediately from database
        });
        _staticSermons = sermons;
        _staticBeginnerCategories = resolvedCategories;
        for (final cat in resolvedCategories.take(8)) {
          final imgUrl = cat.imageUrl ??
              (cat.sermons.isNotEmpty ? cat.sermons.first.imageUrl : null);
          if (imgUrl != null && imgUrl.startsWith('http')) {
            precacheImage(
              CachedNetworkImageProvider(
                imgUrl,
                cacheManager: CustomImageCacheManager.instance,
              ),
              context,
            );
          }
        }
      }

      // Load events, recommended, trending, songs and recently played in parallel (offline-first)
      _loadRecommendedAsync(forceRefresh, canAccessSermon);
      _loadTrendingAsync(forceRefresh, canAccessSermon);
      _loadCitygateSongsAsync(forceRefresh, canAccessSermon);
      _loadRecentlyPlayedAsync(canAccessSermon);

      // Automatically refresh latest messages and data from server in background on app launch
      // so user does not need to swipe down to see the latest messages!
      if (!forceRefresh) {
        _refreshHomeDataInBackground();
      }
    } catch (e) {
      debugPrint('Error loading home data: $e');
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  /// Automatically fetches latest messages and content from server in the background
  /// without blocking UI or requiring user to swipe down.
  Future<void> _refreshHomeDataInBackground() async {
    try {
      final authProvider = ref.read(authChangeNotifierProvider);
      final user = authProvider.user;
      final isServiceTeamMember = user?.isServiceTeamMember ?? false;
      final isGeneralMarried = user?.isGeneralMarried ?? false;
      final isInHouseMarried = user?.isInHouseMarried ?? false;

      bool canAccessSermon(Sermon sermon) {
        if (sermon.isServiceTeamOnly && !isServiceTeamMember) return false;
        if (sermon.isGeneralMarriedOnly && !isGeneralMarried) return false;
        if (sermon.isInHouseMarriedOnly && !isInHouseMarried) return false;
        return true;
      }

      // 1. Fetch fresh messages and beginner categories from server in parallel
      final freshResults = await Future.wait([
        _dataService.getMessages(forceRefresh: true),
        _dataService.getBeginnerCategories(forceRefresh: true),
      ]);
      final freshSermonsRaw = freshResults[0] as List<Sermon>;
      final freshBeginnerCats = freshResults[1] as List<BeginnerCategory>;

      // Also refresh categories and transcripts in background so newest items are ready immediately
      unawaited(_dataService.getMessageCategories(forceRefresh: true));
      unawaited(_dataService.getTranscripts(forceRefresh: true));

      if (!mounted) return;

      if (freshSermonsRaw.isNotEmpty) {
        final sermons = freshSermonsRaw.where(canAccessSermon).toList();

        List<BeginnerCategory> resolvedCategories = freshBeginnerCats;
        if (resolvedCategories.isEmpty && sermons.isNotEmpty) {
          final Map<String, List<Sermon>> grouped = {};
          for (final s in sermons) {
            final catName = s.categoryName.isNotEmpty ? s.categoryName : 'Spiritual Growth';
            grouped.putIfAbsent(catName, () => []).add(s);
          }
          resolvedCategories = grouped.entries.map((e) {
            return BeginnerCategory(
              id: e.value.first.category.isNotEmpty ? e.value.first.category : e.key,
              name: e.key,
              description: 'Foundational teachings on ${e.key}',
              imageUrl: e.value.first.imageUrl,
              sermonCount: e.value.length,
              sermons: e.value,
            );
          }).toList();
        }

        setState(() {
          _sermons = sermons;
          _beginnerCategories = resolvedCategories;
        });
        _staticSermons = sermons;
        _staticBeginnerCategories = resolvedCategories;
        for (final cat in resolvedCategories.take(8)) {
          final imgUrl = cat.imageUrl ??
              (cat.sermons.isNotEmpty ? cat.sermons.first.imageUrl : null);
          if (imgUrl != null && imgUrl.startsWith('http')) {
            precacheImage(
              CachedNetworkImageProvider(
                imgUrl,
                cacheManager: CustomImageCacheManager.instance,
              ),
              context,
            );
          }
        }
      }

      // Also refresh events and recommended
      _loadRecommendedAsync(true, canAccessSermon);
      _loadTrendingAsync(true, canAccessSermon);
      _loadCitygateSongsAsync(true, canAccessSermon);
      _loadRecentlyPlayedAsync(canAccessSermon);
    } catch (e) {
      debugPrint('Background home refresh error: $e');
    }
  }

  // Async loaders that don't block UI


  Future<void> _loadRecommendedAsync(
    bool forceRefresh,
    bool Function(Sermon) canAccessSermon,
  ) async {
    try {
      final allRecommended = await _dataService.getRecommendedMessages(
        forceRefresh: forceRefresh,
      );
      final recommended = allRecommended.where(canAccessSermon).toList();
      if (mounted) {
        setState(() => _recommendedSermons = recommended);
      }
      _staticRecommendedSermons = recommended;
    } catch (e) {
      debugPrint('Recommended load error: $e');
    }
  }

  Future<void> _loadCitygateSongsAsync(
    bool forceRefresh,
    bool Function(Sermon) canAccessSermon,
  ) async {
    try {
      final allSongs = await _dataService.getCitygateSongs(
        forceRefresh: forceRefresh,
      );
      final songs = allSongs.where(canAccessSermon).toList();
      if (mounted) {
        setState(() => _citygateSongs = songs);
      }
      _staticCitygateSongs = songs;
    } catch (e) {
      debugPrint('Citygate songs load error: $e');
    }
  }

  Future<void> _loadTrendingAsync(
    bool forceRefresh,
    bool Function(Sermon) canAccessSermon,
  ) async {
    try {
      final allTrending = await _dataService.getTrendingMessages(
        forceRefresh: forceRefresh,
      );
      final trending = allTrending.where(canAccessSermon).toList();
      if (mounted) {
        setState(() => _trendingSermons = trending);
      }
      _staticTrendingSermons = trending;
    } catch (e) {
      debugPrint('Trending load error: $e');
    }
  }

  Future<void> _loadRecentlyPlayedAsync(
    bool Function(Sermon) canAccessSermon,
  ) async {
    try {
      final playedService = PlayedAudioService.instance;
      final recentIds = await playedService.getRecentlyPlayedIdsAsync();
      if (recentIds.isEmpty) {
        if (mounted && _recentlyPlayedSermons.isNotEmpty) {
          setState(() => _recentlyPlayedSermons = []);
        }
        _staticRecentlyPlayedSermons = [];
        return;
      }

      final Map<String, Sermon> sermonMap = {};
      for (final s in _sermons) {
        sermonMap[s.id] = s;
      }
      for (final s in _recommendedSermons) {
        sermonMap.putIfAbsent(s.id, () => s);
      }
      for (final s in _trendingSermons) {
        sermonMap.putIfAbsent(s.id, () => s);
      }
      for (final s in _citygateSongs) {
        sermonMap.putIfAbsent(s.id, () => s);
      }

      final List<Sermon> result = [];
      for (final id in recentIds) {
        final sermon = sermonMap[id];
        if (sermon != null && canAccessSermon(sermon)) {
          result.add(sermon);
          if (result.length >= 5) break; // User requested: "like 5 of them"
        }
      }

      // If some recently played IDs are not yet in memory, fetch directly from data service
      if (result.length < 5) {
        for (final id in recentIds) {
          if (!sermonMap.containsKey(id)) {
            final s = await _dataService.getMessageById(id);
            if (s != null && canAccessSermon(s)) {
              sermonMap[s.id] = s;
              result.add(s);
              if (result.length >= 5) break;
            }
          }
        }
      }

      if (mounted) {
        setState(() => _recentlyPlayedSermons = result);
      }
      _staticRecentlyPlayedSermons = result;
    } catch (e) {
      debugPrint('Recently played sermons load error: $e');
    }
  }

  void _onHomeScroll() {
    if (!mounted) return;
    final isScrolledPast = _homeScrollController.offset > 120;
    if (isScrolledPast != _isScrolledPastHeader) {
      setState(() {
        _isScrolledPastHeader = isScrolledPast;
      });
    }
  }

  @override
  void dispose() {
    _liveStatusTimer?.cancel();
    _homeScrollController.removeListener(_onHomeScroll);
    _homeScrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(audioPlayerChangeNotifierProvider, (prev, next) {
      if (prev?.currentSermon?.id != next.currentSermon?.id && next.currentSermon != null) {
        final authProvider = ref.read(authChangeNotifierProvider);
        final user = authProvider.user;
        final isServiceTeamMember = user?.isServiceTeamMember ?? false;
        final isGeneralMarried = user?.isGeneralMarried ?? false;
        final isInHouseMarried = user?.isInHouseMarried ?? false;
        _loadRecentlyPlayedAsync((sermon) {
          if (sermon.isServiceTeamOnly && !isServiceTeamMember) return false;
          if (sermon.isGeneralMarriedOnly && !isGeneralMarried) return false;
          if (sermon.isInHouseMarriedOnly && !isInHouseMarried) return false;
          return true;
        });
      }
    });

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final spacing = Responsive.verticalSpacing(context);

    final statusBarIconBrightness = _isScrolledPastHeader
        ? (isDark ? Brightness.light : Brightness.dark)
        : Brightness.light;
    final statusBarBrightness = _isScrolledPastHeader
        ? (isDark ? Brightness.dark : Brightness.light)
        : Brightness.dark;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: statusBarIconBrightness,
        statusBarBrightness: statusBarBrightness,
      ),
      child: Scaffold(
        body: RefreshIndicator(
          onRefresh: () => _loadData(forceRefresh: true),
          color: AppColors.primaryGold,
          child: SingleChildScrollView(
            controller: _homeScrollController,
            physics: const AlwaysScrollableScrollPhysics(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildHeaderBanner(context, isDark),
                if (_isMixlrLive) ...[
                  SizedBox(height: spacing),
                  _buildLiveMeetingBanner(context, isDark),
                ],
                if (_activeRestream != null && _activeRestream!.isLive) ...[
                  SizedBox(height: spacing),
                  _buildLiveRestreamBanner(context, isDark),
                ],
                SizedBox(height: spacing),
                _buildPicnicBannerCard(context, isDark),
                _buildWordQuizCard(context, isDark),
                SizedBox(height: spacing * 1.5),
                _buildBeginnerCategories(context, isDark),
                SizedBox(height: spacing * 1.5),
                _buildTrendingMessages(context, isDark),
                SizedBox(height: spacing * 1.5),
                _buildCitygateSongs(context, isDark),
                SizedBox(height: spacing * 1.5),
                _buildYouMightAlsoLike(context, isDark),
                if (_recentlyPlayedSermons.isNotEmpty) ...[
                  SizedBox(height: spacing * 1.5),
                  _buildRecentlyPlayed(context, isDark),
                ],
                SizedBox(height: spacing * 6),
              ],
            ),
          ),
        ),
        floatingActionButton: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (_isFabMenuOpen) ...[
              // Button 1: Wing AI
              GestureDetector(
                onTap: () {
                  HapticFeedback.lightImpact();
                  _openWingAI(context);
                },
                child: Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFFF3C65F), AppColors.primaryGold],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(28),
                    boxShadow: [
                      BoxShadow(
                        color: AppColors.primaryGold.withValues(alpha: 0.42),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.auto_awesome_rounded, color: Colors.black, size: 19),
                      SizedBox(width: 8),
                      Text(
                        'Wing AI',
                        style: TextStyle(
                          color: Colors.black,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              // Button 2: Word Quiz (after Wing AI)
              GestureDetector(
                onTap: () => _openWordQuiz(context),
                child: Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF231D12) : Colors.white,
                    borderRadius: BorderRadius.circular(28),
                    border: Border.all(
                      color: AppColors.primaryGold.withValues(alpha: 0.65),
                      width: 1.3,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.14),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.quiz_rounded, color: AppColors.primaryGold, size: 19),
                      const SizedBox(width: 8),
                      Text(
                        'Word Quiz',
                        style: TextStyle(
                          color: isDark ? Colors.white : Colors.black87,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              // Button 3: Contact Us
              GestureDetector(
                onTap: () {
                  HapticFeedback.lightImpact();
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const ComplaintPage()),
                  );
                },
                child: Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF231D12) : Colors.white,
                    borderRadius: BorderRadius.circular(28),
                    border: Border.all(
                      color: AppColors.primaryGold,
                      width: 1.4,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.16),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.support_agent_rounded,
                        color: AppColors.primaryGold,
                        size: 19,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Contact Us',
                        style: TextStyle(
                          color: isDark ? Colors.white : Colors.black87,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              // Button 3: Testimony
              GestureDetector(
                onTap: () {
                  HapticFeedback.lightImpact();
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const TestimonyPage()),
                  );
                },
                child: Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF231D12) : Colors.white,
                    borderRadius: BorderRadius.circular(28),
                    border: Border.all(
                      color: AppColors.primaryGold,
                      width: 1.4,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.16),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.celebration_rounded,
                        color: AppColors.primaryGold,
                        size: 19,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Testimony',
                        style: TextStyle(
                          color: isDark ? Colors.white : Colors.black87,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            // Main Toggle FAB
            GestureDetector(
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() => _isFabMenuOpen = !_isFabMenuOpen);
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                padding: EdgeInsets.symmetric(
                  horizontal: _isFabMenuOpen ? 13 : 16,
                  vertical: _isFabMenuOpen ? 13 : 10,
                ),
                decoration: BoxDecoration(
                  color: _isFabMenuOpen
                      ? (isDark ? const Color(0xFF2B2418) : Colors.black87)
                      : AppColors.primaryGold,
                  borderRadius: BorderRadius.circular(30),
                  border: _isFabMenuOpen
                      ? Border.all(color: AppColors.primaryGold, width: 1.4)
                      : null,
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.primaryGold.withValues(alpha: 0.4),
                      blurRadius: 10,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: _isFabMenuOpen
                    ? const Icon(
                        Icons.close_rounded,
                        color: AppColors.primaryGold,
                        size: 20,
                      )
                    : const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.apps_rounded,
                            color: Colors.white,
                            size: 18,
                          ),
                          SizedBox(width: 7),
                          Text(
                            'Quick Help',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0.2,
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeaderBanner(BuildContext context, bool isDark) {
    final borderRadius = Responsive.largeBorderRadius(context);
    final screenWidth = MediaQuery.of(context).size.width;
    final statusBarHeight = MediaQuery.of(context).padding.top;

    // Responsive sizing
    final isMobile = Responsive.isMobile(context);
    final isTablet = Responsive.isTablet(context);

    // Logo size based on device
    final logoSize = isMobile
        ? 80.0
        : isTablet
        ? 100.0
        : 120.0;

    // Font sizes based on device
    final welcomeFontSize = isMobile
        ? 14.0
        : isTablet
        ? 16.0
        : 18.0;
    final titleFontSize = isMobile
        ? 18.0
        : isTablet
        ? 22.0
        : 26.0;
    final subtitleFontSize = isMobile
        ? 12.0
        : isTablet
        ? 14.0
        : 16.0;
    final nameFontSize = isMobile
        ? 16.0
        : isTablet
        ? 18.0
        : 20.0;

    // Avatar size based on device
    final avatarRadius = isMobile
        ? 24.0
        : isTablet
        ? 30.0
        : 36.0;

    // Padding based on device
    final horizontalPadding = isMobile
        ? 20.0
        : isTablet
        ? 30.0
        : 40.0;
    final bottomPadding = isMobile
        ? 20.0
        : isTablet
        ? 25.0
        : 30.0;

    return Container(
      decoration: BoxDecoration(
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.15),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.only(
          bottomLeft: Radius.circular(borderRadius),
          bottomRight: Radius.circular(borderRadius),
        ),
        child: Container(
          width: screenWidth,
          decoration: BoxDecoration(
            image: const DecorationImage(
              image: AssetImage('assets/images/home_page.png'),
              fit: BoxFit.cover,
            ),
            borderRadius: BorderRadius.only(
              bottomLeft: Radius.circular(borderRadius),
              bottomRight: Radius.circular(borderRadius),
            ),
          ),
          child: Stack(
            children: [
            Padding(
              padding: EdgeInsets.only(
                bottom: bottomPadding,
                top: statusBarHeight + 8.0,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Centered logo and text
                  Padding(
                    padding: EdgeInsets.symmetric(
                      vertical: isMobile ? 30.0 : 40.0,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Image.asset(
                          'assets/images/tcgc_logo.png',
                          width: logoSize,
                          height: logoSize,
                          fit: BoxFit.contain,
                          errorBuilder: (context, error, stackTrace) =>
                              Container(
                                width: logoSize,
                                height: logoSize,
                                decoration: BoxDecoration(
                                  color: AppColors.primaryGold,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Icon(
                                  Icons.church,
                                  color: Colors.white,
                                  size: logoSize * 0.5,
                                ),
                              ),
                        ),
                        SizedBox(width: isMobile ? 16 : 24),
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Welcome to',
                              style: Theme.of(context).textTheme.bodyMedium
                                  ?.copyWith(
                                    color: Colors.white70,
                                    fontSize: welcomeFontSize,
                                  ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'The CityGate Church',
                              style: Theme.of(context).textTheme.titleLarge
                                  ?.copyWith(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold,
                                    fontSize: titleFontSize,
                                  ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Where sons are raised',
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: Colors.white54,
                                    fontSize: subtitleFontSize,
                                  ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  // Bottom row with name, notification icon and profile picture
                  Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: horizontalPadding,
                    ),
                    child: Builder(
                      builder: (context) {
                        final authProvider = ref.watch(
                          authChangeNotifierProvider,
                        );
                        final user = authProvider.user;
                        final displayName = user != null &&
                                '${user.firstName} ${user.lastName}'.trim().isNotEmpty
                            ? '${user.firstName} ${user.lastName}'.trim()
                            : 'Hi there';
                        return Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  displayName,
                                  style: Theme.of(context).textTheme.titleMedium
                                      ?.copyWith(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w500,
                                        fontSize: nameFontSize,
                                      ),
                                ),
                                if (user == null) ...[
                                  const SizedBox(width: 8),
                                  GestureDetector(
                                    onTap: () => AuthFlowPage.open(context),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3.5),
                                      decoration: BoxDecoration(
                                        color: AppColors.primaryGold.withValues(alpha: 0.25),
                                        borderRadius: BorderRadius.circular(14),
                                        border: Border.all(
                                          color: AppColors.primaryGold,
                                          width: 1,
                                        ),
                                      ),
                                      child: const Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            'Sign in',
                                            style: TextStyle(
                                              color: AppColors.primaryGold,
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                          SizedBox(width: 3),
                                          Icon(
                                            Icons.arrow_forward_ios_rounded,
                                            color: AppColors.primaryGold,
                                            size: 9,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            // Profile avatar
                            GestureDetector(
                              onTap: () {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => const ProfilePage(),
                                  ),
                                );
                              },
                              child: CircleAvatar(
                                radius: avatarRadius,
                                backgroundColor: AppColors.primaryGold,
                                backgroundImage:
                                    user?.photoUrl != null &&
                                        user!.photoUrl!.isNotEmpty
                                    ? CachedNetworkImageProvider(
                                        user.photoUrl!,
                                        maxWidth: 200,
                                        maxHeight: 200,
                                        cacheManager: CustomImageCacheManager.instance,
                                      )
                                    : null,
                                child:
                                    user?.photoUrl == null ||
                                        user!.photoUrl!.isEmpty
                                    ? Icon(
                                        Icons.person,
                                        color: Colors.white,
                                        size: avatarRadius * 1.2,
                                      )
                                    : null,
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            // Notification icon positioned at top right (overlaid on background)
            Positioned(
              top: statusBarHeight + 12,
              right: horizontalPadding,
              child: Builder(
                builder: (context) {
                  final notificationProvider = ref.watch(
                    notificationChangeNotifierProvider,
                  );
                  final unreadCount = notificationProvider.unreadCount;

                  return GestureDetector(
                    onTap: () {
                      final auth = ref.read(authChangeNotifierProvider);
                      if (!auth.isAuthenticated) {
                        AuthRequiredSheet.show(
                          context,
                          title: 'Notifications',
                          message:
                              'Sign in to view your church notifications and personal alerts.',
                          featureIcon: Icons.notifications_none_rounded,
                        );
                        return;
                      }
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const NotificationsPage(),
                        ),
                      );
                    },
                    child: Stack(
                      alignment: Alignment.topRight,
                      children: [
                        Container(
                          width: 50,
                          height: 50,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.15),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.notifications_outlined,
                            color: Colors.white,
                            size: isMobile ? 24 : 28,
                          ),
                        ),
                        // Unread badge
                        if (unreadCount > 0)
                          Container(
                            width: 22,
                            height: 22,
                            decoration: BoxDecoration(
                              color: Colors.red,
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 2),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.red.withValues(alpha: 0.5),
                                  blurRadius: 6,
                                  spreadRadius: 2,
                                ),
                              ],
                            ),
                            child: Center(
                              child: Text(
                                unreadCount > 99
                                    ? '99+'
                                    : unreadCount.toString(),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

  Future<void> _openWingAI(BuildContext context) async {
    final auth = ref.read(authChangeNotifierProvider);
    if (!auth.isAuthenticated) {
      AuthRequiredSheet.show(
        context,
        title: 'Ask Wing AI Assistant',
        message:
            'Sign in to ask questions about messages, study scripture, and receive AI-guided spiritual answers.',
        featureIcon: Icons.auto_awesome_rounded,
      );
      return;
    }
    final hasConsent = await AIConsentDialog.hasConsented();
    if (!context.mounted) return;
    if (!hasConsent) {
      final granted = await AIConsentDialog.showConsentDialog(context);
      if (!granted || !context.mounted) return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => BlocProvider.value(
          value: context.read<AskWingAICubit>(),
          child: const AskWingAIChatPage(),
        ),
      ),
    );
  }

  Widget _buildLiveMeetingBanner(BuildContext context, bool isDark) {
    final horizontalPadding = Responsive.horizontalPadding(context);
    void goToStream() {
      HapticFeedback.mediumImpact();
      ref.read(liveStreamSubTabIndexProvider.notifier).state = 0;
      ref.read(mainTabIndexProvider.notifier).state = 2;
      if ((_liveSource == 'icecast' || _liveSource == 'radio_restream') &&
          _liveStreamUrl != null &&
          _liveStreamUrl!.isNotEmpty) {
        final audioProvider = ref.read(audioPlayerChangeNotifierProvider);
        if (!audioProvider.isLiveStream || !audioProvider.isPlaying) {
          audioProvider.playLiveStream(
            _liveStreamUrl!,
            title: _mixlrTitle ?? 'Citygate Radio',
            subtitle: 'Citygate Radio',
            artworkUrl: _liveThumbnailUrl,
            initialPosition: _liveSource == 'radio_restream' && _liveOffsetSeconds > 0
                ? Duration(seconds: _liveOffsetSeconds)
                : null,
            isLooping: _liveSource == 'radio_restream' && _liveIsLooping,
            playlistUrls: _liveSource == 'radio_restream' && _livePlaylistUrls.length > 1
                ? _livePlaylistUrls
                : null,
            initialPlaylistIndex: _livePlaylistIndex,
          );
        }
      }
    }

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: goToStream,
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: isDark
                    ? const [Color(0xFF2B1818), Color(0xFF171311)]
                    : const [Color(0xFF231618), Color(0xFF141118)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: Colors.redAccent.withValues(alpha: 0.65),
                width: 1.2,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.redAccent.withValues(alpha: 0.2),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: Colors.redAccent.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: Colors.redAccent.withValues(alpha: 0.45),
                    ),
                  ),
                  child: const Icon(
                    Icons.sensors_rounded,
                    color: Colors.redAccent,
                    size: 26,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: Colors.redAccent,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.circle, size: 7, color: Colors.white),
                                const SizedBox(width: 5),
                                Text(
                                  _liveSource == 'icecast'
                                      ? 'CITYGATE RADIO • LIVE'
                                      : 'LIVE MEETING NOW',
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.6,
                                    color: Colors.white,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (_liveListenerCount > 0) ...[
                            const SizedBox(width: 8),
                            Text(
                              '$_liveListenerCount listening',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.68),
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _mixlrTitle ??
                            (_liveSource == 'icecast'
                                ? 'Citygate Radio'
                                : 'The CityGate Church Live Broadcast'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'The CityGate Church • Tap to open Citygate Radio',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: Colors.white.withValues(alpha: 0.72),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: goToStream,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primaryGold,
                    foregroundColor: Colors.black,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                    minimumSize: Size.zero,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(22),
                    ),
                  ),
                  child: Text(
                    _liveSource == 'icecast' ? 'Listen Live' : 'Join Live',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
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

  Widget _buildLiveRestreamBanner(BuildContext context, bool isDark) {
    final restream = _activeRestream;
    if (restream == null || !restream.isLive) return const SizedBox.shrink();

    final horizontalPadding = Responsive.horizontalPadding(context);
    final audioProvider = ref.watch(audioPlayerChangeNotifierProvider);
    final isCurrentlyTunedIn =
        audioProvider.isLiveRestream && audioProvider.restreamId == restream.id;

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () async {
            final latest = await RestreamService().fetchActiveRestream() ?? restream;
            if (!context.mounted) return;
            await ref.read(audioPlayerChangeNotifierProvider).playRestream(latest);
            if (!context.mounted) return;
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => AudioPlayerPage(sermon: latest.sermon),
              ),
            );
          },
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: isDark
                    ? [const Color(0xFF282012), const Color(0xFF171410)]
                    : [const Color(0xFF1E232F), const Color(0xFF10141E)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: AppColors.primaryGold.withValues(alpha: 0.55),
                width: 1.1,
              ),
              boxShadow: [
                BoxShadow(
                  color: AppColors.primaryGold.withValues(alpha: 0.16),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: AppColors.primaryGold.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: AppColors.primaryGold.withValues(alpha: 0.4),
                    ),
                  ),
                  child: const Icon(
                    Icons.podcasts_rounded,
                    color: AppColors.primaryGold,
                    size: 26,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.redAccent,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.circle, color: Colors.white, size: 6),
                                SizedBox(width: 4),
                                Text(
                                  'LIVE REBROADCAST',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 9,
                                    fontWeight: FontWeight.bold,
                                    letterSpacing: 0.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (restream.listenerCount > 0) ...[
                            const SizedBox(width: 8),
                            Text(
                              '${restream.listenerCount} listening',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.65),
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(
                        restream.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'The CityGate Church',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.72),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.primaryGold,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        isCurrentlyTunedIn
                            ? Icons.graphic_eq_rounded
                            : Icons.play_arrow_rounded,
                        color: Colors.black,
                        size: 16,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        isCurrentlyTunedIn ? 'Listening' : 'Tune In',
                        style: const TextStyle(
                          color: Colors.black,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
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

  Future<void> _openWordQuiz(BuildContext context) async {
    HapticFeedback.lightImpact();
    final auth = ref.read(authChangeNotifierProvider);
    if (!auth.isAuthenticated) {
      AuthRequiredSheet.show(
        context,
        title: 'Word Quiz',
        message:
            'Sign in to take the Word Quiz on the latest message and earn points.',
        featureIcon: Icons.quiz_rounded,
      );
      return;
    }
    final picnic = PicnicService();
    if (picnic.isEnabled &&
        picnic.isTranscriptQuizLive &&
        picnic.myTeamId.isEmpty &&
        picnic.teams.isNotEmpty) {
      String selectedId = picnic.teams.first['id']?.toString() ?? '';
      final picked = await showDialog<String>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlgState) => AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            title: const Text('Pick Team for Picnic Quiz'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Choose your team so your 10-question Word Quiz points count on the Picnic Leaderboard:',
                  style: TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 10),
                ...picnic.teams.map((t) {
                  final tid = t['id']?.toString() ?? '';
                  final isSel = tid == selectedId;
                  return GestureDetector(
                    onTap: () => setDlgState(() => selectedId = tid),
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: isSel
                            ? AppColors.primaryGold.withValues(alpha: 0.16)
                            : null,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: isSel
                              ? AppColors.primaryGold
                              : Colors.grey.withValues(alpha: 0.3),
                          width: isSel ? 2 : 1,
                        ),
                      ),
                      child: Text(
                        '${t['emoji'] ?? ''} ${t['name'] ?? ''}',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  );
                }),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF1F6E4A),
                  foregroundColor: Colors.white,
                ),
                onPressed: () => Navigator.pop(ctx, selectedId),
                child: const Text('Join & Play'),
              ),
            ],
          ),
        ),
      );
      if (picked == null || picked.isEmpty || !context.mounted) return;
      await picnic.joinTeam(picked);
      if (!context.mounted) return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const WordQuizPage()),
    );
  }

  Widget _buildPicnicBannerCard(BuildContext context, bool isDark) {
    final horizontalPadding = Responsive.horizontalPadding(context);
    final picnic = PicnicService();

    return ListenableBuilder(
      listenable: picnic,
      builder: (context, _) {
        if (!picnic.isEnabled) return const SizedBox.shrink();
        final leader = picnic.leadingTeam;
        final unfound = picnic.unfoundTreasureCount;

        return Padding(
          padding: EdgeInsets.fromLTRB(
            horizontalPadding,
            0,
            horizontalPadding,
            14,
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const PicnicArenaPage()),
                );
              },
              borderRadius: BorderRadius.circular(18),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color(0xFF143D29),
                      Color(0xFF1F6E4A),
                    ],
                  ),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: AppColors.primaryGold.withValues(alpha: 0.72),
                    width: 1.2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF1F6E4A).withValues(alpha: 0.25),
                      blurRadius: 14,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: AppColors.primaryGold.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: AppColors.primaryGold.withValues(alpha: 0.55),
                        ),
                      ),
                      child: const Center(
                        child: Text('🧺', style: TextStyle(fontSize: 25)),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.primaryGold,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: const Text(
                                  'PICNIC LIVE',
                                  style: TextStyle(
                                    color: Colors.black,
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ),
                              if (picnic.isTreasureHuntLive && unfound > 0) ...[
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    '💎 $unfound Treasures Left',
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Color(0xFFFFE082),
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ] else if (picnic.isSwordDrillLive) ...[
                                const SizedBox(width: 6),
                                const Flexible(
                                  child: Text(
                                    '⚡ Sword Drill LIVE',
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: Color(0xFFFFE082),
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ] else if (picnic.isTriviaLive) ...[
                                const SizedBox(width: 6),
                                const Flexible(
                                  child: Text(
                                    '❓ Trivia LIVE',
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: Color(0xFFFFE082),
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            picnic.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 14.5,
                            ),
                          ),
                          Text(
                            leader != null
                                ? 'Leading: ${leader['emoji'] ?? ''} ${leader['name']} (${leader['total_points'] ?? 0} pts)'
                                : 'Play Trivia, Find Treasures & Score!',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.85),
                              fontSize: 11.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Icon(
                      Icons.chevron_right_rounded,
                      color: Color(0xFFFFE082),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildWordQuizCard(BuildContext context, bool isDark) {
    final horizontalPadding = Responsive.horizontalPadding(context);
    final picnic = PicnicService();

    return ListenableBuilder(
      listenable: picnic,
      builder: (context, _) {
        final isPicnicQuiz = picnic.isEnabled && picnic.isTranscriptQuizLive;
        final myTeam = picnic.myTeam;

        return Padding(
          padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () => _openWordQuiz(context),
              borderRadius: BorderRadius.circular(18),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: isPicnicQuiz
                        ? const [Color(0xFF143D29), Color(0xFF182A20)]
                        : const [Color(0xFF282012), Color(0xFF171410)],
                  ),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: AppColors.primaryGold.withValues(alpha: 0.55),
                    width: 1.1,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: (isPicnicQuiz
                              ? const Color(0xFF1F6E4A)
                              : AppColors.primaryGold)
                          .withValues(alpha: 0.18),
                      blurRadius: 14,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: AppColors.primaryGold.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: AppColors.primaryGold.withValues(alpha: 0.4),
                        ),
                      ),
                      child: const Icon(
                        Icons.quiz_rounded,
                        color: AppColors.primaryGold,
                        size: 25,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.primaryGold,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  isPicnicQuiz ? 'PICNIC QUIZ' : 'WORD QUIZ',
                                  style: const TextStyle(
                                    color: Colors.black,
                                    fontSize: 9,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.5,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  isPicnicQuiz
                                      ? (picnic.quizDurationSeconds > 0
                                          ? '10 Qs • ${picnic.quizDurationSeconds >= 60 ? '${(picnic.quizDurationSeconds / 60).ceil()}m' : '${picnic.quizDurationSeconds}s'} • Team Score'
                                          : '10 Questions • Team Score')
                                      : '20 Questions • Earn Points',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.72),
                                    fontSize: 11,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 5),
                          Text(
                            isPicnicQuiz
                                ? picnic.quizTitle
                                : 'Test Your Word Knowledge',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14.5,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            isPicnicQuiz
                                ? (myTeam != null
                                    ? 'Scoring for ${myTeam['emoji'] ?? ''} ${myTeam['name']}'
                                    : 'Pick a team & answer 10 transcript questions')
                                : 'Challenge yourself on recent sermons',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.72),
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.primaryGold,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Play',
                            style: TextStyle(
                              color: Colors.black,
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          SizedBox(width: 4),
                          Icon(
                            Icons.arrow_forward_rounded,
                            color: Colors.black,
                            size: 15,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  // [REMOVED] Upcoming Events section removed from Home Page

  Widget _buildSectionHeader(
    BuildContext context,
    bool isDark, {
    required IconData icon,
    required String title,
    String? subtitle,
    Widget? trailing,
    Color? titleColor,
  }) {
    final horizontalPadding = Responsive.horizontalPadding(context);
    final titleFontSize = Responsive.value(context, mobile: 16.0, tablet: 18.0, desktop: 20.0);
    final subtitleFontSize = Responsive.value(context, mobile: 12.0, tablet: 13.5, desktop: 14.0);
    const iconSize = 20.0;
    const iconSpacing = 8.0;

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Icon(
                icon,
                color: AppColors.primaryGold,
                size: iconSize,
              ),
              const SizedBox(width: iconSpacing),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: titleColor ?? (isDark ? Colors.white : AppColors.textPrimaryLight),
                    fontWeight: FontWeight.bold,
                    fontSize: titleFontSize,
                    letterSpacing: -0.2,
                  ),
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: 8),
                trailing,
              ],
            ],
          ),
          if (subtitle != null && subtitle.isNotEmpty) ...[
            const SizedBox(height: 2),
            Padding(
              padding: const EdgeInsets.only(left: iconSize + iconSpacing),
              child: Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: isDark
                      ? AppColors.textSecondaryDark.withValues(alpha: 0.8)
                      : AppColors.textSecondaryLight.withValues(alpha: 0.8),
                  fontSize: subtitleFontSize,
                  fontWeight: FontWeight.w400,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBeginnerCategories(BuildContext context, bool isDark) {
    final horizontalPadding = Responsive.horizontalPadding(context);
    final spacing = Responsive.verticalSpacing(context);
    final isSingleRow = !Responsive.isMobile(context);

    final cardWidth = Responsive.value(context, mobile: 94.0, tablet: 130.0, desktop: 145.0);
    final artworkHeight = Responsive.value(context, mobile: 64.0, tablet: 86.0, desktop: 96.0);
    final textBlockHeight = Responsive.value(context, mobile: 38.0, tablet: 44.0, desktop: 48.0);
    final rowSpacing = Responsive.value(context, mobile: 10.0, tablet: 12.0, desktop: 14.0);
    final cardItemHeight = artworkHeight + 5.0 + textBlockHeight;
    final containerHeight = isSingleRow
        ? cardItemHeight + 6.0
        : (cardItemHeight * 2) + rowSpacing + 2.0;

    final categories = _beginnerCategories;
    final itemCount = isSingleRow ? categories.length : (categories.length / 2).ceil();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader(
          context,
          isDark,
          icon: Icons.explore_outlined,
          title: 'Are you new to this space',
          subtitle: 'Essential series to build your spiritual journey',
        ),
        SizedBox(height: spacing * 0.8),
        if (_beginnerCategories.isEmpty && _isLoading)
          SizedBox(
            height: containerHeight,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
              itemCount: isSingleRow ? 6 : 4,
              itemBuilder: (context, index) {
                if (isSingleRow) {
                  return Padding(
                    padding: const EdgeInsets.only(right: 14.0),
                    child: _buildCategoryShimmerCard(
                      context,
                      isDark,
                      cardWidth,
                      artworkHeight,
                      textBlockHeight,
                    ),
                  );
                }
                return Padding(
                  padding: const EdgeInsets.only(right: 12.0),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildCategoryShimmerCard(context, isDark, cardWidth, artworkHeight, textBlockHeight),
                      SizedBox(height: rowSpacing),
                      _buildCategoryShimmerCard(context, isDark, cardWidth, artworkHeight, textBlockHeight),
                    ],
                  ),
                );
              },
            ),
          )
        else if (_beginnerCategories.isEmpty)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
            child: Container(
              height: 90,
              width: double.infinity,
              decoration: BoxDecoration(
                color: isDark ? AppColors.cardDark : Colors.grey[100],
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: isDark ? Colors.white10 : Colors.black12,
                ),
              ),
              child: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.bookmark_outline,
                      color: AppColors.primaryGold.withValues(alpha: 0.7),
                      size: 26,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'No categories available yet.',
                      style: TextStyle(
                        color: isDark ? AppColors.textSecondaryDark : AppColors.textSecondaryLight,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          )
        else
          SizedBox(
            height: containerHeight,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
              itemCount: itemCount,
              itemBuilder: (context, colIndex) {
                if (isSingleRow) {
                  return Padding(
                    padding: const EdgeInsets.only(right: 14.0),
                    child: _buildBeginnerCategoryCard(
                      context,
                      isDark,
                      categories[colIndex],
                      cardWidth,
                      artworkHeight,
                      textBlockHeight,
                    ),
                  );
                }

                final topIndex = colIndex * 2;
                final bottomIndex = topIndex + 1;
                final topCategory = categories[topIndex];
                final bottomCategory =
                    bottomIndex < categories.length ? categories[bottomIndex] : null;

                return Padding(
                  padding: const EdgeInsets.only(right: 12.0),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildBeginnerCategoryCard(
                        context,
                        isDark,
                        topCategory,
                        cardWidth,
                        artworkHeight,
                        textBlockHeight,
                      ),
                      SizedBox(height: rowSpacing),
                      if (bottomCategory != null)
                        _buildBeginnerCategoryCard(
                          context,
                          isDark,
                          bottomCategory,
                          cardWidth,
                          artworkHeight,
                          textBlockHeight,
                        )
                      else
                        SizedBox(width: cardWidth, height: cardItemHeight),
                    ],
                  ),
                );
              },
            ),
          ),
      ],
    );
  }

  Widget _buildBeginnerCategoryCard(
    BuildContext context,
    bool isDark,
    BeginnerCategory category,
    double cardWidth,
    double artworkHeight,
    double textBlockHeight,
  ) {
    final titleFontSize = Responsive.value(context, mobile: 11.0, tablet: 12.5, desktop: 13.5);
    final countFontSize = Responsive.value(context, mobile: 9.5, tablet: 10.5, desktop: 11.5);

    return GestureDetector(
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => AudioListPage(
              category: category.name,
              audioItems: category.sermons,
              categories: _beginnerCategories.map((c) => c.name).toList(),
              beginnerCategories: _beginnerCategories,
              isDirectCollection: true,
              headerImageUrl: category.imageUrl,
              headerDescription: category.description,
            ),
          ),
        );
      },
      child: SizedBox(
        width: cardWidth,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // 1. Clean Artwork (No text or dark overlay on top)
            Container(
              width: cardWidth,
              height: artworkHeight,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: AppColors.primaryGold.withValues(alpha: isDark ? 0.25 : 0.12),
                  width: 0.8,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.3 : 0.06),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(13),
                child: _buildCategoryCardImage(
                  category.imageUrl ??
                      (category.sermons.isNotEmpty
                          ? category.sermons.first.imageUrl
                          : null),
                  isDark,
                ),
              ),
            ),
            const SizedBox(height: 5),

            // 2. Title & Message Count Underneath the Card
            SizedBox(
              height: textBlockHeight,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    category.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: titleFontSize,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white : AppColors.textPrimaryLight,
                      height: 1.15,
                    ),
                  ),
                  if (category.sermonCount > 0) ...[
                    const SizedBox(height: 2),
                    Text(
                      '${category.sermonCount} msg',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: countFontSize,
                        fontWeight: FontWeight.w400,
                        color: isDark ? Colors.white54 : AppColors.textSecondaryLight,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCategoryShimmerCard(
    BuildContext context,
    bool isDark,
    double cardWidth,
    double artworkHeight,
    double textBlockHeight,
  ) {
    return SizedBox(
      width: cardWidth,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: cardWidth,
            height: artworkHeight,
            decoration: BoxDecoration(
              color: isDark ? AppColors.cardDark : Colors.grey[200],
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          const SizedBox(height: 5),
          Container(
            width: cardWidth * 0.8,
            height: 10,
            decoration: BoxDecoration(
              color: isDark ? AppColors.cardDark : Colors.grey[200],
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          const SizedBox(height: 4),
          Container(
            width: cardWidth * 0.45,
            height: 8,
            decoration: BoxDecoration(
              color: isDark ? AppColors.cardDark : Colors.grey[200],
              borderRadius: BorderRadius.circular(4),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryCardImage(String? imageUrl, bool isDark) {
    Widget placeholder = Container(
      decoration: BoxDecoration(
        color: isDark ? AppColors.cardDark : AppColors.dividerLight,
      ),
      child: Center(
        child: Icon(
          Icons.music_note,
          size: 40,
          color: AppColors.primaryGold.withValues(alpha: 0.5),
        ),
      ),
    );

    if (imageUrl == null || imageUrl.isEmpty) {
      return placeholder;
    }

    if (imageUrl.startsWith('http')) {
      return CachedNetworkImage(
        imageUrl: imageUrl,
        cacheManager: CustomImageCacheManager.instance,
        fit: BoxFit.cover,
        alignment: Alignment.topCenter,
        width: double.infinity,
        height: double.infinity,
        memCacheWidth: 300,
        maxWidthDiskCache: 400,
        useOldImageOnUrlChange: true,
        fadeInDuration: Duration.zero,
        fadeOutDuration: Duration.zero,
        placeholder: (context, url) => placeholder,
        errorWidget: (context, url, error) => placeholder,
      );
    }

    return Image.asset(
      imageUrl,
      fit: BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
      errorBuilder: (context, error, stackTrace) => placeholder,
    );
  }

  Widget _buildTrendingMessages(BuildContext context, bool isDark) {
    final horizontalPadding = Responsive.horizontalPadding(context);
    final spacing = Responsive.verticalSpacing(context);

    // Pick strictly at most 4 most listened / trending messages (deduplicated)
    List<Sermon> displayList = _trendingSermons;
    if (displayList.isEmpty) {
      // Pick sermons not in recommended so trending is distinct
      final recIds = _recommendedSermons.map((s) => s.id).toSet();
      displayList = _sermons.where((s) => !recIds.contains(s.id)).toList();
      if (displayList.isEmpty) {
        displayList = _sermons;
      }
    }

    final seenIds = <String>{};
    final List<Sermon> uniquePicks = [];
    for (final s in displayList) {
      if (seenIds.add(s.id)) {
        uniquePicks.add(s);
      }
      if (uniquePicks.length == 4) break;
    }
    final trendingPicks = uniquePicks;
    if (trendingPicks.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader(
          context,
          isDark,
          icon: Icons.local_fire_department_rounded,
          title: 'Trending Messages',
          titleColor: AppColors.primaryGold,
          trailing: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
            decoration: BoxDecoration(
              color: isDark
                  ? AppColors.primaryGold.withValues(alpha: 0.15)
                  : const Color(0xFFFEF9EB),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: isDark
                    ? AppColors.primaryGold.withValues(alpha: 0.35)
                    : const Color(0xFFE8D5A3),
                width: 1.0,
              ),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.headphones_outlined,
                  size: 13.5,
                  color: AppColors.primaryGold,
                ),
                SizedBox(width: 4.5),
                Text(
                  'Most Listened',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.primaryGold,
                  ),
                ),
              ],
            ),
          ),
        ),
        SizedBox(height: spacing * 0.9),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
          child: Column(
            children: trendingPicks.map((sermon) {
              return _buildMostListenedCard(context, isDark, sermon);
            }).toList(),
          ),
        ),
      ],
    );
  }

  Widget _buildMostListenedCard(BuildContext context, bool isDark, Sermon sermon) {
    final audioProvider = ref.watch(audioPlayerChangeNotifierProvider);
    final authProvider = ref.watch(authChangeNotifierProvider);
    final user = authProvider.user;
    final isServiceTeamMember = user?.isServiceTeamMember ?? false;
    final isGeneralMarried = user?.isGeneralMarried ?? false;
    final isInHouseMarried = user?.isInHouseMarried ?? false;
    final isLocked =
        (sermon.isServiceTeamOnly && !isServiceTeamMember) ||
        (sermon.isGeneralMarriedOnly && !isGeneralMarried) ||
        (sermon.isInHouseMarriedOnly && !isInHouseMarried);
    final isCurrentlyPlaying =
        audioProvider.currentSermon?.id == sermon.id && audioProvider.isPlaying;

    final imageWidth = Responsive.value(context, mobile: 98.0, tablet: 114.0, desktop: 122.0);
    final imageHeight = Responsive.value(context, mobile: 58.0, tablet: 66.0, desktop: 72.0);
    final titleFontSize = Responsive.value(context, mobile: 14.0, tablet: 15.5);
    final speakerFontSize = Responsive.value(context, mobile: 12.0, tablet: 13.0);
    final playBtnSize = Responsive.value(context, mobile: 42.0, tablet: 46.0);

    return Container(
      margin: const EdgeInsets.only(bottom: 12.0),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E1D2A) : Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : const Color(0xFFEEEEEE),
          width: 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.04),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: () {
            if (isLocked) {
              _showLockedMessage(context, isDark);
              return;
            }
            ResumePlaybackHelper.handleMessageTap(
              context: context,
              ref: ref,
              sermon: sermon,
            );
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10.0, vertical: 8.5),
            child: Row(
              children: [
                // 1. Thumbnail Image (Wide 16:9 Landscape)
                Container(
                  width: imageWidth,
                  height: imageHeight,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    color: isDark ? AppColors.cardDark : Colors.grey[200],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: _buildSermonImage(sermon, isDark),
                  ),
                ),
                const SizedBox(width: 12),

                // 2. Middle Content (Title, Speaker, Duration)
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        sermon.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: titleFontSize,
                          fontWeight: FontWeight.bold,
                          color: isDark ? Colors.white : const Color(0xFF151515),
                          height: 1.18,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        sermon.speaker?.isNotEmpty == true
                            ? sermon.speaker!
                            : 'The CityGate Church',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: speakerFontSize,
                          fontWeight: FontWeight.w500,
                          color: isDark
                              ? const Color(0xFF9D9BC8)
                              : const Color(0xFF585782),
                          height: 1.18,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.access_time_rounded,
                            size: 13.0,
                            color: Color(0xFF1B873F),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            _formatDuration(sermon.duration),
                            style: const TextStyle(
                              fontSize: 12.0,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF1B873F),
                            ),
                          ),
                          if (isLocked) ...[
                            const SizedBox(width: 6),
                            Icon(
                              Icons.lock,
                              size: 13,
                              color: isDark ? Colors.white54 : Colors.grey[600],
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),

                // 3. Play Button (Golden Circle)
                GestureDetector(
                  onTap: () {
                    if (isLocked) {
                      _showLockedMessage(context, isDark);
                      return;
                    }
                    ResumePlaybackHelper.handleMessageTap(
                      context: context,
                      ref: ref,
                      sermon: sermon,
                    );
                  },
                  child: Container(
                    width: playBtnSize,
                    height: playBtnSize,
                    decoration: BoxDecoration(
                      color: AppColors.primaryGold,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: AppColors.primaryGold.withValues(alpha: 0.35),
                          blurRadius: 6,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: Center(
                      child: isCurrentlyPlaying
                          ? const Icon(Icons.pause_rounded, color: Colors.white, size: 22)
                          : isLocked
                              ? const Icon(Icons.lock_rounded, color: Colors.white, size: 18)
                              : const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 26),
                    ),
                  ),
                ),
                const SizedBox(width: 2),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCitygateSongs(BuildContext context, bool isDark) {
    final horizontalPadding = Responsive.horizontalPadding(context);
    final spacing = Responsive.verticalSpacing(context);

    List<Sermon> songList = _citygateSongs;
    if (songList.isEmpty) {
      songList = _sermons.where((s) {
        final cat = s.category.trim().toLowerCase();
        final catName = s.categoryName.trim().toLowerCase();
        final title = s.title.trim().toLowerCase();
        return cat == 'worship sessions' ||
            catName == 'worship sessions' ||
            cat == '24' ||
            title.startsWith('worship session');
      }).toList();
    }

    if (songList.isEmpty && !_isLoading) return const SizedBox.shrink();

    final cardWidth = Responsive.value(context, mobile: 140.0, tablet: 180.0, desktop: 200.0);
    final containerHeight = cardWidth + 72.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader(
          context,
          isDark,
          icon: Icons.music_note_rounded,
          title: 'Citygate Songs',
          subtitle: 'Spiritual sounds & worship sessions',
          trailing: InkWell(
            onTap: songList.isNotEmpty
                ? () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => AudioListPage(
                          category: 'Worship Sessions',
                          audioItems: songList,
                          categories: const ['Worship Sessions'],
                          isDirectCollection: true,
                        ),
                      ),
                    );
                  }
                : null,
            borderRadius: BorderRadius.circular(14),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
              decoration: BoxDecoration(
                color: isDark
                    ? AppColors.primaryGold.withValues(alpha: 0.15)
                    : const Color(0xFFFDF8EB),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: AppColors.primaryGold.withValues(alpha: 0.4),
                  width: 0.9,
                ),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.library_music_rounded,
                    size: 12,
                    color: AppColors.primaryGold,
                  ),
                  SizedBox(width: 4),
                  Text(
                    'Worship • See all',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AppColors.primaryGold,
                    ),
                  ),
                  SizedBox(width: 2),
                  Icon(
                    Icons.arrow_forward_ios_rounded,
                    size: 9,
                    color: AppColors.primaryGold,
                  ),
                ],
              ),
            ),
          ),
        ),
        SizedBox(height: spacing * 0.8),
        if (songList.isEmpty && _isLoading)
          SizedBox(
            height: containerHeight,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
              itemCount: 4,
              itemBuilder: (context, index) {
                return Padding(
                  padding: const EdgeInsets.only(right: 14.0),
                  child: SizedBox(
                    width: cardWidth,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: cardWidth,
                          height: cardWidth,
                          decoration: BoxDecoration(
                            color: isDark ? Colors.white12 : Colors.grey[300],
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Container(
                          width: cardWidth * 0.7,
                          height: 12,
                          color: isDark ? Colors.white12 : Colors.grey[300],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          )
        else
          SizedBox(
            height: containerHeight,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
              itemCount: songList.length,
              itemBuilder: (context, index) {
                final sermon = songList[index];
                return Padding(
                  padding: const EdgeInsets.only(right: 14.0),
                  child: _buildCleanSermonCard(
                    context,
                    isDark,
                    sermon,
                    cardWidth,
                  ),
                );
              },
            ),
          ),
      ],
    );
  }

  Widget _buildYouMightAlsoLike(BuildContext context, bool isDark) {
    final horizontalPadding = Responsive.horizontalPadding(context);
    final spacing = Responsive.verticalSpacing(context);

    // Exclude sermons that are already displayed in Trending Messages
    final trendingIds = _trendingSermons.take(4).map((s) => s.id).toSet();

    List<Sermon> displayList = _recommendedSermons
        .where((s) => !trendingIds.contains(s.id))
        .toList();
    if (displayList.isEmpty) {
      displayList = _sermons
          .where((s) => !trendingIds.contains(s.id))
          .toList();
    }
    if (displayList.isEmpty) {
      displayList = _recommendedSermons;
    }

    final recommendedPicks = displayList.take(12).toList();
    if (recommendedPicks.isEmpty) return const SizedBox.shrink();

    final cardWidth = Responsive.value(context, mobile: 140.0, tablet: 180.0, desktop: 200.0);
    final containerHeight = cardWidth + 72.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader(
          context,
          isDark,
          icon: Icons.auto_awesome_rounded,
          title: 'You Might Also Like',
        ),
        SizedBox(height: spacing * 0.8),
        SizedBox(
          height: containerHeight,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
            itemCount: recommendedPicks.length,
            itemBuilder: (context, index) {
              final sermon = recommendedPicks[index];
              return Padding(
                padding: const EdgeInsets.only(right: 14.0),
                child: _buildCleanSermonCard(
                  context,
                  isDark,
                  sermon,
                  cardWidth,
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildRecentlyPlayed(BuildContext context, bool isDark) {
    if (_recentlyPlayedSermons.isEmpty) {
      return const SizedBox.shrink();
    }

    final horizontalPadding = Responsive.horizontalPadding(context);
    final spacing = Responsive.verticalSpacing(context);
    final playedPicks = _recentlyPlayedSermons.take(5).toList();

    final cardWidth = Responsive.value(context, mobile: 140.0, tablet: 180.0, desktop: 200.0);
    final containerHeight = cardWidth + 72.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader(
          context,
          isDark,
          icon: Icons.history_rounded,
          title: 'Recently Played',
          subtitle: 'Pick up where you left off',
          trailing: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
            decoration: BoxDecoration(
              color: isDark
                  ? AppColors.primaryGold.withValues(alpha: 0.15)
                  : const Color(0xFFFDF8EB),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: AppColors.primaryGold.withValues(alpha: 0.4),
                width: 0.9,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.play_circle_fill_rounded,
                  size: 12,
                  color: AppColors.primaryGold,
                ),
                const SizedBox(width: 4),
                Text(
                  '${playedPicks.length} Recent',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AppColors.primaryGold,
                  ),
                ),
              ],
            ),
          ),
        ),
        SizedBox(height: spacing * 0.8),
        SizedBox(
          height: containerHeight,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
            itemCount: playedPicks.length,
            itemBuilder: (context, index) {
              final sermon = playedPicks[index];
              return Padding(
                padding: const EdgeInsets.only(right: 14.0),
                child: _buildCleanSermonCard(
                  context,
                  isDark,
                  sermon,
                  cardWidth,
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  /// Clean Sermon Card - artwork thumbnail with title and minister name underneath
  Widget _buildCleanSermonCard(
    BuildContext context,
    bool isDark,
    Sermon sermon,
    double cardWidth,
  ) {
    final authProvider = ref.read(authChangeNotifierProvider);
    final user = authProvider.user;
    final isServiceTeamMember = user?.isServiceTeamMember ?? false;
    final isGeneralMarried = user?.isGeneralMarried ?? false;
    final isInHouseMarried = user?.isInHouseMarried ?? false;
    final isLocked =
        (sermon.isServiceTeamOnly && !isServiceTeamMember) ||
        (sermon.isGeneralMarriedOnly && !isGeneralMarried) ||
        (sermon.isInHouseMarriedOnly && !isInHouseMarried);

    final titleFontSize = Responsive.value(context, mobile: 13.0, tablet: 14.5);
    final speakerFontSize = Responsive.value(context, mobile: 11.5, tablet: 13.0);
    final metaFontSize = Responsive.value(context, mobile: 10.5, tablet: 11.5);

    final categoryCode = sermon.categoryName.isNotEmpty
        ? sermon.categoryName
        : (sermon.category.isNotEmpty ? sermon.category : '');

    return GestureDetector(
      onTap: () {
        if (isLocked) {
          _showLockedMessage(context, isDark);
          return;
        }
        ResumePlaybackHelper.handleMessageTap(
          context: context,
          ref: ref,
          sermon: sermon,
        );
      },
      child: SizedBox(
        width: cardWidth,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // 1. Clean Artwork Thumbnail (No overlays on top of the image)
            Container(
              width: cardWidth,
              height: cardWidth,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.1),
                    blurRadius: 8,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: _buildSermonImage(sermon, isDark),
              ),
            ),
            const SizedBox(height: 7),

            // 2. Title (under the card)
            Row(
              children: [
                Expanded(
                  child: Text(
                    sermon.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: titleFontSize,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white : AppColors.textPrimaryLight,
                      height: 1.2,
                    ),
                  ),
                ),
                if (isLocked)
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Icon(
                      Icons.lock,
                      size: 13,
                      color: isDark ? Colors.white54 : Colors.grey[600],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 2),

            // 3. Minister / Speaker (under the card)
            Text(
              sermon.speaker ?? 'TCGC',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: speakerFontSize,
                fontWeight: FontWeight.normal,
                color: isDark ? Colors.white70 : AppColors.textSecondaryLight,
              ),
            ),
            const SizedBox(height: 2),

            // 4. Date • Category (under the card)
            Text(
              categoryCode.isNotEmpty
                  ? '${_formatDateClean(sermon.date)} • $categoryCode'
                  : _formatDateClean(sermon.date),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: metaFontSize,
                fontWeight: FontWeight.w400,
                color: isDark ? Colors.white38 : Colors.grey[600],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSermonImage(Sermon sermon, bool isDark) {
    Widget placeholder = Container(
      color: AppColors.primaryGold.withValues(alpha: 0.15),
      child: const Icon(Icons.music_note, color: AppColors.primaryGold),
    );

    if (sermon.imageUrl == null || sermon.imageUrl!.isEmpty) {
      return placeholder;
    }
    if (sermon.imageUrl!.startsWith('http')) {
      return CachedNetworkImage(
        imageUrl: sermon.imageUrl!,
        cacheManager: CustomImageCacheManager.instance,
        fit: BoxFit.cover,
        alignment: Alignment.topCenter,
        memCacheWidth: 150,
        useOldImageOnUrlChange: true,
        fadeInDuration: Duration.zero,
        fadeOutDuration: Duration.zero,
        placeholder: (context, url) =>
            Container(color: AppColors.primaryGold.withValues(alpha: 0.15)),
        errorWidget: (context, url, error) => placeholder,
      );
    }
    return Image.asset(
      sermon.imageUrl!,
      fit: BoxFit.cover,
      errorBuilder: (context, error, stackTrace) => placeholder,
    );
  }

  void _showLockedMessage(BuildContext context, bool isDark) {
    final auth = ref.read(authChangeNotifierProvider);
    if (!auth.isAuthenticated) {
      AuthRequiredSheet.show(
        context,
        title: 'Sign In to Access',
        message: 'This message is reserved for church members and fellowship groups. Sign in with your account to listen.',
        featureIcon: Icons.lock_outline_rounded,
      );
      return;
    }
    showDialog(
      context: context,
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
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lock_outline, size: 48, color: Colors.grey),
            SizedBox(height: 16),
            Text(
              'This message is only available for Service Team members.',
              textAlign: TextAlign.center,
            ),
          ],
        ),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext),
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
}

