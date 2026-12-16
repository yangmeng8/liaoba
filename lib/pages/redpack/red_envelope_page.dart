import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/api_client.dart';
import '../../services/pay_api.dart';
import '../../services/redpack_api.dart';
import '../../shared/app_theme.dart';
import '../../shared/trade_password_dialog.dart';
import '../wallet/top_up_withdrawal_page.dart';

/// 红包发送结果（页面 pop 时带回，聊天页据此构造消息发送）。
class RedEnvelopeSendResult {
  final String redpackId;
  final num totalAmount;
  final int total;
  final String postscript;

  const RedEnvelopeSendResult({
    required this.redpackId,
    required this.totalAmount,
    required this.total,
    required this.postscript,
  });
}

/// 发红包页（单聊/群聊；由 app_im 迁移，密码用 liaoba 交易密码体系）。
class RedEnvelopePage extends StatefulWidget {
  /// 单聊对方用户编号（群聊传 0）。
  final int targetUserId;

  /// 群成员数量（群红包个数上限）。
  final int groupMemberCount;

  const RedEnvelopePage({
    super.key,
    this.targetUserId = 0,
    this.groupMemberCount = 0,
  });

  @override
  State<RedEnvelopePage> createState() => _RedEnvelopePageState();
}

class _RedEnvelopePageState extends State<RedEnvelopePage> {
  bool get isGroup => widget.targetUserId == 0;

  final _amountController = TextEditingController();
  final _countController = TextEditingController();
  final _messageController = TextEditingController();

  bool _tipsVisible = false;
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
    _countController.dispose();
    _messageController.dispose();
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
      // 余额拉取失败：按 0 展示，提交时余额校验会兜底提示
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

