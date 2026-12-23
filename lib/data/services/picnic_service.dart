import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/constants/api_constants.dart';
import 'api_service.dart';

class PicnicService extends ChangeNotifier {
  static final PicnicService _instance = PicnicService._internal();
  factory PicnicService() => _instance;
  PicnicService._internal();

  final ApiService _api = ApiService();

  static const String _clientIdPrefKey = 'tcgc_picnic_client_id';
  static const String _displayNamePrefKey = 'tcgc_picnic_display_name';

  String? _clientId;
  String _displayName = '';
  bool _isLoading = false;
  bool _loadedOnce = false;
  int _timersSyncedAtMs = 0;
  Map<String, dynamic> _data = {};

  bool get isLoading => _isLoading;
  bool get hasLoaded => _loadedOnce;
  bool get isEnabled => _data['enabled'] == true;
  bool get modalEnabled => _data['modal_enabled'] != false;
  bool get isTreasureHuntLive =>
      (_data['games_enabled'] is Map) &&
      _data['games_enabled']['treasure_hunt'] == true;
  bool get isSwordDrillLive =>
      (_data['games_enabled'] is Map) &&
      _data['games_enabled']['sword_drill'] == true;
  bool get isTriviaLive =>
      (_data['games_enabled'] is Map) &&
      _data['games_enabled']['trivia'] == true;
  bool get isTranscriptQuizLive =>
      (_data['games_enabled'] is Map) &&
      _data['games_enabled']['transcript_quiz'] == true;
  bool get anyGameLive =>
      isTreasureHuntLive ||
      isSwordDrillLive ||
      isTriviaLive ||
      isTranscriptQuizLive;
  String get quizTitle =>
      (_data['quiz_title']?.toString().trim().isNotEmpty ?? false)
          ? _data['quiz_title'].toString().trim()
          : 'Picnic Word Quiz';
  int get quizPointsPerQuestion =>
      (_data['quiz_points_per_question'] as num?)?.toInt() ?? 10;
  int get quizDurationSeconds =>
      (_data['quiz_duration_seconds'] as num?)?.toInt() ?? 300;

  Map<String, dynamic>? _gameTimerRaw(String gameKey) {
    final timers = _data['game_timers'];
    if (timers is! Map) return null;
    final entry = timers[gameKey];
    return entry is Map ? Map<String, dynamic>.from(entry) : null;
  }

  int gameDurationSeconds(String gameKey) {
    final raw = _gameTimerRaw(gameKey);
    return (raw?['duration_seconds'] as num?)?.toInt() ?? 0;
  }

  int gameRemainingSeconds(String gameKey) {
    final raw = _gameTimerRaw(gameKey);
    if (raw == null) return 0;
    final dur = (raw['duration_seconds'] as num?)?.toInt() ?? 0;
    if (dur <= 0 || raw['expired'] == true) return 0;
    final serverRem = (raw['remaining_seconds'] as num?)?.toInt() ?? 0;
    if (serverRem <= 0 || _timersSyncedAtMs <= 0) return serverRem;
    final elapsedSec =
        ((DateTime.now().millisecondsSinceEpoch - _timersSyncedAtMs) / 1000)
            .floor();
    return (serverRem - elapsedSec).clamp(0, dur);
  }

  bool isGameExpired(String gameKey) {
    final dur = gameDurationSeconds(gameKey);
    if (dur <= 0) return false;
    final raw = _gameTimerRaw(gameKey);
    if (raw?['expired'] == true) return true;
    return gameRemainingSeconds(gameKey) <= 0;
  }
  String get title =>
      (_data['title']?.toString().trim().isNotEmpty ?? false)
          ? _data['title'].toString().trim()
          : 'Citygate Church Picnic Arena';
  String get subtitle => _data['subtitle']?.toString().trim() ?? '';
  String get eventDate => _data['event_date']?.toString().trim() ?? '';
  String get fieldGamesNote =>
      _data['field_games_note']?.toString().trim() ?? '';
  int get roundVersion => (_data['round_version'] as num?)?.toInt() ?? 1;

