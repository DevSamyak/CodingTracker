import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_palette.dart';
import '../../core/theme/app_text.dart';
import '../../core/utils/haptics.dart';
import '../../core/widgets/dialog_shell.dart';
import '../../core/widgets/k_widgets.dart';
import '../../core/widgets/scale_pressable.dart';
import '../../data/models/platform.dart';
import '../contests/platform_selector.dart';
import '../profile/profiles_provider.dart';
import '../shared/toast_provider.dart';
import 'rivals_provider.dart';

/// Platforms that have ratings, hence a meaningful leaderboard.
const List<PlatformId> _rivalPlatforms = [
  PlatformId.codeforces,
  PlatformId.leetcode,
  PlatformId.codechef,
  PlatformId.atcoder,
  PlatformId.topcoder,
];

final RegExp _handlePattern = RegExp(r'^[A-Za-z0-9_.\-]{1,64}$');

class _Entry {
  const _Entry({
    required this.id,
    required this.username,
    required this.rating,
    required this.rank,
    required this.solved,
    required this.isMe,
  });

  final String id;
  final String username;
  final int rating;
  final String? rank;
  final int solved;
  final bool isMe;

  bool get hasRating => rating > 0;

  /// The number shown / compared: rating if rated, otherwise solved count.
  int get score => hasRating ? rating : solved;
}

/// Rivals tab (app/(tabs)/rivals.tsx): head-to-head card + standings.
class RivalsScreen extends ConsumerStatefulWidget {
  const RivalsScreen({super.key});

  @override
  ConsumerState<RivalsScreen> createState() => _RivalsScreenState();
}

class _RivalsScreenState extends ConsumerState<RivalsScreen> {
  PlatformId _active = PlatformId.codeforces;

  @override
  void initState() {
    super.initState();
    Future.microtask(() => ref.read(rivalsProvider.notifier).refresh());
  }

  List<_Entry> _leaderboard() {
    final mine = ref.watch(profilesProvider).profiles;
    final rivals = ref.watch(rivalsProvider).rivals;

    final list = <_Entry>[];
    for (final p in mine) {
      if (p.platformId == _active) {
        list.add(_Entry(
          id: p.id,
          username: p.username,
          rating: p.rating,
          rank: p.rank,
          solved: p.problemsSolved,
          isMe: true,
        ));
        break;
      }
    }
    for (final r in rivals) {
      if (r.platformId != _active) continue;
      list.add(_Entry(
        id: r.id,
        username: r.username,
        rating: r.rating,
        rank: r.rank,
        solved: r.problemsSolved,
        isMe: false,
      ));
    }

    // Rated players first (by rating), unrated after (by solved count).
    list.sort((a, b) {
      if (a.hasRating && b.hasRating) return b.rating.compareTo(a.rating);
      if (a.hasRating) return -1;
      if (b.hasRating) return 1;
      return b.solved.compareTo(a.solved);
    });
    return list;
  }

  Future<void> _refresh() => ref.read(rivalsProvider.notifier).refresh();

