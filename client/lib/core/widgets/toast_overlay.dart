import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/shared/toast_provider.dart';
import '../theme/app_palette.dart';
import '../theme/app_text.dart';

/// Pill toast that slides in from the top (Toast.tsx). Sits above the Navigator,
/// so it shows over dialogs and bottom sheets too.
class ToastOverlay extends ConsumerWidget {
  const ToastOverlay({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.watch(toastProvider);
    final pal = context.pal;
    final top = MediaQuery.paddingOf(context).top;

    IconData icon = Icons.info_outline_rounded;
    Color iconColor = pal.primary;
    Color iconBg = pal.primaryContainer;
    switch (toast.type) {
      case ToastType.success:
        icon = Icons.check_circle_rounded;
        iconColor = const Color(0xFF10B981);
        iconBg = pal.isDark ? const Color(0x3310B981) : const Color(0xFFD1FAE5);
      case ToastType.error:
        icon = Icons.error_rounded;
        iconColor = const Color(0xFFEF4444);
        iconBg = pal.isDark ? const Color(0x33EF4444) : const Color(0xFFFEE2E2);
      case ToastType.info:
        break;
    }

    return Positioned(
      top: top > 0 ? top + 12 : 44,
      left: 20,
      right: 20,
      child: IgnorePointer(
        ignoring: !toast.visible,
        child: AnimatedSlide(
          offset: toast.visible ? Offset.zero : const Offset(0, -2.5),
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutBack,
          child: AnimatedOpacity(
            opacity: toast.visible ? 1 : 0,
            duration: const Duration(milliseconds: 200),
            child: Material(
              color: Colors.transparent,
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
                decoration: BoxDecoration(
                  color: pal.isDark ? const Color(0xFF1E222D) : Colors.white,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: pal.outline),
                  boxShadow: [
                    BoxShadow(
                      color: Color.fromRGBO(0, 0, 0, pal.isDark ? 0.35 : 0.08),
                      blurRadius: 20,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(color: iconBg, shape: BoxShape.circle),
                      child: Icon(icon, size: 20, color: iconColor),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        toast.message,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.ui(
                          size: 13,
                          weight: FontWeight.w700,
                          letterSpacing: 0.1,
                          color: pal.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