  String get myTeamId => _data['my_team_id']?.toString().trim() ?? '';
  String get myName =>
      (_data['my_name']?.toString().trim().isNotEmpty ?? false)
          ? _data['my_name'].toString().trim()
          : _displayName;
  int get myPoints => (_data['my_points'] as num?)?.toInt() ?? 0;
  int get myTriviaPoints => (_data['my_trivia_points'] as num?)?.toInt() ?? 0;
  int get myTreasurePoints =>
      (_data['my_treasure_points'] as num?)?.toInt() ?? 0;
  int get myDrillPoints => (_data['my_drill_points'] as num?)?.toInt() ?? 0;

  List<Map<String, dynamic>> get teams => _mapList(_data['teams']);
  List<Map<String, dynamic>> get treasures => _mapList(_data['treasures']);
  List<Map<String, dynamic>> get questions => _mapList(_data['questions']);
  List<Map<String, dynamic>> get drills => _mapList(_data['drills']);
  List<Map<String, dynamic>> get topPlayers => _mapList(_data['top_players']);
  List<Map<String, dynamic>> get recentBonuses =>
      _mapList(_data['recent_bonuses']);

  Map<String, dynamic>? get myTeam {
    final tid = myTeamId;
    if (tid.isEmpty) return null;
    for (final t in teams) {
      if (t['id']?.toString() == tid) return t;
    }
    return null;
  }

  Map<String, dynamic>? get leadingTeam => teams.isNotEmpty ? teams.first : null;

  List<Map<String, dynamic>> unfoundTreasuresForPage(String pageKey) {
    if (!isEnabled || !isTreasureHuntLive || isGameExpired('treasure_hunt')) {
      return const [];
    }
    final key = pageKey.trim().toLowerCase();
    return treasures
        .where(
          (t) =>
              t['is_active'] != false &&
              t['found_by_me'] != true &&
              (t['target_page']?.toString().trim().toLowerCase() ?? '') == key,
        )
        .toList();
  }

  int get unfoundTreasureCount =>
      (isTreasureHuntLive && !isGameExpired('treasure_hunt'))
          ? treasures
              .where((t) => t['is_active'] != false && t['found_by_me'] != true)
              .length
          : 0;

  List<Map<String, dynamic>> _mapList(dynamic raw) {
    if (raw is! List) return const [];
    return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<String> getOrCreateClientId() => _ensureClientId();

  Future<String> _ensureClientId() async {
    if (_clientId != null && _clientId!.isNotEmpty) return _clientId!;
    final prefs = await SharedPreferences.getInstance();
    var saved = prefs.getString(_clientIdPrefKey);
    if (saved == null || saved.isEmpty) {
      final rnd = Random().nextInt(999999);
      saved = 'app_${DateTime.now().millisecondsSinceEpoch}_$rnd';
      await prefs.setString(_clientIdPrefKey, saved);
    }
    _clientId = saved;
    _displayName = prefs.getString(_displayNamePrefKey) ?? '';
    return saved;
  }

  Future<void> setLocalDisplayName(String name) async {
    final clean = name.trim();
    if (clean.isEmpty) return;
    _displayName = clean;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_displayNamePrefKey, clean);
    notifyListeners();
  }

  Future<bool> fetchStatus({bool silent = false}) async {
    if (!silent) {
      _isLoading = true;
      notifyListeners();
    }
    try {
      final cid = await _ensureClientId();
      final res = await _api.get(
        '${ApiConstants.picnicStatus}?client_id=${Uri.encodeComponent(cid)}',
      );
      if (res.isSuccess) {
        _data = Map<String, dynamic>.from(res.data);
        _timersSyncedAtMs = DateTime.now().millisecondsSinceEpoch;
        _loadedOnce = true;
        _isLoading = false;
        notifyListeners();
        return true;
      }
    } catch (e) {
      debugPrint('PicnicService fetchStatus error: $e');
    }
    _isLoading = false;
    if (!silent) notifyListeners();
    return false;
  }

