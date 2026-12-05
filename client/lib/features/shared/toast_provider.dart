import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

enum ToastType { success, error, info }

class ToastState {
  const ToastState({
    this.visible = false,
    this.message = '',
    this.type = ToastType.info,
  });

  final bool visible;
  final String message;
  final ToastType type;
}

/// Port of useToastStore: one toast at a time, auto-hides after 3 seconds.
class ToastNotifier extends Notifier<ToastState> {
  Timer? _timer;

  @override
  ToastState build() {
    ref.onDispose(() => _timer?.cancel());
    return const ToastState();
  }

  void show(String message, {ToastType type = ToastType.info}) {
    _timer?.cancel();
    state = ToastState(visible: true, message: message, type: type);
    _timer = Timer(const Duration(seconds: 3), hide);
  }

  void hide() {
    _timer?.cancel();
    state = ToastState(visible: false, message: state.message, type: state.type);
  }
}

final toastProvider =
    NotifierProvider<ToastNotifier, ToastState>(ToastNotifier.new);