  void _confirmRemove(_Entry user) {
    Haptics.light();
    showKronoDialog<void>(
      context: context,
      radius: 24,
      builder: (ctx) {
        final pal = ctx.pal;
        return Padding(
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Remove Rival',
                style: AppText.ui(
                  size: 18,
                  weight: FontWeight.w900,
                  color: pal.onSurface,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Remove @${user.username} from rivals?',
                style: AppText.ui(size: 14, color: pal.onSurfaceVariant),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: Text(
                      'Cancel',
                      style: AppText.ui(
                        size: 14,
                        weight: FontWeight.w700,
                        color: pal.onSurfaceVariant,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      ref.read(rivalsProvider.notifier).removeRival(user.id);
                      Navigator.of(ctx).pop();
                    },
                    child: Text(
                      'Remove',
                      style: AppText.ui(
                        size: 14,
                        weight: FontWeight.w800,
                        color: pal.error,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  void _showAddDialog() {
    Haptics.light();
    showKronoDialog<void>(
      context: context,
      builder: (ctx) => _AddRivalDialog(initialPlatform: _active),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final board = _leaderboard();
    final platform = Platforms.of(_active);
    final headerTop = math.max(MediaQuery.paddingOf(context).top, 20.0) + 12;

    final maxScore = board.isEmpty ? 1 : (board.first.score == 0 ? 1 : board.first.score);
    _Entry? me;
    _Entry? top;
    for (final e in board) {
      if (e.isMe && me == null) me = e;
      if (!e.isMe && top == null) top = e;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(20, headerTop, 20, 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PillTag(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.sports_martial_arts_rounded,
                            size: 11, color: pal.onSurfaceVariant),
                        const SizedBox(width: 4),
                        Text(
                          'STANDINGS & HEAD-TO-HEAD',
                          style: AppText.ui(
                            size: 10,
                            weight: FontWeight.w900,
                            letterSpacing: 0.5,
                            color: pal.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Rivals',
                    style: AppText.ui(
                      size: 34,
                      weight: FontWeight.w900,
                      letterSpacing: -1,
                      color: pal.onSurface,
                    ),
                  ),
                ],
              ),
              ScalePressable(
                scale: 0.94,
                onTap: _showAddDialog,
                child: Container(
                  width: 44,
                  height: 44,
                  decoration:
                      BoxDecoration(color: pal.primary, shape: BoxShape.circle),
                  child: Icon(Icons.add, size: 24, color: pal.onAccent),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
          child: PlatformSelector(
            platforms: _rivalPlatforms,
            selected: _active,
            showAll: false,
            onSelect: (p) {
              if (p != null) setState(() => _active = p);
            },
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            color: pal.primary,
            backgroundColor: pal.cardBg,
            onRefresh: _refresh,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
              children: [
                if (board.isEmpty)
                  _EmptyRivals(
                    platformName: platform.name,
                    onAdd: _showAddDialog,
                  )
                else ...[
                  if (me != null && top != null)
                    _MatchupCard(me: me, rival: top, platform: platform),
                  const SectionHeading('All Standings'),
                  const SizedBox(height: 14),
                  for (var i = 0; i < board.length; i++) ...[
                    _StandingCard(
                      rankNumber: i + 1,
                      user: board[i],
                      maxScore: maxScore,
                      onRemove: board[i].isMe ? null : () => _confirmRemove(board[i]),
                    ),
                    const SizedBox(height: 10),
                  ],
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _EmptyRivals extends StatelessWidget {
  const _EmptyRivals({required this.platformName, required this.onAdd});

  final String platformName;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Padding(
      padding: const EdgeInsets.only(top: 60),
      child: Column(
        children: [
          Icon(
            Icons.groups_outlined,
            size: 54,
            color: pal.onSurfaceVariant.withAlpha(77),
          ),
          const SizedBox(height: 16),
          Text(
            'No competitors yet',
            style: AppText.ui(
              size: 16,
              weight: FontWeight.w800,
              color: pal.onSurface,
            ),
          ),
          const SizedBox(height: 4),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 240),
            child: Text(
              'Add friends or link your $platformName handle to compare standings!',
              textAlign: TextAlign.center,
              style: AppText.ui(size: 13, color: pal.onSurfaceVariant),
            ),
          ),
          const SizedBox(height: 20),
          AccentPillButton(
            label: 'Add a Rival',
            icon: Icons.add,
            fontSize: 13,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            onTap: onAdd,
          ),
        ],
      ),
    );
  }
}

class _MatchupCard extends StatelessWidget {
  const _MatchupCard({
    required this.me,
    required this.rival,
    required this.platform,
  });

  final _Entry me;
  final _Entry rival;
  final PlatformInfo platform;

  String _initials(String name) =>
      (name.length >= 2 ? name.substring(0, 2) : name).toUpperCase();

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final showDelta = me.hasRating && rival.hasRating;
    final delta = me.rating - rival.rating;
    final ahead = delta >= 0;

    Widget side({
      required _Entry user,
      required Color avatarBg,
      required Color initialsColor,
      required String role,
      required Color roleColor,
    }) {
      return Expanded(
        child: Column(
          children: [
            Container(
              width: 48,
              height: 48,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: avatarBg, shape: BoxShape.circle),
              child: Text(
                _initials(user.username),
                style: AppText.ui(
                  size: 16,
                  weight: FontWeight.w900,
                  color: initialsColor,
                ),
              ),
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 90),
              child: Text(
                '@${user.username}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.ui(
                  size: 13,
                  weight: FontWeight.w800,
                  color: pal.onSurface,
                ),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              user.score > 0 ? '${user.score}' : '—',
              style: AppText.monoStyle(size: 18, color: pal.onSurface),
            ),
            const SizedBox(height: 2),
            Text(
              role,
              style: AppText.ui(
                size: 9,
                weight: FontWeight.w900,
                letterSpacing: 0.5,
                color: roleColor,
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: KCard(
        radius: 28,
        padding: const EdgeInsets.all(18),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'HEAD-TO-HEAD MATCHUP',
                  style: AppText.ui(
                    size: 10,
                    weight: FontWeight.w900,
                    letterSpacing: 0.8,
                    color: pal.onSurfaceVariant,
                  ),
                ),
                PillTag(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: Platforms.visibleColor(platform.id, pal.isDark),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        platform.name,
                        style: AppText.ui(
                          size: 10,
                          weight: FontWeight.w800,
                          color: pal.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                side(
                  user: me,
                  avatarBg: pal.primary,
                  initialsColor: pal.onAccent,
                  role: 'YOU',
                  roleColor: pal.primary,
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Column(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: pal.isDark
                              ? const Color(0xFF282A36)
                              : const Color(0xFFE2E8F0),
                          shape: BoxShape.circle,
                        ),
                        child: Text(
                          'VS',
                          style: AppText.ui(
                            size: 12,
                            weight: FontWeight.w900,
                            letterSpacing: 0.5,
                            color: pal.onSurface,
                          ),
                        ),
                      ),
                      if (showDelta) ...[
                        const SizedBox(height: 4),
                        Text(
                          ahead ? '+$delta' : '$delta',
                          style: AppText.monoStyle(
                            size: 11,
                            color: ahead
                                ? const Color(0xFF10B981)
                                : const Color(0xFFEF4444),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                side(
                  user: rival,
                  avatarBg: pal.isDark
                      ? const Color(0xFF333544)
                      : const Color(0xFFCBD5E1),
                  initialsColor: pal.onSurface,
                  role: 'RIVAL #1',
                  roleColor: pal.onSurfaceVariant,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _StandingCard extends StatelessWidget {
  const _StandingCard({
    required this.rankNumber,
    required this.user,
    required this.maxScore,
    required this.onRemove,
  });

  final int rankNumber;
  final _Entry user;
  final int maxScore;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final progress = ((user.score / maxScore) * 100).clamp(15.0, 100.0) / 100;

    Color badge = pal.onSurfaceVariant;
    if (rankNumber == 1) {
      badge = const Color(0xFFF59E0B);
    } else if (rankNumber == 2) {
      badge = const Color(0xFF94A3B8);
    } else if (rankNumber == 3) {
      badge = const Color(0xFFB45309);
    }

    return KCard(
      radius: 22,
      padding: const EdgeInsets.all(14),
      borderColor: user.isMe ? pal.primary : pal.outline,
      borderWidth: user.isMe ? 1.5 : 1,
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: pal.subtleFill,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  rankNumber < 10 ? '0$rankNumber' : '$rankNumber',
                  style: AppText.monoStyle(size: 13, color: badge),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            '@${user.username}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.ui(
                              size: 14,
                              weight: FontWeight.w800,
                              color: pal.onSurface,
                            ),
                          ),
                        ),
                        if (user.isMe) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: pal.strongFill,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              'YOU',
                              style: AppText.ui(
                                size: 9,
                                weight: FontWeight.w900,
                                color: pal.onSurface,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 1),
                    Text(
                      '${(user.rank ?? '').isEmpty ? "Active" : user.rank} • ${user.solved} Solved',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.ui(
                        size: 11,
                        weight: FontWeight.w600,
                        color: pal.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Text(
                user.score > 0 ? '${user.score}' : '—',
                style: AppText.monoStyle(size: 16, color: pal.onSurface),
              ),
              if (onRemove != null)
                GestureDetector(
                  onTap: onRemove,
                  behavior: HitTestBehavior.opaque,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 8, top: 6, bottom: 6),
                    child: Icon(Icons.delete_outline_rounded,
                        size: 18, color: pal.error),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: Container(
              height: 4,
              width: double.infinity,
              color: pal.subtleFill,
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: progress,
                child: Container(
                  color: user.isMe
                      ? pal.primary
                      : (rankNumber == 1
                          ? const Color(0xFFF59E0B)
                          : pal.onSurfaceVariant),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AddRivalDialog extends ConsumerStatefulWidget {
  const _AddRivalDialog({required this.initialPlatform});

  final PlatformId initialPlatform;

  @override
  ConsumerState<_AddRivalDialog> createState() => _AddRivalDialogState();
}

class _AddRivalDialogState extends ConsumerState<_AddRivalDialog> {
  late PlatformId _platform = widget.initialPlatform;
  final TextEditingController _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final handle = _controller.text.trim();
    if (handle.isEmpty) {
      setState(() => _error = 'Please enter a username');
      return;
    }
    if (!_handlePattern.hasMatch(handle)) {
      setState(() => _error = "Use letters, digits, '_', '-' or '.' only");
      return;
    }
    setState(() => _error = null);

    final err = await ref.read(rivalsProvider.notifier).addRival(_platform, handle);
    if (!mounted) return;
    final toast = ref.read(toastProvider.notifier);
    if (err == null) {
      Navigator.of(context).pop();
      toast.show('Added @$handle', type: ToastType.success);
    } else {
      toast.show(err, type: ToastType.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final loading = ref.watch(rivalsProvider.select((s) => s.isLoading));

    return Padding(
      padding: const EdgeInsets.all(22),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Add a Competitor',
            style: AppText.ui(
              size: 20,
              weight: FontWeight.w900,
              color: pal.onSurface,
            ),
          ),
          const SizedBox(height: 16),
          PlatformSelector(
            platforms: _rivalPlatforms,
            selected: _platform,
            showAll: false,
            onSelect: (p) {
              if (p != null) setState(() => _platform = p);
            },
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _controller,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => loading ? null : _submit(),
            style: AppText.ui(size: 14, color: pal.onSurface),
            decoration: InputDecoration(
              hintText: 'Enter ${Platforms.of(_platform).name} handle...',
              hintStyle: AppText.ui(size: 14, color: pal.onSurfaceVariant),
              errorText: _error,
              filled: true,
              fillColor: pal.subtleFill,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              ScalePressable(
                haptic: HapticKind.none,
                onTap: () => Navigator.of(context).pop(),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  decoration: BoxDecoration(
                    color: pal.subtleFill,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    'Cancel',
                    style: AppText.ui(
                      size: 14,
                      weight: FontWeight.w700,
                      color: pal.onSurface,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              AccentPillButton(
                label: loading ? 'Adding...' : 'Add Rival',
                fontSize: 14,
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                onTap: loading ? null : _submit,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
