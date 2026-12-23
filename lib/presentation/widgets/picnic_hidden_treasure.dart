import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/theme/app_colors.dart';
import '../../data/services/picnic_service.dart';
import '../pages/picnic/picnic_arena_page.dart';

class PicnicHiddenTreasureSpot extends StatefulWidget {
  final String pageKey;
  const PicnicHiddenTreasureSpot({super.key, required this.pageKey});

  @override
  State<PicnicHiddenTreasureSpot> createState() =>
      _PicnicHiddenTreasureSpotState();
}

class _PicnicHiddenTreasureSpotState extends State<PicnicHiddenTreasureSpot>
    with SingleTickerProviderStateMixin {
  final PicnicService _picnic = PicnicService();
  late final AnimationController _floatCtrl;
  bool _isClaiming = false;

  @override
  void initState() {
    super.initState();
    _floatCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _floatCtrl.dispose();
    super.dispose();
  }

  Color _parseColor(String? hex) {
    final clean = (hex ?? '#D97706').replaceAll('#', '');
    final val = int.tryParse(clean, radix: 16);
    if (val == null) return AppColors.primaryGold;
    return Color(0xFF000000 | val);
  }

  Future<String?> _ensureTeamSelected() async {
    if (_picnic.myTeamId.isNotEmpty) return _picnic.myTeamId;
    if (_picnic.teams.isEmpty) return null;

    final nameCtrl = TextEditingController(text: _picnic.myName);
    String selectedId = _picnic.teams.first['id']?.toString() ?? '';

    final confirmed = await showDialog<String>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Text('You Spotted a Treasure!'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
              const Text(
                'Pick your Picnic team first so your points count on the leaderboard:',
                style: TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: nameCtrl,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Your Name (optional)',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              ..._picnic.teams.map((t) {
                final tid = t['id']?.toString() ?? '';
                final col = _parseColor(t['color_hex']?.toString());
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
                      color: isSel ? col.withValues(alpha: 0.14) : null,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: isSel ? col : Colors.grey.withValues(alpha: 0.3),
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
              onPressed: () async {
                await _picnic.setLocalDisplayName(nameCtrl.text);
                if (ctx.mounted) Navigator.pop(ctx, selectedId);
              },
              child: const Text('Claim Treasure!'),
            ),
          ],
        ),
      ),
    );
    return confirmed;
  }

  Future<void> _onTapTreasure(Map<String, dynamic> tr) async {
    if (_isClaiming) return;
    HapticFeedback.heavyImpact();
    final teamId = await _ensureTeamSelected();
    if (!mounted) return;
    if (teamId == null || teamId.isEmpty) return;

    setState(() => _isClaiming = true);
    final (ok, res, err) = await _picnic.claimTreasure(
      tr['id']?.toString() ?? '',
      teamId: teamId,
    );
    if (!mounted) return;
    setState(() => _isClaiming = false);

    if (!ok || res == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(err ?? 'Could not claim treasure.')),
      );
      return;
    }

    final rank = (res['rank'] as num?)?.toInt() ?? 1;
    final pts = (res['points_earned'] as num?)?.toInt() ?? 30;
    final bonus = (res['speed_bonus'] as num?)?.toInt() ?? 0;
    final emoji = res['emoji']?.toString() ?? '🎁';
    final title = res['title']?.toString() ?? 'Hidden Treasure';
    final teamName = _picnic.myTeam?['name']?.toString() ?? 'your team';

    await showDialog(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        child: Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF143D29), Color(0xFF1D2420)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: AppColors.primaryGold, width: 1.8),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(emoji, style: const TextStyle(fontSize: 52)),
              const SizedBox(height: 8),
              const Text(
                'TREASURE FOUND!',
                style: TextStyle(
                  color: Color(0xFFFFE082),
                  fontWeight: FontWeight.w900,
                  fontSize: 18,
                  letterSpacing: 1,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  fontSize: 15,
                ),
              ),
              const SizedBox(height: 12),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: AppColors.primaryGold.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.primaryGold),
                ),
                child: Column(
                  children: [
                    Text(
                      bonus > 0
                          ? '⚡ #$rank FIRST-FINDER BONUS!'
                          : '✅ Finder #$rank',
                      style: const TextStyle(
                        color: Color(0xFFFFE082),
                        fontWeight: FontWeight.w900,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '+$pts pts added to $teamName!',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white70,
                        side: const BorderSide(color: Colors.white30),
                      ),
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Keep Exploring'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primaryGold,
                        foregroundColor: Colors.black,
                      ),
                      onPressed: () {
                        Navigator.pop(ctx);
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const PicnicArenaPage(initialTab: 0),
                          ),
                        );
                      },
                      child: const Text(
                        'Arena',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _picnic,
      builder: (context, _) {
        final spots = _picnic.unfoundTreasuresForPage(widget.pageKey);
        if (spots.isEmpty) return const SizedBox.shrink();
        final tr = spots.first;
        final hash = (tr['id']?.toString() ?? '').hashCode.abs() % 4;
        // Keep away from top app bar left/back button and bottom-right FAB
        final Alignment align = switch (hash) {
          0 => Alignment.topRight,
          1 => Alignment.bottomLeft,
          2 => Alignment.centerRight,
          _ => Alignment.centerLeft,
        };

        return Positioned.fill(
          child: SafeArea(
            child: IgnorePointer(
              ignoring: false,
              child: Align(
                alignment: align,
                child: Padding(
                  padding: EdgeInsets.only(
                    top: hash == 0 ? 58 : 16,
                    bottom: hash == 1 ? 82 : 16,
                    left: 12,
                    right: 12,
                  ),
                  child: AnimatedBuilder(
                    animation: _floatCtrl,
                    builder: (_, child) => Transform.translate(
                      offset: Offset(0, (_floatCtrl.value - 0.5) * 8),
                      child: child,
                    ),
                    child: GestureDetector(
                      onTap: () => _onTapTreasure(tr),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFFFDE68A), Color(0xFFD97706)],
                          ),
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2),
                          boxShadow: [
                            BoxShadow(
                              color: AppColors.primaryGold.withValues(alpha: 0.7),
                              blurRadius: 16,
                              spreadRadius: 2,
                            ),
                          ],
                        ),
                        child: _isClaiming
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.black,
                                ),
                              )
                            : Text(
                                tr['emoji']?.toString() ?? '🎁',
                                style: const TextStyle(fontSize: 22),
                              ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
