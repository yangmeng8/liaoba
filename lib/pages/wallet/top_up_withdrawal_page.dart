import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../services/api_client.dart';
import '../../services/pay_api.dart';
import '../../shared/app_colors.dart';
import '../../shared/app_theme.dart';
import '../../shared/app_toast.dart';
import '../../shared/trade_password_dialog.dart';
import 'wallet_records_page.dart';

/// 充值/提现页（由 one_u 项目迁移；IM 端仅 USDT，
/// 无转账模式与 OneU 余额，接口走 /app-api/pay/wallet/*）。
enum TopUpWithdrawalMode { topUp, withdrawal }

class TopUpAndWithdrawalPage extends StatefulWidget {
  const TopUpAndWithdrawalPage({
    super.key,
    this.initialMode = TopUpWithdrawalMode.topUp,
  });

  final TopUpWithdrawalMode initialMode;

  @override
  State<TopUpAndWithdrawalPage> createState() => _TopUpAndWithdrawalPageState();
}

class _TopUpAndWithdrawalPageState extends State<TopUpAndWithdrawalPage> {
  late TopUpWithdrawalMode _mode;
  num _usdtBalance = 0;
  bool _balanceLoading = true;

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    _loadBalance();
  }

  Future<void> _loadBalance() async {
    try {
      final wallet = await PayApi.getBalance();
      if (!mounted) return;
      setState(() {
        _usdtBalance = wallet.balance;
        _balanceLoading = false;
      });
      // 余额变化（充值到账/提现后回调本函数）：广播给「我的」余额胶囊
      balanceRefreshSignal.add(null);
    } catch (_) {
      if (!mounted) return;
      setState(() => _balanceLoading = false);
    }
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
                    if (!isInsideDialog(context))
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
                      _mode == TopUpWithdrawalMode.topUp ? '充值' : '提现',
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
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _BalanceCard(
                      usdtBalance: formatWalletAmount(_usdtBalance),
                      loading: _balanceLoading,
                    ),
                    const SizedBox(height: 14),
                    _ModeSwitch(
                      mode: _mode,
                      onChanged: (mode) => setState(() => _mode = mode),
                    ),
                    const SizedBox(height: 16),
                    if (_mode == TopUpWithdrawalMode.topUp)
                      _TopUpForm(onBalanceChanged: _loadBalance)
                    else
                      _WithdrawalForm(
                        availableUsdt: _usdtBalance,
                        onWithdrawSuccess: _loadBalance,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 桌面端弹框内嵌时无外层路由可 pop，隐藏返回键。
/// 通过 Navigator.canPop 判断（弹框内嵌套 Navigator 首页 canPop=false）。
bool isInsideDialog(BuildContext context) =>
    !Navigator.of(context).canPop();

/// USDT 余额卡（仅 USDT，无 OneU）。
class _BalanceCard extends StatelessWidget {
  const _BalanceCard({required this.usdtBalance, required this.loading});

  final String usdtBalance;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          // 币种图标（与钱包页同款）
          SvgPicture.asset('assets/icon_usdt.svg', width: 56, height: 56),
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
              // 数字字形实际顶部比行框顶更低，USDT 下移补齐视觉顶对齐
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'USDT',
                  style: TextStyle(color: colors.text, fontSize: 16, height: 1),
                ),
              ),
              const SizedBox(width: 8),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  loading ? '…' : usdtBalance,
                  style: TextStyle(
                    color: colors.text,
                    fontSize: 40,
                    fontWeight: FontWeight.w700,
                    height: 1,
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

/// 充值/提现模式切换（两张卡）。
class _ModeSwitch extends StatelessWidget {
  const _ModeSwitch({required this.mode, required this.onChanged});

  final TopUpWithdrawalMode mode;
  final ValueChanged<TopUpWithdrawalMode> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _ModeCard(
            selected: mode == TopUpWithdrawalMode.topUp,
            title: '充值',
            icon: Icons.download_rounded,
            onTap: () => onChanged(TopUpWithdrawalMode.topUp),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _ModeCard(
            selected: mode == TopUpWithdrawalMode.withdrawal,
            title: '提现',
            icon: Icons.upload_rounded,
            onTap: () => onChanged(TopUpWithdrawalMode.withdrawal),
          ),
        ),
      ],
    );
  }
}

class _ModeCard extends StatelessWidget {
  const _ModeCard({
    required this.selected,
    required this.title,
    required this.icon,
    required this.onTap,
  });

