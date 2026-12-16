import 'package:flutter/material.dart';

import '../../models/redpack_models.dart';
import '../../services/auth_manager.dart';
import '../../services/redpack_api.dart';
import 'red_envelope_detail_page.dart';
import 'red_envelope_open_dialog.dart';
import 'transfer_detail_page.dart';

/// 聊天中的红包消息卡片（由 app_im 迁移）。
class RedEnvelopeCard extends StatelessWidget {
  final RedEnvelopeMessageData data;

  /// 是否自己发送（区分卡片状态文案）。
  final bool isFromSelf;

  const RedEnvelopeCard({
    super.key,
    required this.data,
    required this.isFromSelf,
  });

  static const Color _activeColor = Color(0xFFFF9D2E);
  static const Color _disabledColor = Color(0xFFFCE1C4);

  /// 当前用户是否已领取（消息内状态 + 本地缓存，最终点击时以后端为准）。
  bool get _claimed => RedpackApi.isClaimed(data.id) ||
      (data.receivedPayment == 1 && (!data.isGroup || data.records.isNotEmpty));

  Future<void> _handleTap(BuildContext context) async {
    try {
      // 以后端详情为最终状态依据
      final detail = await RedpackApi.getRedPackDetail(data.id);
      if (!context.mounted) return;

      // 当前用户已领取过 / 自己发的 / 已抢完 → 直接查看详情
      final me = AuthManager.instance.userId;
      final alreadyReceived = detail.records.any((r) => r.userId == me);
      if (alreadyReceived || isFromSelf || detail.isFinished) {
        RedpackApi.markClaimed(data.id);
        if (!context.mounted) return;
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) =>
                RedEnvelopeDetailPage(redpackId: data.id, isFromSelf: isFromSelf),
          ),
        );
        return;
      }

      // 未领取 → 显示开红包弹窗
      if (!context.mounted) return;
      showRedEnvelopeOpenDialog(
        context: context,
        detail: detail,
        onClaimed: () => RedpackApi.markClaimed(data.id),
      );
    } catch (_) {
      // 打开失败静默
    }
  }

  @override
  Widget build(BuildContext context) {
    final disabled = _claimed;
    final backgroundColor = disabled ? _disabledColor : _activeColor;

    return GestureDetector(
      onTap: () => _handleTap(context),
      child: Container(
        width: 210,
        padding: const EdgeInsets.only(top: 10),
        decoration: BoxDecoration(
          color: backgroundColor,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: disabled ? Colors.white38 : Colors.white,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Icon(
                      Icons.card_giftcard,
                      size: 22,
                      color: disabled ? _disabledColor : _activeColor,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      data.postscript,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Divider(height: 1, color: Colors.white.withValues(alpha: 0.85)),
            Padding(
              padding: const EdgeInsets.only(left: 14, top: 6, bottom: 8),
              child: Text(
                '红包',
                style: TextStyle(
                  fontSize: 11,
                  color: Colors.white.withValues(alpha: 0.85),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 聊天中的转账消息卡片（由 app_im 迁移）。
class TransferCard extends StatelessWidget {
  final TransferMessageData data;

  /// 是否自己发送。
  final bool isFromSelf;

  const TransferCard({
    super.key,
    required this.data,
    required this.isFromSelf,
  });

  static const Color _activeColor = Color(0xFFFF9D2E);
  static const Color _disabledColor = Color(0xFFFCE1C4);

  /// 是否已收款（消息内状态 + 本地缓存，最终点击时以后端为准）。
  bool get _received =>
      RedpackApi.isClaimed(data.id) || data.receivedPayment == 1;

  Future<void> _handleTap(BuildContext context) async {
    try {
      final detail = await RedpackApi.getTransferDetail(data.id);
      if (detail.isReceived) {
        RedpackApi.markClaimed(data.id);
      }
      if (!context.mounted) return;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) =>
              TransferDetailPage(transferId: data.id, isFromSelf: isFromSelf),
        ),
      );
    } catch (_) {
      // 打开失败静默
    }
  }

  @override
  Widget build(BuildContext context) {
    final received = _received;
    final backgroundColor = received ? _disabledColor : _activeColor;

    // 收款方未收款 → 请收款；已收款 → 已收款
    // 转账方未收款 → 你发起一笔转账；已收款 → 对方已收款
    final String desc;
    if (isFromSelf) {
      desc = received ? '对方已收款' : '你发起一笔转账';
    } else {
      desc = received ? '已收款' : '请收款';
    }

    return GestureDetector(
      onTap: () => _handleTap(context),
      child: Container(
        width: 210,
        padding: const EdgeInsets.only(top: 10),
        decoration: BoxDecoration(
          color: backgroundColor,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: received ? Colors.white38 : Colors.white,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Icon(
                      Icons.currency_exchange,
                      size: 22,
                      color: received ? _disabledColor : _activeColor,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${_formatAmount(data.totalAmount)} USDT',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          desc,
                          style: const TextStyle(
                              fontSize: 11, color: Color(0xFFFFE7CE)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Divider(height: 1, color: Colors.white.withValues(alpha: 0.85)),
            Padding(
              padding: const EdgeInsets.only(left: 14, top: 6, bottom: 8),
              child: Text(
                '转账',
                style: TextStyle(
                  fontSize: 11,
                  color: Colors.white.withValues(alpha: 0.85),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _formatAmount(num amount) {
    final s = amount.toString();
    return s.endsWith('.0') ? '${s.substring(0, s.length - 2)}.00' : s;
  }
}
