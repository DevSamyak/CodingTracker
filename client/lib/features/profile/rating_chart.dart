import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_palette.dart';
import '../../core/theme/app_text.dart';
import '../../core/widgets/skeleton.dart';
import '../../data/models/platform.dart';
import '../../data/models/unified_profile.dart';
import 'history_providers.dart';

const double _chartHeight = 160;
const int _maxPoints = 40;

/// Dot-and-line rating graph (RatingChart.tsx) fed by `/rating-history`.
class RatingChart extends ConsumerWidget {
  const RatingChart({super.key, required this.profile});

  final UnifiedProfile profile;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pal = context.pal;
    final key = (platform: profile.platformId, handle: profile.username);
    final async = ref.watch(ratingHistoryProvider(key));

    return async.when(
      loading: () => const Padding(
        padding: EdgeInsets.symmetric(horizontal: 18),
        child: Skeleton(height: _chartHeight, radius: 12),
      ),
      error: (e, _) => HistoryNotice(
        text: "Couldn't load rating history",
        actionLabel: 'Retry',
        onAction: () => ref.invalidate(ratingHistoryProvider(key)),
      ),
      data: (all) {
        if (all.length < 2) {
          return const HistoryNotice(text: 'Not enough rated contests for a graph yet');
        }
        final points = all.length > _maxPoints
            ? all.sublist(all.length - _maxPoints)
            : all;
        final ratings = points.map((p) => p.rating).toList();
        final minR = ratings.reduce((a, b) => a < b ? a : b);
        final maxR = ratings.reduce((a, b) => a > b ? a : b);
        final color = Platforms.visibleColor(profile.platformId, pal.isDark);
        final platform = Platforms.of(profile.platformId);

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${platform.name} Rating',
                    style: AppText.ui(
                      size: 12,
                      weight: FontWeight.w700,
                      letterSpacing: 0.5,
                      color: pal.onSurface,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '${points.last.rating}',
                    style: AppText.monoStyle(size: 11, color: pal.onSurfaceVariant),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: _chartHeight,
                width: double.infinity,
                child: CustomPaint(
                  painter: _RatingPainter(
                    ratings: ratings,
                    color: color,
                    gridColor: pal.isDark
                        ? const Color(0x0AFFFFFF)
                        : const Color(0x08000000),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Low: $minR',
                      style: AppText.ui(size: 11, color: pal.onSurfaceVariant)),
                  Text('Peak: $maxR',
                      style: AppText.ui(size: 11, color: pal.onSurfaceVariant)),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _RatingPainter extends CustomPainter {
  _RatingPainter({
    required this.ratings,
    required this.color,
    required this.gridColor,
  });

  final List<int> ratings;
  final Color color;
  final Color gridColor;

  @override
  void paint(Canvas canvas, Size size) {
    const inset = 5.0; // keeps the end dots inside the box
    final w = size.width - inset * 2;
    final h = size.height;

    final grid = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (final pct in const [0.0, 0.25, 0.5, 0.75, 1.0]) {
      final y = h - pct * (h - 20);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }

    final minR = ratings.reduce((a, b) => a < b ? a : b);
    final maxR = ratings.reduce((a, b) => a > b ? a : b);
    final range = (maxR - minR) == 0 ? 1 : (maxR - minR);

    final offsets = <Offset>[];
    for (var i = 0; i < ratings.length; i++) {
      final x = inset + (i / (ratings.length - 1)) * w;
      final fromBottom = ((ratings[i] - minR) / range) * (h - 30) + 5;
      offsets.add(Offset(x, h - fromBottom));
    }

    final path = Path()..moveTo(offsets.first.dx, offsets.first.dy);
    for (final o in offsets.skip(1)) {
      path.lineTo(o.dx, o.dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color.withAlpha(128)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );

    final dot = Paint()..color = color;
    for (final o in offsets) {
      canvas.drawCircle(o, 3, dot);
    }
  }

  @override
  bool shouldRepaint(covariant _RatingPainter old) =>
      old.ratings != ratings || old.color != color || old.gridColor != gridColor;
}

class HistoryNotice extends StatelessWidget {
  const HistoryNotice({super.key, required this.text, this.actionLabel, this.onAction});

  final String text;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: AppText.ui(
                size: 12,
                weight: FontWeight.w600,
                color: pal.onSurfaceVariant,
              ),
            ),
          ),
          if (actionLabel != null)
            GestureDetector(
              onTap: onAction,
              behavior: HitTestBehavior.opaque,
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: Text(
                  actionLabel!,
                  style: AppText.ui(
                    size: 12,
                    weight: FontWeight.w800,
                    color: pal.primary,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
