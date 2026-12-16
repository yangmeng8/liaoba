import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/api_client.dart';
import '../../services/pay_api.dart';
import '../../services/redpack_api.dart';
import '../../shared/app_theme.dart';
import '../../shared/im_avatar.dart';
import '../../shared/trade_password_dialog.dart';
import '../wallet/top_up_withdrawal_page.dart';

/// 转账发送结果（页面 pop 时带回，聊天页据此构造消息发送）。
class TransferSendResult {
  final String transferId;
  final num totalAmount;

  const TransferSendResult({required this.transferId, required this.totalAmount});
}

/// 转账页（仅单聊；由 app_im 迁移，密码用 liaoba 交易密码体系）。
class TransferPage extends StatefulWidget {
  /// 收款人用户编号。
  final int recipientId;

  /// 收款人昵称（可空，展示兜底用编号）。
  final String recipientNickname;

  /// 收款人头像（可空）。
  final String recipientAvatar;

  const TransferPage({
    super.key,
    required this.recipientId,
    this.recipientNickname = '',
    this.recipientAvatar = '',
  });

  @override
  State<TransferPage> createState() => _TransferPageState();
}

class _TransferPageState extends State<TransferPage> {
  final _amountController = TextEditingController();
  bool _submitting = false;
  num _balance = 0;
  bool _balanceLoaded = false;

  @override
  void initState() {
    super.initState();
    _loadBalance();
  }

  @override
  void dispose() {
    _amountController.dispose();
    super.dispose();
  }

  Future<void> _loadBalance() async {
    try {
      final wallet = await PayApi.getBalance();
      if (mounted) {
        setState(() {
          _balance = wallet.balance;
          _balanceLoaded = true;
        });
      }
    } catch (_) {
      // 余额拉取失败：按 0 展示，提交时余额校验兜底
    }
  }

  /// 金额格式化：仅数字、一个小数点、最多两位小数。
  String _formatAmount(String val) {
    val = val
        .replaceAll(RegExp(r'[^\d.]'), '')
        .replaceAll(RegExp(r'(\..*)\.'), r'$1')
        .replaceFirst(RegExp(r'^\.'), '0.')
        .replaceFirst(RegExp(r'^0+(\d)'), r'$1');

    if (val.contains('.')) {
      final parts = val.split('.');
      val =
          '${parts[0]}.${parts[1].substring(0, parts[1].length > 2 ? 2 : parts[1].length)}';
    }
    return val;
  }

  Future<void> _handlePay() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final amount = num.tryParse(_amountController.text);
    if (amount == null || amount <= 0) {
      _toast('请输入转账金额');
      return;
    }

    if (_balanceLoaded && _balance < amount) {
      _showInsufficientBalance();
      return;
    }

    final password = await showTradePasswordDialog(context);
    if (password == null || password.isEmpty || !mounted) return;
    await _handlePassword(password, amount);
  }

  /// 余额不足提示，引导去充值。
  void _showInsufficientBalance() {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: context.colors.card,
        title: Text('余额不足', style: TextStyle(color: context.colors.text)),
        content: Text('钱包余额不足，请先充值',
            style: TextStyle(color: context.colors.muted, fontSize: 14)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const TopUpAndWithdrawalPage(
                      initialMode: TopUpWithdrawalMode.topUp),
                ),
              );
            },
            child: const Text('去充值'),
          ),
        ],
      ),
    );
  }

  Future<void> _handlePassword(String password, num amount) async {
    if (_submitting) return;
    setState(() => _submitting = true);
    try {
      final transferId = await RedpackApi.transSingle(
        totalAmount: amount,
        postscript: '转账备注',
        password: password,
        receiveUserId: widget.recipientId,
      );

      if (transferId.isEmpty) {
        _toast('转账失败');
        return;
      }
      if (!mounted) return;
      // 返回结果给聊天页：由聊天页构造转账消息发送
      Navigator.of(context)
          .pop(TransferSendResult(transferId: transferId, totalAmount: amount));
    } catch (e) {
      _toast(ApiClient.errorMessage(e));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Scaffold(
      backgroundColor: colors.bg,
      body: Column(
        children: [
          // 顶栏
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
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
              child: Column(
                children: [
                  _buildRecipientSection(colors),
                  Expanded(child: _buildAmountSection(colors)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRecipientSection(ThemeColors colors) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 22, 20, 24),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        '转账给',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: colors.text,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          widget.recipientNickname.trim().isNotEmpty
                              ? widget.recipientNickname.trim()
                              : '${widget.recipientId}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: colors.text,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'ID：${widget.recipientId}',
                    style: TextStyle(fontSize: 13, color: colors.muted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            ImAvatar(
              src: widget.recipientAvatar,
              name: widget.recipientNickname,
              size: 50,
              borderRadius: const BorderRadius.all(Radius.circular(25)),
            ),
          ],
        ),
      );

  Widget _buildAmountSection(ThemeColors colors) => Container(
        decoration: BoxDecoration(
          color: colors.card,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(15)),
        ),
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  '转账金额',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: colors.text,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Expanded(
                  child: TextField(
                    controller: _amountController,
                    autofocus: true,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[\d.]')),
                    ],
                    style: TextStyle(
                      fontSize: 36,
                      fontWeight: FontWeight.w700,
                      color: colors.text,
                    ),
                    decoration: InputDecoration(
                      border: InputBorder.none,
                      isDense: true,
                      hintText: '0.00',
                      hintStyle: TextStyle(
                        fontSize: 36,
                        fontWeight: FontWeight.w700,
                        color: colors.muted,
                      ),
                    ),
                    onChanged: (val) {
                      final formatted = _formatAmount(val);
                      if (formatted != val) {
                        _amountController.text = formatted;
                        _amountController.selection = TextSelection.fromPosition(
                            TextPosition(offset: formatted.length));
                      }
                    },
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  'USDT',
                  style: TextStyle(fontSize: 20, color: colors.muted),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Divider(height: 1, color: colors.divider),
            const SizedBox(height: 10),
            Text(
              _balanceLoaded ? '钱包余额 ${formatWalletAmount(_balance)} USDT' : '',
              style: TextStyle(color: colors.muted, fontSize: 12),
            ),
            const Spacer(),
            Center(child: _buildTransferButton()),
            const SizedBox(height: 40),
          ],
        ),
      );

  Widget _buildTransferButton() => SizedBox(
        width: 160,
        height: 46,
        child: ElevatedButton(
          onPressed: _submitting ? null : _handlePay,
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFFE94B3C),
            disabledBackgroundColor:
                const Color(0xFFE94B3C).withValues(alpha: 0.5),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          child: _submitting
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white),
                )
              : const Text(
                  '转账',
                  style: TextStyle(color: Colors.white, fontSize: 16),
                ),
        ),
      );
}
