import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/redpack_models.dart';
import '../../services/api_client.dart';
import '../../services/redpack_api.dart';
import 'red_envelope_detail_page.dart';

/// 开红包全屏弹窗（由 app_im 迁移）。
/// 弹窗内拉一次红包详情：可领取 → 「开」按钮拆红包；
/// 不可领取 → 「手慢了，红包派完了」/ 查看详情。
Future<void> showRedEnvelopeOpenDialog({
  required BuildContext context,
  required RedEnvelopeMessageData data,
  VoidCallback? onClaimed,
}) {
  return Navigator.of(context).push(
    PageRouteBuilder<void>(
      opaque: false,
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 200),
      pageBuilder: (_, __, ___) => RedEnvelopeOpenDialog(
        data: data,
        onClaimed: onClaimed,
      ),
    ),
  );
}

class RedEnvelopeOpenDialog extends StatefulWidget {
  final RedEnvelopeMessageData data;
  final VoidCallback? onClaimed;

  const RedEnvelopeOpenDialog({
    super.key,
    required this.data,
    this.onClaimed,
  });

  @override
  State<RedEnvelopeOpenDialog> createState() => _RedEnvelopeOpenDialogState();
}

class _RedEnvelopeOpenDialogState extends State<RedEnvelopeOpenDialog>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _scaleAnimation;

  RedPackDetail? _detail;
  bool _detailLoaded = false;

  /// 是否可领取（null: 检查中）。
  bool? _canGrab;

  /// 是否已抢完。
  bool _missed = false;

  bool _opening = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    _scaleAnimation =
        CurvedAnimation(parent: _controller, curve: Curves.easeOutBack);
    _controller.forward();
    _load();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// 拉红包详情（弹窗展示数据）+ 是否可领取，两请求并行。
  Future<void> _load() async {
    final results = await Future.wait([
      RedpackApi.getRedPackDetail(widget.data.id).catchError((Object e) {
        throw e;
      }),
      RedpackApi.canGrabRedPack(widget.data.id),
    ]);
    if (!mounted) return;
    setState(() {
      _detail = results[0] as RedPackDetail;
      _detailLoaded = true;
      _canGrab = results[1] as bool;
    });
  }

  Future<void> _handleOpen() async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      final result = await RedpackApi.unpackRedPack(widget.data.id);

      if (result.missed) {
        if (mounted) setState(() => _missed = true);
        return;
      }

      widget.onClaimed?.call();
      if (!mounted) return;
      // 领取成功 → 跳转红包详情页（高亮本次领取金额）
      final navigator = Navigator.of(context);
      navigator.pop();
      unawaited(navigator.push(MaterialPageRoute(
        builder: (context) => RedEnvelopeDetailPage(
          redpackId: widget.data.id,
          isFromSelf: false,
          autoHighlight: true,
        ),
      )));
    } catch (e) {
      _toast(ApiClient.errorMessage(e));
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  void _gotoDetail() {
    final navigator = Navigator.of(context);
    navigator.pop();
    navigator.push(MaterialPageRoute(
      builder: (context) => RedEnvelopeDetailPage(
        redpackId: widget.data.id,
        isFromSelf: false,
      ),
    ));
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool canOpen = _canGrab == true && !_missed;

    return Scaffold(
      backgroundColor: Colors.black54,
      body: SafeArea(
        child: Center(
          child: ScaleTransition(
            scale: _scaleAnimation,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // 红包主体
                Container(
                  width: 300,
                  height: 380,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0xFFF95F37), Color(0xFFE94B3C)],
                    ),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Stack(
                    children: [
                      Positioned(
                        top: 32,
                        left: 0,
                        right: 0,
                        child: Column(
                          children: [
                            const Text(
                              '红包',
                              style: TextStyle(
                                  color: Color(0xFFF2E9AD), fontSize: 16),
                            ),
                            const SizedBox(height: 16),
                            _buildSender(),
                            const SizedBox(height: 14),
                            Text(
                              _missed
                                  ? '手慢了，红包派完了'
                                  : (widget.data.postscript.isNotEmpty
                                      ? widget.data.postscript
                                      : '恭喜发财，大吉大利'),
                              style: const TextStyle(
                                  color: Color(0xFFF2E9AD), fontSize: 18),
                            ),
                          ],
                        ),
                      ),
                      Positioned(
                        bottom: 40,
                        left: 0,
                        right: 0,
                        child: Center(child: _buildOpenButton(canOpen)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
                // 关闭按钮
                GestureDetector(
                  onTap: () => Navigator.of(context).pop(),
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.white.withValues(alpha: 0.3),
                    ),
                    child: const Icon(Icons.close, color: Colors.white, size: 22),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSender() {
    if (!_detailLoaded) {
      return const SizedBox(
        width: 16,
        height: 16,
        child: CircularProgressIndicator(
            strokeWidth: 2, color: Color(0xFFF2E9AD)),
      );
    }
    final nickname = _detail?.nickname ?? '';
    final avatar = _detail?.avatar ?? '';
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (avatar.isNotEmpty)
          CircleAvatar(
            radius: 10,
            backgroundImage: NetworkImage(avatar),
            backgroundColor: Colors.white24,
          )
        else
          const CircleAvatar(
            radius: 10,
            backgroundColor: Colors.white24,
            child: Icon(Icons.person, size: 12, color: Colors.white),
          ),
        const SizedBox(width: 6),
        Text(
          nickname,
          style: const TextStyle(color: Color(0xFFF2E9AD), fontSize: 14),
        ),
      ],
    );
  }

  Widget _buildOpenButton(bool canOpen) {
    if (!_detailLoaded || _canGrab == null) {
      return const SizedBox(
        width: 68,
        height: 68,
        child: Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(
                strokeWidth: 2, color: Color(0xFFF2E9AD)),
          ),
        ),
      );
    }

    if (canOpen) {
      return GestureDetector(
        onTap: _handleOpen,
        child: Container(
          width: 68,
          height: 68,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: const Color(0xFFF2E9AD),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.25),
                blurRadius: 8,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          alignment: Alignment.center,
          child: _opening
              ? const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Color(0xFFE94B3C)),
                )
              : const Text(
                  '开',
                  style: TextStyle(
                    color: Color(0xFFE94B3C),
                    fontSize: 26,
                    fontWeight: FontWeight.w700,
                  ),
                ),
        ),
      );
    }

    return GestureDetector(
      onTap: _gotoDetail,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            _missed ? '查看详情' : '已领完，查看详情',
            style: const TextStyle(color: Color(0xFFF2E9AD), fontSize: 14),
          ),
          const SizedBox(width: 4),
          const Icon(Icons.chevron_right, size: 16, color: Color(0xFFF2E9AD)),
        ],
      ),
    );
  }
}