  Future<(bool ok, String message)> joinTeam(
    String teamId, {
    String? displayName,
  }) async {
    try {
      final cid = await _ensureClientId();
      if (displayName != null && displayName.trim().isNotEmpty) {
        await setLocalDisplayName(displayName);
      }
      final res = await _api.post(ApiConstants.picnicJoinTeam, {
        'team_id': teamId,
        'client_id': cid,
        if (_displayName.isNotEmpty) 'display_name': _displayName,
      });
      if (res.isSuccess) {
        _data = Map<String, dynamic>.from(res.data);
        _timersSyncedAtMs = DateTime.now().millisecondsSinceEpoch;
        notifyListeners();
        return (true, _data['message']?.toString() ?? 'Joined team!');
      }
      return (false, res.errorMessage ?? 'Could not join team.');
    } catch (e) {
      return (false, 'Network error: $e');
    }
  }

  Future<(bool ok, Map<String, dynamic>? answerResult, String? error)>
      submitTriviaAnswer(String questionId, int selectedIndex) async {
    try {
      final cid = await _ensureClientId();
      final res = await _api.post(ApiConstants.picnicAnswer, {
        'question_id': questionId,
        'selected_index': selectedIndex,
        'client_id': cid,
        if (myTeamId.isNotEmpty) 'team_id': myTeamId,
        if (_displayName.isNotEmpty) 'display_name': _displayName,
      });
      if (res.isSuccess) {
        final map = Map<String, dynamic>.from(res.data);
        final ans = map['answer_result'] is Map
            ? Map<String, dynamic>.from(map['answer_result'] as Map)
            : null;
        _data = map;
        _timersSyncedAtMs = DateTime.now().millisecondsSinceEpoch;
        notifyListeners();
        return (true, ans, null);
      }
      return (false, null, res.errorMessage ?? 'Could not submit answer.');
    } catch (e) {
      return (false, null, 'Network error: $e');
    }
  }

  Future<(bool ok, Map<String, dynamic>? claimResult, String? error)>
      claimTreasure(
    String treasureId, {
    String? teamId,
    String? displayName,
  }) async {
    try {
      final cid = await _ensureClientId();
      if (displayName != null && displayName.trim().isNotEmpty) {
        await setLocalDisplayName(displayName);
      }
      final tid = (teamId != null && teamId.isNotEmpty) ? teamId : myTeamId;
      final res = await _api.post(ApiConstants.picnicClaimTreasure, {
        'treasure_id': treasureId,
        'client_id': cid,
        if (tid.isNotEmpty) 'team_id': tid,
        if (_displayName.isNotEmpty) 'display_name': _displayName,
      });
      if (res.isSuccess) {
        final map = Map<String, dynamic>.from(res.data);
        final claim = map['claim_result'] is Map
            ? Map<String, dynamic>.from(map['claim_result'] as Map)
            : null;
        _data = map;
        _timersSyncedAtMs = DateTime.now().millisecondsSinceEpoch;
        notifyListeners();
        return (true, claim, null);
      }
      return (false, null, res.errorMessage ?? 'Could not claim treasure.');
    } catch (e) {
      return (false, null, 'Network error: $e');
    }
  }

  Future<(bool ok, Map<String, dynamic>? drillResult, String? error)>
      submitSwordDrill(
    String drillId,
    List<String> arrangedWords,
    int elapsedMs,
  ) async {
    try {
      final cid = await _ensureClientId();
      final res = await _api.post(ApiConstants.picnicSwordDrill, {
        'drill_id': drillId,
        'arranged_words': arrangedWords,
        'elapsed_ms': elapsedMs,
        'client_id': cid,
        if (myTeamId.isNotEmpty) 'team_id': myTeamId,
        if (_displayName.isNotEmpty) 'display_name': _displayName,
      });
      if (res.isSuccess) {
        final map = Map<String, dynamic>.from(res.data);
        final drill = map['drill_result'] is Map
            ? Map<String, dynamic>.from(map['drill_result'] as Map)
            : null;
        _data = map;
        _timersSyncedAtMs = DateTime.now().millisecondsSinceEpoch;
        notifyListeners();
        return (true, drill, null);
      }
      return (false, null, res.errorMessage ?? 'Could not submit Sword Drill.');
    } catch (e) {
      return (false, null, 'Network error: $e');
    }
  }
}