  final bool selected;
  final String title;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 64,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: colors.card,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? AppColors.lime : colors.divider,
            width: 1.2,
          ),
        ),
        child: Row(
          children: [
            Text(
              title,
              style: TextStyle(
                color: colors.text,
                fontSize: 17,
                fontWeight: FontWeight.w700,
              ),
            ),
            const Spacer(),
            Icon(icon,
                size: 24, color: selected ? AppColors.lime : colors.muted),
          ],
        ),
      ),
    );
  }
}

/// 充值表单：网络（TRON）+ 金额输入 + 前往充值 / 查询充值订单 + 提示。
class _TopUpForm extends StatefulWidget {
  const _TopUpForm({required this.onBalanceChanged});

  final Future<void> Function() onBalanceChanged;

  @override
  State<_TopUpForm> createState() => _TopUpFormState();
}

class _TopUpFormState extends State<_TopUpForm> {
  final _amountController = TextEditingController();

  @override
  void dispose() {
    _amountController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionLabel('选择网络'),
        const SizedBox(height: 10),
        const _StaticNetworkField(),
        const SizedBox(height: 18),
        const _SectionLabel('充值金额'),
        const SizedBox(height: 10),
        _AmountField(controller: _amountController, hint: '请输入充值金额'),
        const SizedBox(height: 20),
        _PrimaryButton(text: '前往充值', onTap: () => _openTopUpInfo(context)),
        const SizedBox(height: 12),
        _SecondaryButton(
          text: '查询充值订单',
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) =>
                const WalletRecordsPage(initialTab: WalletRecordTab.deposit),
          )),
        ),
        const SizedBox(height: 26),
        const _SectionLabel('温馨提示'),
        const SizedBox(height: 10),
        const _TipBox(lines: [
          '1. 请勿向上述地址充值任何非 USDT 资产，否则资产将不可找回。',
          '2. 充值金额需与订单金额一致，否则可能无法及时到账。',
          '3. 转账时请妥善填写备注（如有），系统将自动匹配入账。',
          '4. 充值完成后一般 1-5 分钟内到账，如长时间未到账请联系客服。',
        ]),
      ],
    );
  }

  void _openTopUpInfo(BuildContext context) {
    // 金额可先在表单输入；面板预填，未填时在面板内输入
    showTopUpInformationSheet(context,
        chain: 'tron_shasta',
        initialAmount: _amountController.text.trim(),
        onBalanceChanged: widget.onBalanceChanged);
  }
}

/// 提现表单：地址 + 金额（全部）+ 到账/手续费 + 确认。
class _WithdrawalForm extends StatefulWidget {
  const _WithdrawalForm({
    required this.availableUsdt,
    required this.onWithdrawSuccess,
  });

  final num availableUsdt;
  final Future<void> Function() onWithdrawSuccess;

  @override
  State<_WithdrawalForm> createState() => _WithdrawalFormState();
}

class _WithdrawalFormState extends State<_WithdrawalForm> {
  /// 提现配置（最低金额 + 手续费比例，接口拉取；失败时兜底不阻塞提交校验）。
  WithdrawConfig? _config;

