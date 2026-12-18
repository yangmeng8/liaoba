import 'package:flutter/material.dart';

import '../../models/redpack_models.dart';
import '../../services/api_client.dart';
import '../../services/auth_manager.dart';
import '../../services/redpack_api.dart';
import '../../shared/app_theme.dart';

/// 转账详情 / 收款页（由 app_im 迁移，liaoba 主题）。
class TransferDetailPage extends StatefulWidget {
  /// 转账业务编号。
  final String transferId;

  /// 是否为转账发起方。
  final bool isFromSelf;

  /// 消息 payload 携带的收款人（后端 detail 未收款时不回传 receiveUserId，
  /// 以消息数据兜底判断收款资格）。
  final int? payloadReceiveUserId;

  const TransferDetailPage({
    super.key,
    required this.transferId,
    required this.isFromSelf,
    this.payloadReceiveUserId,
  });

  @override
  State<TransferDetailPage> createState() => _TransferDetailPageState();
}

class _TransferDetailPageState extends State<TransferDetailPage> {
  TransferDetail? _detail;
  bool _loading = true;
  bool _receiving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadDetail();
  }

  Future<void> _loadDetail() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final detail = await RedpackApi.getTransferDetail(widget.transferId);
      // 已收款回写本地缓存（聊天卡片据此置灰）
      if (detail.isReceived) RedpackApi.markClaimed(detail.id ?? widget.transferId);
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = ApiClient.errorMessage(e);
        _loading = false;
      });
    }
  }

  /// 确认收款。
  Future<void> _handleReceive() async {
    if (_receiving) return;
    setState(() => _receiving = true);
    try {
      await RedpackApi.receiveTransfer(widget.transferId);
      RedpackApi.markClaimed(widget.transferId);
      _toast('收款成功');
      await _loadDetail();
    } catch (e) {
      _toast(ApiClient.errorMessage(e));
    } finally {
      if (mounted) setState(() => _receiving = false);
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  String _formatTime(int? timeMs) {
    if (timeMs == null || timeMs <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(timeMs).toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${dt.year}-${two(dt.month)}-${two(dt.day)} '
        '${two(dt.hour)}:${two(dt.minute)}:${two(dt.second)}';
  }

  String _formatNum(num value) {
    final s = value.toString();
    if (s.contains('.')) {
      final fixed = value.toStringAsFixed(2);
      return fixed.endsWith('0') && fixed.length > 3
          ? fixed.substring(0, fixed.length - 1)
          : fixed;
    }
    return s;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Scaffold(
      backgroundColor: colors.bg,
      body: Column(
        children: [
          Container(
            color: colors.surface,
            child: SafeArea(
              bottom: false,
              child: SizedBox(
                height: 64,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: IconButton(
                        tooltip: '返回',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: Icon(Icons.chevron_left,
                            size: 34, color: colors.surfaceText),
                      ),
                    ),
                    Text(
                      '转账',
                      style: TextStyle(
                        color: colors.surfaceText,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(child: _buildBody(colors)),
        ],
      ),
    );
  }

  Widget _buildBody(ThemeColors colors) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, style: TextStyle(color: colors.muted)),
            const SizedBox(height: 12),
            TextButton(onPressed: _loadDetail, child: const Text('重试')),
          ],
        ),
      );
    }

    final detail = _detail;
    if (detail == null) return const SizedBox.shrink();

    final received = detail.isReceived;
    // 收款人：detail 优先（已收款时后端回传），未收款时用消息 payload 携带的收款人
    final recipient = (detail.receiveUserId?.isNotEmpty ?? false)
        ? detail.receiveUserId
        : widget.payloadReceiveUserId?.toString();
    // 是否转账单指定的收款人（群转账仅指定人可收；无收款人信息的旧数据视为可收）
    final isRecipient = recipient == null ||
        recipient.isEmpty ||
        recipient == AuthManager.instance.userId.toString();

    return Stack(
      children: [
        ListView(
          children: [
            const SizedBox(height: 40),
            // 状态图标
            Center(
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: received
                      ? const Color(0xFF0DB4A7).withValues(alpha: 0.12)
                      : colors.bg,
                ),
                child: Icon(
                  received ? Icons.check_circle : Icons.schedule,
                  color: received ? const Color(0xFF0DB4A7) : colors.muted,
                  size: 26,
                ),
              ),
            ),
            const SizedBox(height: 24),
            Center(
              child: Text(
                _buildTitle(detail),
                style: TextStyle(color: colors.text, fontSize: 16),
              ),
            ),
            const SizedBox(height: 12),
            Center(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: _formatNum(detail.totalAmount ?? 0),
                      style: TextStyle(
                        color: colors.text,
                        fontSize: 40,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    TextSpan(
                      text: ' USDT',
                      style: TextStyle(color: colors.muted, fontSize: 20),
                    ),
                  ],
                ),
              ),
            ),
            if ((detail.postscript ?? '').isNotEmpty) ...[
              const SizedBox(height: 12),
              Center(
                child: Text(
                  '备注：${detail.postscript}',
                  style: TextStyle(color: colors.muted, fontSize: 13),
                ),
              ),
            ],
            const SizedBox(height: 60),
            Divider(height: 1, indent: 30, endIndent: 30, color: colors.divider),
            _buildTimeRow(colors, '转账时间', _formatTime(detail.transTime)),
            if (received)
              _buildTimeRow(colors, '收款时间', _formatTime(detail.receiveTime)),
            const SizedBox(height: 120),
          ],
        ),
        // 收款按钮（指定收款人 + 未收款；非收款人不显示收款入口）
        if (!received && !widget.isFromSelf && isRecipient)
          Positioned(
            left: 0,
            right: 0,
            bottom: 40,
            child: Column(
              children: [
                SizedBox(
                  width: 160,
                  height: 46,
                  child: ElevatedButton(
                    onPressed: _receiving ? null : _handleReceive,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFE94B3C),
                      disabledBackgroundColor:
                          const Color(0xFFE94B3C).withValues(alpha: 0.5),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                    child: _receiving
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white),
                          )
                        : const Text(
                            '收款',
                            style:
                                TextStyle(color: Colors.white, fontSize: 16),
                          ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  '1天内未确认，将退还给对方',
                  style: TextStyle(color: colors.muted, fontSize: 12),
                ),
              ],
            ),
          ),
        // 非指定收款人：提示无法收款
        if (!received && !widget.isFromSelf && !isRecipient)
          Positioned(
            left: 0,
            right: 0,
            bottom: 60,
            child: Center(
              child: Text(
                '该转账仅指定收款人可领取',
                style: TextStyle(color: colors.muted, fontSize: 13),
              ),
            ),
          ),
      ],
    );
  }

  String _buildTitle(TransferDetail detail) {
    if (widget.isFromSelf) {
      return detail.isReceived
          ? '${detail.receiveNickname ?? '对方'}已收款'
          : '待收款';
    }
    // 收款人：detail 优先（已收款时后端回传），未收款时用消息 payload 携带的收款人
    final recipient = (detail.receiveUserId?.isNotEmpty ?? false)
        ? detail.receiveUserId
        : widget.payloadReceiveUserId?.toString();
    final isMe = recipient != null &&
        recipient.isNotEmpty &&
        recipient == AuthManager.instance.userId.toString();
    if (detail.isReceived) {
      // 非收款人视角：显示实际收款人
      return isMe ? '你已收款，资金已存入钱包' : '${detail.receiveNickname ?? '对方'}已收款';
    }
    return isMe ? '待你收款' : '待${detail.receiveNickname ?? '对方'}收款';
  }

  Widget _buildTimeRow(ThemeColors colors, String label, String value) =>
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 30, vertical: 14),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: TextStyle(color: colors.muted, fontSize: 14)),
            Text(value, style: TextStyle(color: colors.text, fontSize: 14)),
          ],
        ),
      );
}