    final amount = double.tryParse(val) ?? 0;
    // 单聊单个红包超 200 提示
    if (!_tipsVisible && amount > 200 && !isGroup) {
      setState(() => _tipsVisible = true);
    } else if (_tipsVisible && amount <= 200) {
      setState(() => _tipsVisible = false);
    }
    return val;
  }

  String get _displayAmount {
    final text = _amountController.text;
    if (text.isEmpty) return '0.00';
    return text.contains('.') ? text : '$text.00';
  }

  Future<void> _handleSubmit() async {
    final amount = num.tryParse(_amountController.text);
    if (amount == null || amount <= 0) {
      _toast('请输入红包金额');
      return;
    }

    int count = 1;
    if (isGroup) {
      count = int.tryParse(_countController.text) ?? 0;
      if (count <= 0) {
        _toast('请输入红包个数');
        return;
      }
      if (widget.groupMemberCount > 0 && count > widget.groupMemberCount) {
        _toast('最多可发送${widget.groupMemberCount}个红包');
        return;
      }
    }

    if (_balanceLoaded && _balance < amount) {
      _showInsufficientBalance();
      return;
    }

    final password = await showTradePasswordDialog(context);
    if (password == null || password.isEmpty || !mounted) return;
    await _handlePassword(password, amount, count);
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

  Future<void> _handlePassword(String password, num amount, int count) async {
    if (_submitting) return;
    setState(() => _submitting = true);

    final postscript = _messageController.text.trim().isNotEmpty
        ? _messageController.text.trim()
        : '恭喜发财，大吉大利';

    try {
      final redpackId = isGroup
          ? await RedpackApi.sendGroupRedPack(
              totalAmount: amount,
              total: count,
              postscript: postscript,
              password: password,
            )
          : await RedpackApi.sendSingleRedPack(
              totalAmount: amount,
              total: count,
              postscript: postscript,
              password: password,
              receiveUserId: widget.targetUserId,
            );

      if (redpackId.isEmpty) {
        _toast('红包发送失败');
        return;
      }

      if (!mounted) return;
      // 返回结果给聊天页：由聊天页构造红包消息发送
      Navigator.of(context).pop(RedEnvelopeSendResult(
        redpackId: redpackId,
        totalAmount: amount,
        total: count,
        postscript: postscript,
      ));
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
          // 顶栏（红包红）
          Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [Color(0xFFF95F37), Color(0xFFE94B3C)],
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
              ),
            ),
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
                        icon: const Icon(Icons.chevron_left,
                            size: 34, color: Colors.white),
                      ),
                    ),
                    const Text(
                      '发红包',
                      style: TextStyle(
                        color: Colors.white,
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
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                children: [
                  if (_tipsVisible)
                    Container(
                      width: double.infinity,
                      color: const Color(0xFFFFF1F0),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 8),
                      child: const Row(
                        children: [
                          Icon(Icons.warning_amber_rounded,
                              color: Color(0xFFE94B3C), size: 18),
                          SizedBox(width: 6),
                          Text('单个红包最多200',
                              style: TextStyle(
                                  color: Color(0xFFE94B3C), fontSize: 13)),
                        ],
                      ),
                    ),
                  if (!isGroup) _buildSingleSection(colors),
                  if (isGroup) _buildGroupSection(colors),
                  const SizedBox(height: 26),
                  // 余额
                  Center(
                    child: Text(
                      _balanceLoaded ? '钱包余额 ${formatWalletAmount(_balance)} USDT' : '',
                      style: TextStyle(color: colors.muted, fontSize: 12),
                    ),
                  ),
                  const SizedBox(height: 16),
                  _buildAmountDisplay(colors),
                  const SizedBox(height: 28),
                  _buildSendButton(),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 单聊红包：单个金额 + 祝福语。
  Widget _buildSingleSection(ThemeColors colors) => Column(
        children: [
          _buildFieldCell(
            colors: colors,
            label: '单个金额',
            child: _buildAmountField(colors),
            suffix: const Text(' USDT'),
          ),
          const SizedBox(height: 10),
          _buildFieldCell(
            colors: colors,
            child: TextField(
              controller: _messageController,
              style: TextStyle(color: colors.text, fontSize: 15),
              decoration: InputDecoration(
                border: InputBorder.none,
                isDense: true,
                hintText: '恭喜发财，大吉大利',
                hintStyle: TextStyle(color: colors.muted, fontSize: 15),
              ),
            ),
          ),
        ],
      );

  /// 群聊红包：个数 + 总金额 + 祝福语。
  Widget _buildGroupSection(ThemeColors colors) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildFieldCell(
            colors: colors,
            label: '红包个数',
            child: TextField(
              controller: _countController,
              keyboardType: TextInputType.number,
              textAlign: TextAlign.right,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              onChanged: (_) => setState(() {}),
              style: TextStyle(
                  color: colors.text,
                  fontSize: 15,
                  fontWeight: FontWeight.w700),
              decoration: InputDecoration(
                border: InputBorder.none,
                isDense: true,
                hintText: '0',
                hintStyle: TextStyle(color: colors.muted, fontSize: 15),
              ),
            ),
            suffix: const Text(' 个'),
          ),
          if (widget.groupMemberCount > 0) ...[
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Text(
                '本群${widget.groupMemberCount}人',
                style: TextStyle(color: colors.muted, fontSize: 13),
              ),
            ),
          ],
          const SizedBox(height: 12),
          _buildFieldCell(
            colors: colors,
            label: '总金额',
            child: _buildAmountField(colors),
            suffix: const Text(' USDT'),
          ),
          const SizedBox(height: 10),
          _buildFieldCell(
            colors: colors,
            child: TextField(
              controller: _messageController,
              style: TextStyle(color: colors.text, fontSize: 15),
              decoration: InputDecoration(
                border: InputBorder.none,
                isDense: true,
                hintText: '恭喜发财，大吉大利',
                hintStyle: TextStyle(color: colors.muted, fontSize: 15),
              ),
            ),
          ),
        ],
      );

  Widget _buildAmountField(ThemeColors colors) => TextField(
        controller: _amountController,
        keyboardType:
            const TextInputType.numberWithOptions(decimal: true),
        textAlign: TextAlign.right,
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[\d.]'))],
        onChanged: (val) {
          final formatted = _formatAmount(val);
          if (formatted != val) {
            _amountController.text = formatted;
            _amountController.selection =
                TextSelection.fromPosition(TextPosition(offset: formatted.length));
          } else {
            setState(() {});
          }
        },
        style: TextStyle(
            color: colors.text, fontSize: 15, fontWeight: FontWeight.w700),
        decoration: InputDecoration(
          border: InputBorder.none,
          isDense: true,
          hintText: '0.00',
          hintStyle: TextStyle(color: colors.muted, fontSize: 15),
        ),
      );

  Widget _buildFieldCell({
    required ThemeColors colors,
    String? label,
    Widget? child,
    Widget? suffix,
  }) =>
      Container(
        height: 50,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: colors.card,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: colors.divider),
        ),
        child: Row(
          children: [
            if (label != null) ...[
              Text(label,
                  style: TextStyle(color: colors.text, fontSize: 15)),
              const SizedBox(width: 12),
            ],
            Expanded(child: child ?? const SizedBox.shrink()),
            if (suffix != null) suffix,
          ],
        ),
      );

  Widget _buildAmountDisplay(ThemeColors colors) => Row(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(
            _displayAmount,
            style: TextStyle(
              color: colors.text,
              fontSize: 36,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            'USDT',
            style: TextStyle(color: colors.muted, fontSize: 20),
          ),
        ],
      );

  Widget _buildSendButton() => Center(
        child: SizedBox(
          width: 160,
          height: 46,
          child: ElevatedButton(
            onPressed: _submitting ? null : _handleSubmit,
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFE94B3C),
              disabledBackgroundColor: const Color(0xFFE94B3C).withValues(alpha: 0.5),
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
                    '塞钱进红包',
                    style: TextStyle(color: Colors.white, fontSize: 16),
                  ),
          ),
        ),
      );
}