  final _addressController = TextEditingController();
  final _amountController = TextEditingController();
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    PayApi.getWithdrawConfig().then((config) {
      if (mounted) setState(() => _config = config);
    }).catchError((_) {
      // 配置拉取失败：hint/手续费退化为无配置展示，提交校验跳过下限
    });
    _amountController.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _addressController.dispose();
    _amountController.dispose();
    super.dispose();
  }

  num get _inputAmount => num.tryParse(_amountController.text.trim()) ?? 0;

  /// 手续费 = 输入金额 × 手续费比例（配置未加载时按 0 展示）。
  num get _fee => _config != null ? _inputAmount * _config!.feeRate : 0;

  num get _arrivedAmount => (_inputAmount - _fee).clamp(0, double.infinity);

  Future<void> _submitWithdrawal() async {
    if (_isSubmitting) return;
    final address = _addressController.text.trim();
    final amount = _inputAmount;
    if (address.isEmpty) {
      _showError('请输入提现地址');
      return;
    }
    if (amount <= 0 || amount > widget.availableUsdt) {
      _showError('提现金额无效或超过可用余额');
      return;
    }
    if (_config != null && amount < _config!.withdrawMin) {
      _showError('最小提现金额为 ${formatWalletAmount(_config!.withdrawMin)} USDT');
      return;
    }

    // 提现需交易密码：弹出交易密码输入框（未设置时引导去设置）
    final password = await showTradePasswordDialog(context);
    if (password == null || password.isEmpty || !mounted) return;

    setState(() => _isSubmitting = true);
    // 提交前先算好到账金额（清空输入后 getter 归零，弹框需用快照值）
    final arrivedAmount = _arrivedAmount;
    try {
      await PayApi.withdraw(
        amount: amount,
        toAddress: address,
        tradePassword: password,
      );
      _addressController.clear();
      _amountController.clear();
      await widget.onWithdrawSuccess();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          backgroundColor: Theme.of(context).colorScheme.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.check_circle_outline,
                  color: Color(0xFF27B38B), size: 56),
              const SizedBox(height: 12),
              const Text('提现申请已提交',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text(
                '到账金额 ${formatWalletAmount(arrivedAmount)} USDT',
                style: const TextStyle(fontSize: 13, color: Colors.grey),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('知道了'),
            ),
          ],
        ),
      );
    } catch (e) {
      _showError(ApiClient.errorMessage(e));
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const _SectionLabel('币种'),
                  const SizedBox(height: 10),
                  _StaticNetworkField(
                    name: 'USDT',
                    icon: SvgPicture.asset('assets/icon_usdt.svg',
                        width: 24, height: 24),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const _SectionLabel('网络'),
                  const SizedBox(height: 10),
                  const _StaticNetworkField(name: 'TRON'),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        const _SectionLabel('提现地址'),
        const SizedBox(height: 10),
        _AddressInput(controller: _addressController),
        const SizedBox(height: 18),
        Row(
          children: [
            const _SectionLabel('提现金额'),
            const Spacer(),
            Text(
              '余额 ${formatWalletAmount(widget.availableUsdt)} USDT',
              style: TextStyle(
                color: colors.muted,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _AmountField(
          controller: _amountController,
          hint: _config != null
              ? '最小提现 ${formatWalletAmount(_config!.withdrawMin)} USDT'
              : '请输入提现金额',
          suffixAction: '全部',
          onSuffixTap: () {
            _amountController.text = formatWalletAmount(widget.availableUsdt);
          },
        ),
        const SizedBox(height: 12),
        Text(
          '到账金额 ${formatWalletAmount(_arrivedAmount)} USDT',
          style: TextStyle(color: colors.muted, fontSize: 13),
        ),
        const SizedBox(height: 4),
        Text(
          _config != null
              ? '手续费率 ${formatWalletAmount(_config!.feeRate * 100)}%'
                ' · 手续费 ${formatWalletAmount(_fee)} USDT'
              : '手续费 ${formatWalletAmount(_fee)} USDT',
          style: TextStyle(color: colors.muted, fontSize: 13),
        ),
        const SizedBox(height: 22),
        _PrimaryButton(
          text: '确认提现',
          busy: _isSubmitting,
          onTap: _submitWithdrawal,
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 充值信息面板（bottom sheet）：创建订单 → 展示二维码/地址 → 轮询到账
// ---------------------------------------------------------------------------

Future<void> showTopUpInformationSheet(
  BuildContext context, {
  required String chain,
  String initialAmount = '',
  required Future<void> Function() onBalanceChanged,
  DepositOrder? existingOrder,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    isDismissible: false,
    enableDrag: false,
    builder: (context) => TopUpInformationSheet(
      chain: chain,
      initialAmount: initialAmount,
      onBalanceChanged: onBalanceChanged,
      existingOrder: existingOrder,
    ),
  );
}

class TopUpInformationSheet extends StatefulWidget {
  const TopUpInformationSheet({
    super.key,
    required this.chain,
    this.initialAmount = '',
    required this.onBalanceChanged,
    this.existingOrder,
  });

  final String chain;
  final String initialAmount;
  final Future<void> Function() onBalanceChanged;

  /// 已有充值订单（钱包记录点击进入）：跳过创建直接展示订单信息。
  final DepositOrder? existingOrder;

  @override
  State<TopUpInformationSheet> createState() => _TopUpInformationSheetState();
}

class _TopUpInformationSheetState extends State<TopUpInformationSheet> {
  // late 初始化器可访问 widget：预填表单里已输入的金额
  late final _amountController =
      TextEditingController(text: widget.initialAmount);

  DepositOrder? _order;
  bool _loading = false;
  bool _busy = false;
  String? _error;
  Timer? _countdownTimer;
  Timer? _pollTimer;
  int _remainingSeconds = 0;
  bool _isPolling = false;
  bool _isCompleting = false;

  @override
  void initState() {
    super.initState();
    // 钱包记录点进：直接展示已有订单（倒计时 + 轮询照常）
    final order = widget.existingOrder;
    if (order != null) {
      _order = order;
      _remainingSeconds = _secondsLeft(order.expiresAt);
      _startTimers();
    }
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _pollTimer?.cancel();
    _amountController.dispose();
    super.dispose();
  }

  Future<void> _createOrder() async {
    final amount = num.tryParse(_amountController.text.trim()) ?? 0;
    if (amount <= 0) {
      setState(() => _error = '请输入正确的充值金额');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final order =
          await PayApi.createDepositOrder(amount: amount, chain: widget.chain);
      if (!mounted) return;
      setState(() {
        _order = order;
        _loading = false;
        _remainingSeconds = _secondsLeft(order.expiresAt);
      });
      _startTimers();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = ApiClient.errorMessage(e);
      });
    }
  }

  void _startTimers() {
    _countdownTimer?.cancel();
    _pollTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _order == null) return;
      if (_remainingSeconds <= 0) {
        _countdownTimer?.cancel();
        return;
      }
      setState(() => _remainingSeconds--);
    });
    _pollTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      _refreshOrder();
    });
  }

  Future<void> _refreshOrder() async {
    final order = _order;
    if (!mounted || order == null || _isPolling || _isCompleting) return;
    _isPolling = true;
    try {
      final latest = await PayApi.getDepositOrder(order.orderNo);
      if (!mounted) return;
      setState(() {
        _order = latest;
        _remainingSeconds = _secondsLeft(latest.expiresAt);
      });
      final message = _completionMessageFor(latest.status);
      if (message != null) {
        _finishOrder(message);
      } else if (_remainingSeconds <= 0) {
        _pollTimer?.cancel();
      }
    } catch (_) {
      // 网络抖动继续轮询
    } finally {
      _isPolling = false;
    }
  }

  /// 订单终态文案；null 表示未终态（继续轮询）。
  String? _completionMessageFor(int status) {
    switch (status) {
      case 1:
      case 2:
        return '充值已到账';
      case 3:
        return '充值订单已过期';
      case 5:
        return '充值订单被拒绝';
      case 6:
        return '充值订单已取消';
      default:
        return null;
    }
  }

  void _finishOrder(String message) {
    if (_isCompleting || !mounted) return;
    _isCompleting = true;
    _pollTimer?.cancel();
    _countdownTimer?.cancel();
    unawaited(widget.onBalanceChanged());
    // 不自动关闭充值信息面板：状态（倒计时区/按钮）随轮询更新，用户手动关闭
    showFloatingToast(context, message);
  }

  Future<void> _cancelOrder() async {
    final order = _order;
    if (_busy || order == null) return;
    setState(() => _busy = true);
    try {
      await PayApi.cancelDepositOrder(order.orderNo);
      if (!mounted) return;
      // 不关闭面板：拉取最新订单（终态由 _finishOrder 提示），
      // 倒计时区显示「已取消」、隐藏取消按钮
      setState(() => _isCompleting = false);
      _pollTimer?.cancel();
      _countdownTimer?.cancel();
      await _refreshOrder();
    } catch (e) {
      if (!mounted) return;
      // 弹框内 SnackBar 会被 bottom sheet 遮挡，改用根 Overlay 悬浮 toast
      showFloatingToast(context, ApiClient.errorMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copyText(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    // 弹框内 SnackBar 会被 bottom sheet 遮挡，改用根 Overlay 悬浮 toast
    showFloatingToast(context, '已复制');
  }

  int _secondsLeft(DateTime? expiresAt) {
    if (expiresAt == null) return 0;
    final diff = expiresAt.difference(DateTime.now()).inSeconds;
    return diff < 0 ? 0 : diff;
  }

  String _formatCountdown(int totalSeconds) {
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  /// 倒计时区文案：已取消订单显示「已取消」；倒计时归零显示「已过期」。
  String get _countdownDisplayText {
    final status = _order?.status ?? 0;
    if (status == 6) return '已取消';
    if (_remainingSeconds > 0) return _formatCountdown(_remainingSeconds);
    return '已过期';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return FractionallySizedBox(
      heightFactor: 0.92,
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
              child: SizedBox(
                height: 48,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Text(
                      '充值信息',
                      style: TextStyle(
                        color: colors.text,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: Icon(Icons.close_rounded, color: colors.text),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(14, 4, 14, 20),
                child: _order != null
                    ? _buildOrderContent(context)
                    : _buildAmountInput(colors),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 第一步：输入金额创建订单。
  Widget _buildAmountInput(ThemeColors colors) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionLabel('充值金额（USDT）'),
        const SizedBox(height: 10),
        _AmountField(controller: _amountController, hint: '请输入充值金额'),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(_error!, style: const TextStyle(color: Colors.red, fontSize: 13)),
        ],
        const SizedBox(height: 20),
        _PrimaryButton(
          text: '创建充值订单',
          busy: _loading,
          onTap: _createOrder,
        ),
        const SizedBox(height: 26),
        const _SectionLabel('温馨提示'),
        const SizedBox(height: 10),
        const _TipBox(lines: [
          '1. 请勿向充值地址转入任何非 USDT 资产，否则资产将不可找回。',
          '2. 充值金额需与订单金额一致，否则可能无法及时到账。',
          '3. 充值完成后一般 1-5 分钟内到账，如长时间未到账请联系客服。',
        ]),
      ],
    );
  }

  /// 第二步：订单详情（金额/订单号/倒计时/二维码/地址）。
  Widget _buildOrderContent(BuildContext context) {
    final colors = context.colors;
    final order = _order!;
    final network =
        order.networkLabel.isNotEmpty ? order.networkLabel : order.chain;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 金额 + 订单号
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: colors.card,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            children: [
           
              // 应付金额（requestAmount 原样展示，不控制小数位数）
              Row(
                children: [
                  Text('支付金额',
                      style: TextStyle(color: colors.muted, fontSize: 13)),
                  const Spacer(),
                  Text(
                    '${order.payableAmount} ${order.token.isEmpty ? 'USDT' : order.token}',
                    style: TextStyle(
                        color: colors.text,
                        fontSize: 15,
                        fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(width: 8),
                  // 复制支付金额
                  InkWell(
                    onTap: () => _copyText('${order.payableAmount}'),
                    borderRadius: BorderRadius.circular(18),
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Icon(Icons.copy_rounded,
                          color: colors.muted, size: 17),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Text('充值订单',
                      style: TextStyle(color: colors.muted, fontSize: 13)),
                  Expanded(
                    child: Text(
                      order.orderNo,
                      textAlign: TextAlign.right,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: colors.text,
                          fontSize: 14,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                  const SizedBox(width: 4),
                  InkWell(
                    onTap: () => _copyText(order.orderNo),
                    borderRadius: BorderRadius.circular(18),
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Icon(Icons.copy_rounded,
                          color: colors.muted, size: 17),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // 支付倒计时
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: colors.card,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: colors.divider),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text('支付倒计时',
                      style: TextStyle(
                          color: colors.text,
                          fontSize: 14,
                          fontWeight: FontWeight.w700)),
                  const Spacer(),
                  Text(
                    _countdownDisplayText,
                    style: const TextStyle(
                        color: Color(0xFFE5A000),
                        fontSize: 15,
                        fontWeight: FontWeight.w700),
                  ),
                ],
              ),
          
              const SizedBox(height: 12),
              // 注意事项
              Text(
                '注意',
                style: TextStyle(
                    color: const Color(0xFFE5484D),
                    fontSize: 12,
                    fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text(
                '请在支付倒计时内完成支付,否则无法到账，\n'
                '到账金额需与上方订单金额一致,否则无法确认到账!!',
                style: const TextStyle(
                    color: Color(0xFFE5484D), fontSize: 12, height: 1.5),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // 二维码
        Center(
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: QrImageView(
                  data: order.depositAddress,
                  version: QrVersions.auto,
                  size: 160,
                  backgroundColor: Colors.white,
                ),
              ),
              const SizedBox(height: 8),
              Text(network,
                  style: TextStyle(color: colors.muted, fontSize: 13)),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // 充值地址
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('充值地址',
                style: TextStyle(color: colors.muted, fontSize: 13)),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
              decoration: BoxDecoration(
                color: colors.card,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      order.depositAddress,
                      style: TextStyle(
                          color: colors.text,
                          fontSize: 13,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                  InkWell(
                    onTap: () => _copyText(order.depositAddress),
                    borderRadius: BorderRadius.circular(18),
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Icon(Icons.copy_rounded,
                          color: colors.muted, size: 18),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        // 取消充值按钮：仅待支付订单显示（已取消/过期/到账等终态无取消意义）
        if ((_order?.status ?? 0) == 0)
          _PrimaryButton(
            text: '取消充值',
            busy: _busy,
            onTap: _cancelOrder,
          ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 通用小组件
// ---------------------------------------------------------------------------

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(
        color: context.colors.muted,
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
    );
  }
}

/// 网络静态展示卡（充值只有 TRON 单网络，无需下拉）。
class _StaticNetworkField extends StatelessWidget {
  const _StaticNetworkField({this.name = 'TRON(TRC20)', this.icon});

  final String name;

  /// 徽标（USDT svg 币图）；为空时显示默认 TRON 红圆 T 标。
  final Widget? icon;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          if (icon != null)
            SizedBox(width: 24, height: 24, child: icon!)
          else
            Container(
              width: 24,
              height: 24,
              alignment: Alignment.center,
              decoration: const BoxDecoration(
                color: Color(0xFFE52A4B),
                shape: BoxShape.circle,
              ),
              child: const Text(
                'T',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w700),
              ),
            ),
          const SizedBox(width: 8),
          Text(
            name,
            style: TextStyle(
              color: colors.text,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
          // const Spacer(),
          // Text('推荐 · 低费率',
          //     style: TextStyle(color: colors.muted, fontSize: 12)),
        ],
      ),
    );
  }
}

/// 金额输入框。
class _AmountField extends StatelessWidget {
  const _AmountField({
    required this.hint,
    this.controller,
    this.suffixAction,
    this.onSuffixTap,
  });

  final String hint;
  final TextEditingController? controller;
  final String? suffixAction;
  final VoidCallback? onSuffixTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Expanded(
            child: controller == null
                ? Text(
                    hint,
                    style: TextStyle(color: colors.muted, fontSize: 13),
                  )
                : TextField(
                    controller: controller,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    style: TextStyle(
                        color: colors.text,
                        fontSize: 14,
                        fontWeight: FontWeight.w600),
                    decoration: InputDecoration(
                      hintText: hint,
                      hintStyle:
                          TextStyle(color: colors.muted, fontSize: 13),
                      border: InputBorder.none,
                      isDense: true,
                    ),
                  ),
          ),
          if (suffixAction != null)
            GestureDetector(
              onTap: onSuffixTap,
              child: Text(
                suffixAction!,
                style: const TextStyle(
                    color: Color(0xFF27B38B),
                    fontSize: 15,
                    fontWeight: FontWeight.w700),
              ),
            ),
        ],
      ),
    );
  }
}

/// 地址输入框（多行视觉的单行输入）。
class _AddressInput extends StatelessWidget {
  const _AddressInput({required this.controller});

  final TextEditingController controller;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(12),
      ),
      alignment: Alignment.centerLeft,
      child: TextField(
        controller: controller,
        style: TextStyle(
            color: colors.text, fontSize: 14, fontWeight: FontWeight.w600),
        decoration: InputDecoration(
          hintText: '请输入 USDT (TRON) 提现地址',
          hintStyle: TextStyle(color: colors.muted, fontSize: 13),
          border: InputBorder.none,
          isDense: true,
        ),
      ),
    );
  }
}

/// 主按钮（lime 渐变不可行则纯色，与 IM 风格一致）。
class _PrimaryButton extends StatelessWidget {
  const _PrimaryButton({
    required this.text,
    required this.onTap,
    this.busy = false,
  });

  final String text;
  final VoidCallback onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 48,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: AppColors.lime,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: busy ? null : onTap,
            borderRadius: BorderRadius.circular(24),
            child: Center(
              child: busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.black54),
                    )
                  : Text(
                      text,
                      style: const TextStyle(
                          color: Colors.black87,
                          fontSize: 15,
                          fontWeight: FontWeight.w700),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 次按钮。
class _SecondaryButton extends StatelessWidget {
  const _SecondaryButton({required this.text, required this.onTap});

  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return SizedBox(
      height: 46,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.card,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: AppColors.lime),
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(24),
            child: Center(
              child: Text(
                text,
                style: const TextStyle(
                    color: Colors.black87,
                    fontSize: 14,
                    fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 提示框。
class _TipBox extends StatelessWidget {
  const _TipBox({required this.lines});

  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: lines
            .map((line) => Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    line,
                    style: TextStyle(
                        color: colors.muted,
                        fontSize: 12,
                        height: 1.35),
                  ),
                ))
            .toList(),
      ),
    );
  }
}
