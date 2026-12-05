import 'package:flutter/material.dart';

import '../theme/app_palette.dart';

/// Rounded modal card used for the add-rival, daily-goal and add-profile dialogs.
Future<T?> showKronoDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double radius = 28,
  double maxWidth = 380,
}) {
  return showDialog<T>(
    context: context,
    barrierColor: const Color(0x99000000),
    builder: (ctx) {
      final pal = ctx.pal;
      return Dialog(
        backgroundColor: pal.cardBg,
        surfaceTintColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
          side: BorderSide(color: pal.outline),
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: builder(ctx),
        ),
      );
    },
  );
}
