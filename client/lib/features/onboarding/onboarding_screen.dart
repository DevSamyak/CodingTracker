import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_palette.dart';
import '../../core/theme/app_text.dart';
import '../../core/utils/haptics.dart';
import '../../core/widgets/scale_pressable.dart';
import 'onboarding_provider.dart';

class _Slide {
  const _Slide(this.icon, this.title, this.subtitle, this.accent);

  final IconData icon;
  final String title;
  final String subtitle;
  final Color accent;
}

/// Four-slide intro (app/onboarding.tsx).
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  final PageController _controller = PageController();
  final ValueNotifier<double> _page = ValueNotifier<double>(0);
  int _index = 0;

  late final List<_Slide> _slides = [
    _Slide(
      Icons.rocket_launch_outlined,
      'Welcome to Codly',
      'Your competitive programming companion.\nTrack contests, sync profiles, and never miss a round.',
      const Color(0xFF3B82F6),
    ),
    _Slide(
      Icons.emoji_events_outlined,
      'All Contests, One Place',
      'Upcoming contests from Codeforces, LeetCode, AtCoder, CodeChef, and more — all in a single timeline.',
      const Color(0xFFEF4444),
    ),
    _Slide(
      Icons.show_chart_rounded,
      'Track Your Progress',
      'Connect your profiles to see live ratings, rating graphs, contest history, and rival leaderboards.',
      const Color(0xFF10B981),
    ),
    _Slide(
      Icons.notifications_active_outlined,
      'Never Miss a Contest',
      'Get smart notifications before contests start. Customize reminders and background sync in Settings.',
      const Color(0xFFF59E0B),
    ),
  ];

  bool get _isLast => _index == _slides.length - 1;

  @override
  void dispose() {
    _controller.dispose();
    _page.dispose();
    super.dispose();
  }

  void _finish() {
    // The router redirects to "/" once this flips to true.
    ref.read(onboardingProvider.notifier).complete();
  }

  void _next() {
    Haptics.light();
    if (_isLast) {
      _finish();
    } else {
      _controller.nextPage(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final media = MediaQuery.of(context);

    return Scaffold(
      body: Padding(
        padding: EdgeInsets.only(
          top: media.padding.top,
          bottom: media.padding.bottom + 24,
        ),
        child: Stack(
          children: [
            Column(
              children: [
                Expanded(
                  child: NotificationListener<ScrollNotification>(
                    onNotification: (n) {
                      if (n.metrics.axis == Axis.horizontal &&
                          n.metrics.viewportDimension > 0) {
                        _page.value = n.metrics.pixels / n.metrics.viewportDimension;
                      }
                      return false;
                    },
                    child: PageView.builder(
                      controller: _controller,
                      physics: const ClampingScrollPhysics(),
                      itemCount: _slides.length,
                      onPageChanged: (i) => setState(() => _index = i),
                      itemBuilder: (context, i) {
                        final slide = _slides[i];
                        return ValueListenableBuilder<double>(
                          valueListenable: _page,
                          builder: (context, page, child) {
                            final dist = (page - i).abs().clamp(0.0, 1.0);
                            return Opacity(
                              opacity: 1 - dist,
                              child: Transform.translate(
                                offset: Offset(0, 40 * dist),
                                child: child,
                              ),
                            );
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 36),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Container(
                                  width: 124,
                                  height: 124,
                                  decoration: BoxDecoration(
                                    color: slide.accent.withAlpha(24),
                                    borderRadius: BorderRadius.circular(36),
                                    border: Border.all(
                                      color: slide.accent.withAlpha(53),
                                      width: 1.5,
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: slide.accent.withAlpha(51),
                                        blurRadius: 20,
                                        offset: const Offset(0, 8),
                                      ),
                                    ],
                                  ),
                                  child: Icon(slide.icon,
                                      size: 60, color: slide.accent),
                                ),
                                const SizedBox(height: 40),
                                Text(
                                  slide.title,
                                  textAlign: TextAlign.center,
                                  style: AppText.ui(
                                    size: 32,
                                    weight: FontWeight.w900,
                                    letterSpacing: -0.8,
                                    color: pal.onSurface,
                                  ),
                                ),
                                const SizedBox(height: 14),
                                Text(
                                  slide.subtitle,
                                  textAlign: TextAlign.center,
                                  style: AppText.ui(
                                    size: 15,
                                    weight: FontWeight.w500,
                                    height: 24 / 15,
                                    color: pal.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                  child: Column(
                    children: [
                      ValueListenableBuilder<double>(
                        valueListenable: _page,
                        builder: (context, page, _) => Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            for (var i = 0; i < _slides.length; i++)
                              Builder(builder: (context) {
                                final t = (1 - (page - i).abs()).clamp(0.0, 1.0);
                                return Container(
                                  margin:
                                      const EdgeInsets.symmetric(horizontal: 4),
                                  width: 8 + 20 * t,
                                  height: 8,
                                  decoration: BoxDecoration(
                                    color: pal.primary
                                        .withAlpha((255 * (0.25 + 0.75 * t)).round()),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                );
                              }),
                          ],
                        ),
                      ),
                      const SizedBox(height: 28),
                      ScalePressable(
                        scale: 0.97,
                        haptic: HapticKind.none, // _next() already vibrates
                        onTap: _next,
                        child: Container(
                          width: double.infinity,
                          height: 56,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: pal.primary,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: _isLast
                              ? Text(
                                  'Get Started',
                                  style: AppText.ui(
                                    size: 17,
                                    weight: FontWeight.w800,
                                    color: pal.onAccent,
                                  ),
                                )
                              : Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      'Next',
                                      style: AppText.ui(
                                        size: 17,
                                        weight: FontWeight.w800,
                                        color: pal.onAccent,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Icon(Icons.arrow_forward_rounded,
                                        size: 20, color: pal.onAccent),
                                  ],
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (!_isLast)
              Positioned(
                top: 16,
                right: 24,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    Haptics.light();
                    _finish();
                  },
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: Text(
                      'SKIP',
                      style: AppText.ui(
                        size: 14,
                        weight: FontWeight.w800,
                        letterSpacing: 0.5,
                        color: pal.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
