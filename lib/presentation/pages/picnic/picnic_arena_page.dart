import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/theme/app_colors.dart';
import '../../../data/services/picnic_service.dart';
import '../../widgets/custom_app_bar.dart';

class PicnicArenaPage extends StatefulWidget {
  final int initialTab;
  const PicnicArenaPage({super.key, this.initialTab = 0});

  @override
  State<PicnicArenaPage> createState() => _PicnicArenaPageState();
}

class _PicnicArenaPageState extends State<PicnicArenaPage>
    with SingleTickerProviderStateMixin {
  final PicnicService _picnic = PicnicService();
  late final TabController _tabController;
  Timer? _pollTimer;
  int _questionIdx = 0;
  int _drillIdx = 0;
  final Map<String, List<int>> _drillSelections = {};
  final Map<String, int> _drillElapsedMs = {};
  final Stopwatch _drillWatch = Stopwatch();
  Timer? _drillUiTimer;
  Timer? _roundClockTimer;
  bool _isSubmitting = false;

  List<int> _wordsForDrill(String did) =>
      _drillSelections.putIfAbsent(did, () => <int>[]);

  int _totalElapsedForDrill(String did) =>
      (_drillElapsedMs[did] ?? 0) + _drillWatch.elapsedMilliseconds;

  void _commitCurrentDrillWatch() {
    final drills = _picnic.drills;
    if (drills.isEmpty) return;
    final cur = drills[_drillIdx.clamp(0, drills.length - 1)];
    final did = cur['id']?.toString() ?? '';
    if (did.isNotEmpty && _drillWatch.elapsedMilliseconds > 0) {
      _drillElapsedMs[did] =
          (_drillElapsedMs[did] ?? 0) + _drillWatch.elapsedMilliseconds;
    }
    _drillWatch.reset();
  }

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 4,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 3),
    );
    _tabController.addListener(_onTabChanged);
    _picnic.fetchStatus().then((_) {
      if (mounted) _syncDrillTimer();
    });
    _pollTimer = Timer.periodic(const Duration(seconds: 12), (_) {
      if (mounted) _picnic.fetchStatus(silent: true);
    });
    _roundClockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final hasTicker = ['treasure_hunt', 'sword_drill', 'trivia'].any(
        (k) => _picnic.gameDurationSeconds(k) > 0 && !_picnic.isGameExpired(k),
      );
      if (hasTicker) setState(() {});
    });
  }

  void _onTabChanged() {
    _syncDrillTimer();
  }

  void _syncDrillTimer() {
    final drills = _picnic.drills;
    final onDrillTab = _tabController.index == 1;
    if (!onDrillTab || !_picnic.isSwordDrillLive || drills.isEmpty) {
      _drillWatch.stop();
      _drillUiTimer?.cancel();
      return;
    }
    final safeIdx = _drillIdx.clamp(0, drills.length - 1);
    final solved = drills[safeIdx]['already_solved'] == true;
    if (solved) {
      _drillWatch.stop();
      _drillUiTimer?.cancel();
    } else {
      if (!_drillWatch.isRunning) {
        _drillWatch.start();
      }
      _drillUiTimer?.cancel();
      _drillUiTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
        if (mounted && _tabController.index == 1 && _drillWatch.isRunning) {
          setState(() {});
        }
      });
    }
  }

  void _selectDrill(int idx) {
    _commitCurrentDrillWatch();
    setState(() {
      _drillIdx = idx;
    });
    _syncDrillTimer();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _roundClockTimer?.cancel();
    _drillUiTimer?.cancel();
    _drillWatch.stop();
    _tabController.removeListener(_onTabChanged);
    _tabController.dispose();
    super.dispose();
  }

  Color _parseColor(String? hex) {
    final clean = (hex ?? '#D97706').replaceAll('#', '');
    final val = int.tryParse(clean, radix: 16);
    if (val == null) return AppColors.primaryGold;
    return Color(0xFF000000 | val);
  }

  Future<void> _showTeamPickerSheet() async {
    final nameCtrl = TextEditingController(text: _picnic.myName);
    String selectedId = _picnic.myTeamId;
    if (selectedId.isEmpty && _picnic.teams.isNotEmpty) {
      selectedId = _picnic.teams.first['id']?.toString() ?? '';
    }

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final isDark = Theme.of(ctx).brightness == Brightness.dark;
          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(ctx).viewInsets.bottom,
            ),
            child: Container(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(ctx).size.height * 0.85,
              ),
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF181A1F) : Colors.white,
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(24)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.grey.withValues(alpha: 0.4),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Pick Your Picnic Team',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: nameCtrl,
                    textCapitalization: TextCapitalization.words,
                    decoration: InputDecoration(
                      labelText: 'Your Display Name (optional)',
                      hintText: 'e.g. Sister Grace',
                      prefixIcon: const Icon(Icons.person_outline),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Flexible(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: _picnic.teams.map((t) {
                          final tid = t['id']?.toString() ?? '';
                          final color = _parseColor(t['color_hex']?.toString());
                          final active = tid == selectedId;
                          return GestureDetector(
                            onTap: () => setModalState(() => selectedId = tid),
                            child: Container(
                              margin: const EdgeInsets.only(bottom: 8),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 11,
                              ),
                              decoration: BoxDecoration(
                                color: active
                                    ? color.withValues(alpha: 0.14)
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: active
                                      ? color
                                      : Colors.grey.withValues(alpha: 0.3),
                                  width: active ? 2 : 1,
                                ),
                              ),
                              child: Row(
                                children: [
                                  Text(
                                    t['emoji']?.toString() ?? '🏆',
                                    style: const TextStyle(fontSize: 22),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      t['name']?.toString() ?? '',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 15,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    '${t['total_points'] ?? 0} pts',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w800,
                                      color: color,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF1F6E4A),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    onPressed: selectedId.isEmpty
                        ? null
                        : () async {
                            HapticFeedback.mediumImpact();
                            final (ok, msg) = await _picnic.joinTeam(
                              selectedId,
                              displayName: nameCtrl.text,
                            );
                            if (ctx.mounted) Navigator.pop(ctx);
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(msg),
                                  backgroundColor:
                                      ok ? const Color(0xFF1F6E4A) : Colors.red,
                                ),
                              );
                            }
                          },
                    child: const Text(
                      'Confirm Team',
                      style:
                          TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  String _formatRoundCountdown(int sec) {
    final s = sec < 0 ? 0 : sec;
    final m = s ~/ 60;
    final r = s % 60;
    return '${m.toString().padLeft(2, '0')}:${r.toString().padLeft(2, '0')}';
  }

  Widget _buildGameTimerBanner(String gameKey, bool isDark) {
    final dur = _picnic.gameDurationSeconds(gameKey);
    if (dur <= 0) return const SizedBox.shrink();
    final expired = _picnic.isGameExpired(gameKey);
    final rem = _picnic.gameRemainingSeconds(gameKey);
    final Color accent = expired || rem <= 15
        ? Colors.redAccent
        : (rem <= 60 ? Colors.orange : const Color(0xFF1F6E4A));

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: isDark ? 0.2 : 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.65)),
      ),
      child: Row(
        children: [
          Icon(
            expired ? Icons.timer_off_rounded : Icons.timer_rounded,
            size: 18,
            color: accent,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              expired
                  ? "Time's Up! Wait for the host to start the next round."
                  : 'Time Remaining: ${_formatRoundCountdown(rem)}',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
                color: isDark ? Colors.white : accent,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _answerQuestion(Map<String, dynamic> q, int optionIndex) async {
    if (_isSubmitting ||
        q['already_answered'] == true ||
        _picnic.isGameExpired('trivia')) {
      return;
    }
    if (_picnic.myTeamId.isEmpty) {
      await _showTeamPickerSheet();
      if (_picnic.myTeamId.isEmpty || !mounted) return;
    }

    setState(() => _isSubmitting = true);
    HapticFeedback.selectionClick();
    final (ok, res, err) = await _picnic.submitTriviaAnswer(
      q['id']?.toString() ?? '',
      optionIndex,
    );
    if (!mounted) return;
    setState(() => _isSubmitting = false);

    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(err ?? 'Error submitting answer')),
      );
      return;
    }
    final correct = res?['is_correct'] == true;
    final pts = (res?['points_earned'] as num?)?.toInt() ?? 0;
    HapticFeedback.mediumImpact();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          correct
              ? '🎉 Correct! +$pts pts added to you & ${_picnic.myTeam?['name'] ?? 'your team'}!'
              : 'Not quite! Keep going for the next question.',
        ),
        backgroundColor: correct ? const Color(0xFF1F6E4A) : Colors.redAccent,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return ListenableBuilder(
      listenable: _picnic,
      builder: (context, _) {
        final myTeam = _picnic.myTeam;
        final myTeamColor = _parseColor(myTeam?['color_hex']?.toString());
        return Scaffold(
          backgroundColor:
              isDark ? const Color(0xFF0E1311) : const Color(0xFFF6FBF8),
          appBar: CustomAppBar(
            title: 'Church Picnic Arena',
            showBackButton: true,
            lightBackground: !isDark,
          ),
          body: Column(
            children: [
              // Festive Top Team Banner
              Container(
                margin: const EdgeInsets.fromLTRB(16, 6, 16, 8),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFF143D29), Color(0xFF1F6E4A)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: AppColors.primaryGold.withValues(alpha: 0.65),
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.14),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: myTeam != null
                              ? myTeamColor
                              : AppColors.primaryGold,
                          width: 2,
                        ),
                      ),
                      child: Center(
                        child: Text(
                          myTeam?['emoji']?.toString() ?? '🧺',
                          style: const TextStyle(fontSize: 22),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            myTeam != null
                                ? '${myTeam['name']} • Rank #${myTeam['rank'] ?? '-'}'
                                : 'Join a Picnic Team!',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 14.5,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _picnic.isTreasureHuntLive
                                ? 'Your Score: ${_picnic.myPoints} pts • ${_picnic.unfoundTreasureCount} hidden treasures left'
                                : 'Your Score: ${_picnic.myPoints} pts • Games unlock live by host',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.82),
                              fontSize: 11.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                    TextButton(
                      style: TextButton.styleFrom(
                        backgroundColor: AppColors.primaryGold,
                        foregroundColor: Colors.black,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                        ),
                      ),
                      onPressed: _showTeamPickerSheet,
                      child: Text(
                        myTeam != null ? 'Team' : 'Join',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // Tabs
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.06)
                      : Colors.black.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: TabBar(
                  controller: _tabController,
                  indicator: BoxDecoration(
                    color: const Color(0xFF1F6E4A),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  indicatorSize: TabBarIndicatorSize.tab,
                  dividerColor: Colors.transparent,
                  labelColor: Colors.white,
                  unselectedLabelColor:
                      isDark ? Colors.white70 : Colors.black87,
                  labelStyle: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 11.5,
                  ),
                  tabs: [
                    Tab(text: _picnic.isTreasureHuntLive ? '🟢 Hunt' : '🔒 Hunt'),
                    Tab(text: _picnic.isSwordDrillLive ? '⚡ Drill' : '🔒 Drill'),
                    Tab(text: _picnic.isTriviaLive ? '🟢 Trivia' : '🔒 Trivia'),
                    const Tab(text: '🏆 Scores'),
                  ],
                ),
              ),
              const SizedBox(height: 8),

              Expanded(
                child: TabBarView(
                  controller: _tabController,
                  children: [
                    _buildTreasureHuntTab(isDark),
                    _buildSwordDrillTab(isDark),
                    _buildTriviaTab(isDark),
                    _buildLeaderboardTab(isDark),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildGameLockedCard(bool isDark, String title, String subtitle, String emoji) {
    return RefreshIndicator(
      onRefresh: () => _picnic.fetchStatus(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 36, 20, 32),
        children: [
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF171D1A) : Colors.white,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: AppColors.primaryGold.withValues(alpha: 0.45),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(emoji, style: const TextStyle(fontSize: 44)),
                const SizedBox(height: 12),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  subtitle,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13.5,
                    color: isDark ? Colors.white70 : Colors.black54,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 18),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1F6E4A),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 11,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: () => _picnic.fetchStatus(),
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text(
                    'Check If Started',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTreasureHuntTab(bool isDark) {
    if (!_picnic.isTreasureHuntLive) {
      return _buildGameLockedCard(
        isDark,
        'Treasure Hunt Has Not Started Yet',
        'Pick your Picnic team above while you wait! Once the host announces Treasure Hunt, clues and glowing treasures will unlock automatically across the app.',
        '🔍🔒',
      );
    }
    final treasures = _picnic.treasures;
    return RefreshIndicator(
      onRefresh: () => _picnic.fetchStatus(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
        children: [
          _buildGameTimerBanner('treasure_hunt', isDark),
          Container(
            padding: const EdgeInsets.all(14),
            margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(
              color: AppColors.primaryGold.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: AppColors.primaryGold.withValues(alpha: 0.45),
              ),
            ),
            child: Row(
              children: [
                const Text('⚡', style: TextStyle(fontSize: 24)),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Follow the clues below, explore the Citygate app tabs, and tap each glowing treasure you spot! Top 3 First-Finders get huge speed bonus points.',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white : const Color(0xFF2B2108),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (treasures.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: Center(
                child: Text(
                  'No hidden treasures dropped yet. Stay tuned!',
                  style: TextStyle(fontSize: 14, color: Colors.grey),
                ),
              ),
            ),
          ...treasures.map((tr) {
            final found = tr['found_by_me'] == true;
            final basePts = (tr['base_points'] as num?)?.toInt() ?? 30;
            final bonusPts = (tr['first_finder_bonus'] as num?)?.toInt() ?? 70;
            final slotsLeft = (tr['bonus_slots_left'] as num?)?.toInt() ?? 0;
            final totalFinders = (tr['total_finders'] as num?)?.toInt() ?? 0;
            final firstFinders = (tr['first_finders'] as List? ?? [])
                .whereType<Map>()
                .toList();

            return Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF171D1A) : Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: found
                      ? const Color(0xFF22C55E).withValues(alpha: 0.6)
                      : AppColors.primaryGold.withValues(alpha: 0.35),
                  width: 1.3,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.05),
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
                        tr['emoji']?.toString() ?? '🎁',
                        style: const TextStyle(fontSize: 28),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              tr['title']?.toString() ?? 'Hidden Treasure',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 15,
                              ),
                            ),
                            Text(
                              '$basePts pts base • up to +$bonusPts Speed Bonus',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: const Color(0xFFB8922E),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: found
                              ? const Color(0xFF22C55E).withValues(alpha: 0.16)
                              : (slotsLeft > 0
                                  ? Colors.orange.withValues(alpha: 0.16)
                                  : Colors.grey.withValues(alpha: 0.15)),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          found
                              ? '✅ #${tr['my_rank'] ?? 1} (+${tr['my_points_earned'] ?? 0})'
                              : (slotsLeft > 0
                                  ? '⚡ $slotsLeft Speed Left'
                                  : '🔎 $totalFinders Found'),
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: found
                                ? const Color(0xFF16A34A)
                                : (slotsLeft > 0
                                    ? Colors.deepOrange
                                    : Colors.grey),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.05)
                          : const Color(0xFFF3F7F4),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      'Clue: "${tr['clue'] ?? ''}"',
                      style: TextStyle(
                        fontStyle: FontStyle.italic,
                        fontSize: 13,
                        color: isDark ? Colors.white.withValues(alpha: 0.9) : Colors.black87,
                      ),
                    ),
                  ),
                  if (firstFinders.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: firstFinders.map((f) {
                        return Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.primaryGold.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            '#${f['rank']} ${f['team_emoji'] ?? ''} ${f['name']} (+${f['points_earned']})',
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ],
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildTriviaTab(bool isDark) {
    if (!_picnic.isTriviaLive) {
      return _buildGameLockedCard(
        isDark,
        'Bible Trivia Has Not Started Yet',
        'Join your team and stay ready! Trivia questions unlock right here as soon as the host starts the Bible Trivia round.',
        '❓🔒',
      );
    }
    final questions = _picnic.questions;
    if (questions.isEmpty) {
      return const Center(
        child: Text(
          'No trivia questions active right now.',
          style: TextStyle(color: Colors.grey),
        ),
      );
    }
    final safeIdx = _questionIdx.clamp(0, questions.length - 1);
    final q = questions[safeIdx];
    final options = (q['options'] as List? ?? []).map((e) => e.toString()).toList();
    final answered = q['already_answered'] == true;
    final mySelected = (q['my_selected_index'] as num?)?.toInt();
    final correctIdx = (q['correct_index'] as num?)?.toInt();
    final reference = q['reference']?.toString() ?? '';
    final triviaExpired = _picnic.isGameExpired('trivia');

    return RefreshIndicator(
      onRefresh: () => _picnic.fetchStatus(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
        children: [
          _buildGameTimerBanner('trivia', isDark),
          // Question Number Pills
          SizedBox(
            height: 36,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: questions.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (_, idx) {
                final item = questions[idx];
                final isCurr = idx == safeIdx;
                final done = item['already_answered'] == true;
                final right = item['my_is_correct'] == true;
                return GestureDetector(
                  onTap: () => setState(() => _questionIdx = idx),
                  child: Container(
                    width: 36,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: isCurr
                          ? const Color(0xFF1F6E4A)
                          : (done
                              ? (right
                                  ? const Color(0xFF22C55E).withValues(alpha: 0.25)
                                  : Colors.redAccent.withValues(alpha: 0.22))
                              : (isDark
                                  ? Colors.white.withValues(alpha: 0.08)
                                  : Colors.black.withValues(alpha: 0.06))),
                      borderRadius: BorderRadius.circular(10),
                      border: isCurr
                          ? Border.all(color: AppColors.primaryGold, width: 1.5)
                          : null,
                    ),
                    child: Text(
                      '${idx + 1}',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        color: isCurr
                            ? Colors.white
                            : (isDark ? Colors.white : Colors.black87),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 12),

          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF171D1A) : Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: AppColors.primaryGold.withValues(alpha: 0.35),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'QUESTION ${safeIdx + 1} OF ${questions.length}',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: const Color(0xFFB8922E),
                        letterSpacing: 0.5,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.primaryGold.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '+${q['points'] ?? 20} pts',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  q['question']?.toString() ?? '',
                  style: const TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 16),
                ...List.generate(options.length, (i) {
                  final isSelected = answered && mySelected == i;
                  final isRightOption = answered && correctIdx == i;
                  Color borderCol = Colors.grey.withValues(alpha: 0.3);
                  Color fillCol = Colors.transparent;
                  if (answered) {
                    if (isRightOption) {
                      borderCol = const Color(0xFF22C55E);
                      fillCol = const Color(0xFF22C55E).withValues(alpha: 0.16);
                    } else if (isSelected) {
                      borderCol = Colors.redAccent;
                      fillCol = Colors.redAccent.withValues(alpha: 0.14);
                    }
                  }
                  return GestureDetector(
                    onTap: (answered || _isSubmitting || triviaExpired)
                        ? null
                        : () => _answerQuestion(q, i),
                    child: Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 13,
                      ),
                      decoration: BoxDecoration(
                        color: fillCol,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: borderCol,
                          width: (isRightOption || isSelected) ? 2 : 1,
                        ),
                      ),
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 13,
                            backgroundColor: isRightOption
                                ? const Color(0xFF22C55E)
                                : (isSelected
                                    ? Colors.redAccent
                                    : AppColors.primaryGold.withValues(alpha: 0.2)),
                            child: Text(
                              String.fromCharCode(65 + i),
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: (isRightOption || isSelected)
                                    ? Colors.white
                                    : (isDark ? Colors.white : Colors.black87),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              options[i],
                              style: const TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (isRightOption)
                            const Icon(Icons.check_circle,
                                color: Color(0xFF22C55E), size: 20),
                          if (isSelected && !isRightOption)
                            const Icon(Icons.cancel,
                                color: Colors.redAccent, size: 20),
                        ],
                      ),
                    ),
                  );
                }),
                if (answered && reference.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    '📖 Reference: $reference',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFFB8922E),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    TextButton.icon(
                      onPressed: safeIdx > 0
                          ? () => setState(() => _questionIdx--)
                          : null,
                      icon: const Icon(Icons.chevron_left),
                      label: const Text('Previous'),
                    ),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF1F6E4A),
                        foregroundColor: Colors.white,
                      ),
                      onPressed: safeIdx < questions.length - 1
                          ? () => setState(() => _questionIdx++)
                          : () => _tabController.animateTo(3),
                      icon: Icon(
                        safeIdx < questions.length - 1
                            ? Icons.chevron_right
                            : Icons.emoji_events_outlined,
                      ),
                      label: Text(
                        safeIdx < questions.length - 1
                            ? 'Next'
                            : 'View Standings',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _submitSwordDrill(Map<String, dynamic> d) async {
    if (_isSubmitting ||
        d['already_solved'] == true ||
        _picnic.isGameExpired('sword_drill')) {
      return;
    }
    final did = d['id']?.toString() ?? '';
    final shuffled = (d['shuffled_words'] as List? ?? [])
        .map((e) => e.toString())
        .toList();
    final selectedIndices = _wordsForDrill(did);
    if (selectedIndices.length != shuffled.length) return;

    if (_picnic.myTeamId.isEmpty) {
      await _showTeamPickerSheet();
      if (_picnic.myTeamId.isEmpty || !mounted) return;
    }

    final arranged = selectedIndices.map((i) => shuffled[i]).toList();
    final elapsedMs = _totalElapsedForDrill(did);
    setState(() => _isSubmitting = true);
    HapticFeedback.selectionClick();
    final (ok, res, err) = await _picnic.submitSwordDrill(
      did,
      arranged,
      elapsedMs,
    );
    if (!mounted) return;
    setState(() => _isSubmitting = false);

    if (!ok || res == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(err ?? 'Error submitting Sword Drill')),
      );
      return;
    }

    if (res['is_correct'] == true) {
      _drillWatch.stop();
      _drillWatch.reset();
      _drillUiTimer?.cancel();
      _drillSelections.remove(did);
      _drillElapsedMs.remove(did);
      final pts = (res['points_earned'] as num?)?.toInt() ?? 0;
      final bonus = (res['speed_bonus'] as num?)?.toInt() ?? 0;
      final secText = (elapsedMs / 1000.0).toStringAsFixed(1);
      HapticFeedback.heavyImpact();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            bonus > 0
                ? '⚡ Solved in ${secText}s! +$pts pts (includes +$bonus speed bonus)!'
                : '🎉 Verse solved! +$pts pts for ${_picnic.myTeam?['name'] ?? 'your team'}!',
          ),
          backgroundColor: const Color(0xFF1F6E4A),
          duration: const Duration(seconds: 3),
        ),
      );
    } else {
      HapticFeedback.vibrate();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Not quite right yet — tap any word to rearrange!'),
          backgroundColor: Colors.redAccent,
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _submitAllReadySwordDrills() async {
    if (_isSubmitting || _picnic.isGameExpired('sword_drill')) return;
    _commitCurrentDrillWatch();
    final drills = _picnic.drills;
    final readyDrills = <Map<String, dynamic>>[];
    for (final d in drills) {
      if (d['already_solved'] == true) continue;
      final did = d['id']?.toString() ?? '';
      final shuffled = (d['shuffled_words'] as List? ?? [])
          .map((e) => e.toString())
          .toList();
      final picked = _wordsForDrill(did);
      if (shuffled.isNotEmpty && picked.length == shuffled.length) {
        readyDrills.add(d);
      }
    }
    if (readyDrills.isEmpty) return;

    if (_picnic.myTeamId.isEmpty) {
      await _showTeamPickerSheet();
      if (_picnic.myTeamId.isEmpty || !mounted) return;
    }

    setState(() => _isSubmitting = true);
    int solvedCount = 0;
    int wrongCount = 0;
    int totalEarned = 0;
    int? firstWrongIdx;

    for (final d in readyDrills) {
      final did = d['id']?.toString() ?? '';
      final shuffled = (d['shuffled_words'] as List? ?? [])
          .map((e) => e.toString())
          .toList();
      final picked = _wordsForDrill(did);
      final arranged = picked.map((i) => shuffled[i]).toList();
      final elapsedMs = (_drillElapsedMs[did] ?? 8000).clamp(1000, 300000);

      final (ok, res, _) = await _picnic.submitSwordDrill(
        did,
        arranged,
        elapsedMs,
      );
      if (ok && res != null && res['is_correct'] == true) {
        solvedCount++;
        totalEarned += (res['points_earned'] as num?)?.toInt() ?? 0;
        _drillSelections.remove(did);
        _drillElapsedMs.remove(did);
      } else {
        wrongCount++;
        firstWrongIdx ??= drills.indexWhere((x) => x['id']?.toString() == did);
      }
    }

    if (!mounted) return;
    setState(() {
      _isSubmitting = false;
      if (firstWrongIdx != null && firstWrongIdx >= 0) {
        _drillIdx = firstWrongIdx;
      }
    });
    _syncDrillTimer();

    HapticFeedback.heavyImpact();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          wrongCount == 0
              ? '🎉 Submitted $solvedCount verse${solvedCount == 1 ? '' : 's'}! +$totalEarned pts for ${_picnic.myTeam?['name'] ?? 'your team'}!'
              : '⚡ Solved $solvedCount verse(s) (+$totalEarned pts). $wrongCount verse(s) need rearranging!',
        ),
        backgroundColor:
            wrongCount == 0 ? const Color(0xFF1F6E4A) : Colors.deepOrange,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  Widget _buildSwordDrillTab(bool isDark) {
    if (!_picnic.isSwordDrillLive) {
      return _buildGameLockedCard(
        isDark,
        'Sword Drill Has Not Started Yet',
        'Get your fingers ready! Shuffled Bible verses will unlock with the live speed stopwatch when the host starts Sword Drill.',
        '⚡🔒',
      );
    }
    final drills = _picnic.drills;
    if (drills.isEmpty) {
      return const Center(
        child: Text(
          'No Sword Drill verses active right now.',
          style: TextStyle(color: Colors.grey),
        ),
      );
    }

    final safeIdx = _drillIdx.clamp(0, drills.length - 1);
    final d = drills[safeIdx];
    final did = d['id']?.toString() ?? '';
    final shuffled = (d['shuffled_words'] as List? ?? [])
        .map((e) => e.toString())
        .toList();
    final selectedWords = _wordsForDrill(did);
    final solved = d['already_solved'] == true;
    final reference = d['reference']?.toString() ?? 'Bible Verse';
    final hint = d['hint']?.toString() ?? '';
    final verseText = d['verse_text']?.toString() ?? '';
    final basePts = (d['base_points'] as num?)?.toInt() ?? 25;
    final maxBonus = (d['speed_bonus_max'] as num?)?.toInt() ?? 25;
    final elapsedSec = (_totalElapsedForDrill(did) / 1000.0).toStringAsFixed(1);
    final drillExpired = _picnic.isGameExpired('sword_drill');

    int readyCount = 0;
    int unsolvedCount = 0;
    for (final item in drills) {
      if (item['already_solved'] == true) continue;
      unsolvedCount++;
      final id = item['id']?.toString() ?? '';
      final words = (item['shuffled_words'] as List? ?? []);
      if (words.isNotEmpty && _wordsForDrill(id).length == words.length) {
        readyCount++;
      }
    }

    return RefreshIndicator(
      onRefresh: () => _picnic.fetchStatus(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
        children: [
          _buildGameTimerBanner('sword_drill', isDark),
          // Drill selector pills
          SizedBox(
            height: 36,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: drills.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (_, idx) {
                final item = drills[idx];
                final itemId = item['id']?.toString() ?? '';
                final isCurr = idx == safeIdx;
                final done = item['already_solved'] == true;
                final hasDraft = !done && _wordsForDrill(itemId).isNotEmpty;
                return GestureDetector(
                  onTap: () => _selectDrill(idx),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: isCurr
                          ? const Color(0xFF1F6E4A)
                          : (done
                              ? const Color(0xFF22C55E).withValues(alpha: 0.25)
                              : (hasDraft
                                  ? AppColors.primaryGold.withValues(alpha: 0.22)
                                  : (isDark
                                      ? Colors.white.withValues(alpha: 0.08)
                                      : Colors.black.withValues(alpha: 0.06)))),
                      borderRadius: BorderRadius.circular(10),
                      border: isCurr
                          ? Border.all(color: AppColors.primaryGold, width: 1.5)
                          : null,
                    ),
                    child: Text(
                      done
                          ? '✅ #${idx + 1}'
                          : (hasDraft ? '📝 #${idx + 1}' : '⚡ #${idx + 1}'),
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 12,
                        color: isCurr
                            ? Colors.white
                            : (isDark ? Colors.white : Colors.black87),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 12),

          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF171D1A) : Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: solved
                    ? const Color(0xFF22C55E)
                    : AppColors.primaryGold.withValues(alpha: 0.45),
                width: solved ? 1.6 : 1.1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1F6E4A).withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '📖 $reference',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: isDark ? const Color(0xFF86EFAC) : const Color(0xFF14532D),
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.primaryGold.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        solved
                            ? '✅ +${d['my_points_earned'] ?? basePts} pts'
                            : '⏱ ${elapsedSec}s • Up to ${basePts + maxBonus} pts',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
                if (hint.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Hint: $hint',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontStyle: FontStyle.italic,
                      color: isDark ? Colors.white70 : Colors.black54,
                    ),
                  ),
                ],
                const SizedBox(height: 14),

                if (solved) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFF22C55E).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: const Color(0xFF22C55E).withValues(alpha: 0.4),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '"$verseText"',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            height: 1.35,
                          ),
                        ),
                        if (d['my_elapsed_ms'] != null) ...[
                          const SizedBox(height: 6),
                          Text(
                            'Completed in ${(((d['my_elapsed_ms'] as num).toDouble()) / 1000.0).toStringAsFixed(1)}s',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF16A34A),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ] else ...[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Your Verse Order:',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (selectedWords.isNotEmpty)
                        GestureDetector(
                          onTap: () => setState(() => _drillSelections[did] = []),
                          child: const Text(
                            'Clear',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Colors.redAccent,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    constraints: const BoxConstraints(minHeight: 74),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.04)
                          : const Color(0xFFF3F7F4),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: AppColors.primaryGold.withValues(alpha: 0.35),
                      ),
                    ),
                    child: selectedWords.isEmpty
                        ? Center(
                            child: Text(
                              'Tap the shuffled words below in exact verse order...',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: isDark ? Colors.white54 : Colors.black45,
                              ),
                            ),
                          )
                        : Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: List.generate(selectedWords.length,
                                (pos) {
                              final wordIdx = selectedWords[pos];
                              return GestureDetector(
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  setState(
                                    () => _wordsForDrill(did).removeAt(pos),
                                  );
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF1F6E4A),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    shuffled[wordIdx],
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                ),
                              );
                            }),
                          ),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Word Tiles (Tap to place):',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: List.generate(shuffled.length, (i) {
                      final used = selectedWords.contains(i);
                      return GestureDetector(
                        onTap: used
                            ? null
                            : () {
                                HapticFeedback.selectionClick();
                                setState(() => _wordsForDrill(did).add(i));
                              },
                        child: AnimatedOpacity(
                          duration: const Duration(milliseconds: 150),
                          opacity: used ? 0.25 : 1.0,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.08)
                                  : Colors.white,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: AppColors.primaryGold
                                    .withValues(alpha: 0.55),
                              ),
                            ),
                            child: Text(
                              shuffled[i],
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 14,
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primaryGold,
                        foregroundColor: Colors.black,
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed: (!_isSubmitting &&
                              !drillExpired &&
                              selectedWords.length == shuffled.length)
                          ? () => _submitSwordDrill(d)
                          : null,
                      icon: const Icon(Icons.bolt_rounded),
                      label: Text(
                        selectedWords.length == shuffled.length
                            ? 'Submit This Verse!'
                            : 'Select all ${shuffled.length} words (${selectedWords.length}/${shuffled.length})',
                        style: const TextStyle(fontWeight: FontWeight.w900),
                      ),
                    ),
                  ),
                ],
                if (readyCount > 0) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF1F6E4A),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed: (_isSubmitting || drillExpired)
                          ? null
                          : _submitAllReadySwordDrills,
                      icon: const Icon(Icons.done_all_rounded),
                      label: Text(
                        'Submit Entire Game ($readyCount/$unsolvedCount Ready)',
                        style: const TextStyle(fontWeight: FontWeight.w900),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    TextButton.icon(
                      onPressed:
                          safeIdx > 0 ? () => _selectDrill(safeIdx - 1) : null,
                      icon: const Icon(Icons.chevron_left),
                      label: const Text('Prev'),
                    ),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF1F6E4A),
                        foregroundColor: Colors.white,
                      ),
                      onPressed: safeIdx < drills.length - 1
                          ? () => _selectDrill(safeIdx + 1)
                          : () => _tabController.animateTo(3),
                      icon: Icon(
                        safeIdx < drills.length - 1
                            ? Icons.chevron_right
                            : Icons.emoji_events_outlined,
                      ),
                      label: Text(
                        safeIdx < drills.length - 1 ? 'Next Verse' : 'Standings',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLeaderboardTab(bool isDark) {
    final teams = _picnic.teams;
    final topPlayers = _picnic.topPlayers;
    final bonuses = _picnic.recentBonuses;
    final maxPts = teams.isNotEmpty
        ? ((teams.first['total_points'] as num?)?.toInt() ?? 1).clamp(1, 999999)
        : 1;

    return RefreshIndicator(
      onRefresh: () => _picnic.fetchStatus(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
        children: [
          if (_picnic.fieldGamesNote.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFF1F6E4A).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: const Color(0xFF1F6E4A).withValues(alpha: 0.35),
                ),
              ),
              child: Text(
                _picnic.fieldGamesNote,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: isDark ? Colors.white : const Color(0xFF123826),
                ),
              ),
            ),

          ...teams.map((t) {
            final color = _parseColor(t['color_hex']?.toString());
            final total = (t['total_points'] as num?)?.toInt() ?? 0;
            final rank = (t['rank'] as num?)?.toInt() ?? 1;
            final ratio = (total / maxPts).clamp(0.05, 1.0);
            final medal = rank == 1
                ? '🏆'
                : (rank == 2 ? '🥈' : (rank == 3 ? '🥉' : '#$rank'));

            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF171D1A) : Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: rank == 1
                      ? AppColors.primaryGold
                      : color.withValues(alpha: 0.35),
                  width: rank == 1 ? 1.8 : 1,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(medal, style: const TextStyle(fontSize: 20)),
                      const SizedBox(width: 8),
                      Text(
                        t['emoji']?.toString() ?? '🏅',
                        style: const TextStyle(fontSize: 20),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          t['name']?.toString() ?? '',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 15,
                          ),
                        ),
                      ),
                      Text(
                        '$total pts',
                        style: TextStyle(
                          fontWeight: FontWeight.w900,
                          fontSize: 17,
                          color: color,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: ratio,
                      minHeight: 7,
                      backgroundColor: color.withValues(alpha: 0.14),
                      color: color,
                    ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    '${t['members_count'] ?? 0} players • Trivia ${t['trivia_points'] ?? 0} • Treasures ${t['treasure_points'] ?? 0} • Drill ${t['drill_points'] ?? 0} • Home Quiz ${t['transcript_quiz_points'] ?? 0} • Games ${t['bonus_points'] ?? 0}',
                    style: TextStyle(
                      fontSize: 11,
                      color: isDark ? Colors.white70 : Colors.black54,
                    ),
                  ),
                ],
              ),
            );
          }),

          if (bonuses.isNotEmpty) ...[
            const SizedBox(height: 10),
            const Text(
              'Recent Field Game Awards',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
            ),
            const SizedBox(height: 6),
            ...bonuses.take(5).map((b) {
              return ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Text(
                  b['team_emoji']?.toString() ?? '🏅',
                  style: const TextStyle(fontSize: 20),
                ),
                title: Text(
                  '${b['team_name']} • ${b['reason']}',
                  style: const TextStyle(
                      fontWeight: FontWeight.w600, fontSize: 13),
                ),
                trailing: Text(
                  '+${b['points']} pts',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF16A34A),
                  ),
                ),
              );
            }),
          ],

          const SizedBox(height: 12),
          const Text(
            'Top Individual Scorers',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
          ),
          const SizedBox(height: 6),
          if (topPlayers.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 18),
              child: Text(
                'Be the first to answer trivia or claim a hidden treasure!',
                style: TextStyle(color: Colors.grey, fontSize: 13),
              ),
            )
          else
            ...topPlayers.map((p) {
              return Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.05)
                      : Colors.white,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    SizedBox(
                      width: 28,
                      child: Text(
                        '#${p['rank']}',
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                    Text(
                      '${p['team_emoji'] ?? ''} ',
                      style: const TextStyle(fontSize: 16),
                    ),
                    Expanded(
                      child: Text(
                        p['name']?.toString() ?? 'Member',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    Text(
                      '${p['total_points'] ?? 0} pts',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        color: const Color(0xFFB8922E),
                      ),
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }
}
