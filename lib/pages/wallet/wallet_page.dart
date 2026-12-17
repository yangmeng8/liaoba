import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../services/pay_api.dart';
import '../../shared/app_colors.dart';
import '../../shared/app_theme.dart';
import 'top_up_withdrawal_page.dart';
import 'wallet_records_page.dart';

/// 钱包页（「我的 → 钱包」入口；参考微信零钱布局：
/// 余额主卡 + 提现/充值双按钮，充值为主操作用主题色）。
class WalletPage extends StatefulWidget {
  const WalletPage({super.key});

  @override
  State<WalletPage> createState() => _WalletPageState();
}

class _WalletPageState extends State<WalletPage> {
  WalletBalance? _balance;
  bool _failed = false;

  /// 余额刷新订阅：充值到账/提现成功/C2C 交易后广播刷新。
  StreamSubscription<void>? _refreshSub;

  @override
  void initState() {
    super.initState();
    _loadBalance();
    _refreshSub = balanceRefreshSignal.stream.listen((_) => _loadBalance());
  }

  @override
  void dispose() {
    _refreshSub?.cancel();
    super.dispose();
  }

  void _loadBalance() {
    PayApi.getBalance().then((b) {
      if (mounted) {
        setState(() {
          _balance = b;
          _failed = false;
        });
      }
    }).catchError((_) {
      if (mounted) setState(() => _failed = true);
    });
  }

  /// 进入充值/提现页；返回后刷新余额。
  Future<void> _openTopUpWithdrawal(TopUpWithdrawalMode mode) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => TopUpAndWithdrawalPage(initialMode: mode),
    ));
    _loadBalance();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Scaffold(
      backgroundColor: colors.bg,
      body: Column(
        children: [
          // 顶栏：返回、标题、钱包记录入口
          Container(
            color: colors.surface,
            child: SafeArea(
              bottom: false,
              child: SizedBox(
                height: 64,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    if (Navigator.of(context).canPop())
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
                      '钱包',
                      style: TextStyle(
                        color: colors.surfaceText,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: IconButton(
                        tooltip: '钱包记录',
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                              builder: (_) => const WalletRecordsPage()),
                        ),
                        icon: Icon(Icons.receipt_long_outlined,
                            color: colors.surfaceText, size: 22),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
              children: [
                _buildBalanceCard(colors),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 余额主卡：USDT 图标 + 「我的零钱」+ 金额（USDT 单位在左）+ 提现/充值按钮。
  Widget _buildBalanceCard(ThemeColors colors) {
    final text = _balance != null
        ? formatWalletAmount(_balance!.balance)
        : (_failed ? '--' : '…');
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          // 币种图标
        SvgPicture.asset('assets/icon_usdt.svg',
                width: 56, height: 56),
          
          const SizedBox(height: 12),
          Text(
            '我的零钱',
            style: TextStyle(color: colors.text, fontSize: 13),
          ),
          const SizedBox(height: 6),
          // 金额：USDT 单位在金额左侧（小字），与数字顶部对齐
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 数字字形（40号）实际顶部比行框顶更低，USDT 下移补齐视觉顶对齐
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'USDT',
                  style:
                      TextStyle(color: colors.text, fontSize: 16, height: 1),
                ),
              ),
              const SizedBox(width: 8),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  text,
                  style: TextStyle(
                    color: colors.text,
                    fontSize: 40,
                    fontWeight: FontWeight.w700,
                    height: 1, // 去除行距，与左侧单位真正顶部对齐
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 28),
          // 提现（次要底 + 主题色文字）/ 充值（主题色底 + 白色文字）
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 44,
                  child: ElevatedButton(
                    onPressed: () =>
                        _openTopUpWithdrawal(TopUpWithdrawalMode.withdrawal),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: colors.sectionBg,
                      foregroundColor: Colors.black,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    child: const Text('提现',
                        style: TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w700)),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: SizedBox(
                  height: 44,
                  child: ElevatedButton(
                    onPressed: () =>
                        _openTopUpWithdrawal(TopUpWithdrawalMode.topUp),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.lime,
                      foregroundColor: Colors.black,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    child: const Text('充值',
                        style: TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w700)),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
