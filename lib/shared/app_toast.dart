import 'dart:async';

import 'package:flutter/material.dart';

/// 顶部悬浮 toast：基于根 Overlay，不依赖 Scaffold/SnackBar，
/// 在 bottom sheet / dialog 等弹框场景下也不会被遮挡。
/// 显示 1.8 秒后淡出移除。
void showFloatingToast(BuildContext context, String message) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (context) => SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: _ToastCard(
          message: message,
          onDismissed: () => entry.remove(),
        ),
      ),
    ),
  );
  overlay.insert(entry);
}

class _ToastCard extends StatefulWidget {
  const _ToastCard({required this.message, required this.onDismissed});

  final String message;
  final VoidCallback onDismissed;

  @override
  State<_ToastCard> createState() => _ToastCardState();
}

class _ToastCardState extends State<_ToastCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    )..forward();
    // 必须在 initState 里立即启动（late final 字段是惰性初始化，
    // 不被访问就不会创建，toast 会永不消失）
    _timer = Timer(const Duration(milliseconds: 1800), () {
      _controller.reverse().whenComplete(widget.onDismissed);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: CurvedAnimation(parent: _controller, curve: Curves.easeOut),
        child: Material(
          color: Colors.transparent,
          child: Container(
            margin: const EdgeInsets.only(top: 10),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.black87,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Text(
              widget.message,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      );
}
