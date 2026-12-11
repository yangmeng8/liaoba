import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../services/auth_manager.dart';
import '../../services/c2c_api.dart';
import '../../services/pay_api.dart';
import '../../shared/im_avatar.dart';
import 'c2c_ad_detail_page.dart';
import 'c2c_kyc_page.dart';
import 'c2c_kyc_status_page.dart';
import 'c2c_my_ads_page.dart';
import 'c2c_orders_page.dart';
import 'c2c_payment_methods_page.dart';
import 'c2c_publish_ad_page.dart';

/// C2C 交易主页（广告市场）：由 one_u 项目迁移，保留原深色交易风。
class C2cPage extends StatefulWidget {
  const C2cPage({super.key});
  @override
  State<C2cPage> createState() => _C2cPageState();
}

class _C2cPageState extends State<C2cPage> {
  List<C2cAd> _ads = const [];
  bool _loading = true;
  String _side = 'sell';
  String _fiat = 'CNY';
  String? _paymentType;
  String _sort = 'credit';
  num? _minPrice;
  num? _maxPrice;
  num? _matchAmount;
  int _pendingOrderCount = 0;
  num _balance = 0;
  num? _sellPrice;
  bool _tradePasswordSet = false;
  String? _kycStatus;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final meta = await C2cApi.getMeta();
      final fiat = meta.fiats.isEmpty ? 'CNY' : meta.fiats.first;
      final results = await Future.wait<dynamic>([
        C2cApi.getAds(
          side: _side,
          fiatCode: fiat,
          paymentType: _paymentType,
          sort: _sort,
          minPrice: _minPrice,
          maxPrice: _maxPrice,
          matchAmount: _matchAmount,
        ),
        ...['pending_pay', 'pending_release', 'appealing'].map(
          (status) => C2cApi.getOrders(status: status, pageSize: 1)
              .catchError((_) => const C2cOrderPage(total: 0, orders: [])),
        ),
        PayApi.getBalance(),
        C2cApi.hasTradePassword().catchError((_) => false),
        _loadKycStatus(),
      ]);
      final ads = results[0] as List<C2cAd>;
      final pendingCount = results.whereType<C2cOrderPage>().fold<int>(
        0,
        (sum, page) => sum + page.total,
      );
      final wallets = results.whereType<WalletBalance>().toList();
      final passwords = results.whereType<bool>().toList();
      final wallet = wallets.isEmpty ? null : wallets.first;
      final tradePassword = passwords.isEmpty ? null : passwords.first;
      // results 顺序：[0]广告 [1-3]订单×3 [4]余额 [5]交易密码(bool) [6]KYC状态
      final kycStatus = results[6] as String?;
      if (mounted) {
        setState(() {
          _fiat = fiat;
          _ads = ads;
          _pendingOrderCount = pendingCount;
          _balance = wallet?.balance ?? _balance;
          _tradePasswordSet = tradePassword ?? _tradePasswordSet;
          _kycStatus = kycStatus;
          if (_side == 'sell' && ads.isNotEmpty) _sellPrice = ads.first.price;
        });
      }
    } catch (_) {
      // 首屏接口失败时保持空列表展示
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// KYC 状态读取：pay 模块暂无 KYC 接口（404），
  /// 任何异常一律视为未提交，不阻塞主流程。
  Future<String> _loadKycStatus() async {
    try {
      final application = await C2cApi.getKycApplication();
      return application?.status.trim().toLowerCase() ?? '';
    } catch (_) {
      return '';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0B1022),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0B1022),
        foregroundColor: Colors.white,
        iconTheme: const IconThemeData(color: Colors.white),
        actionsIconTheme: const IconThemeData(color: Colors.white),
        title: const Text(
          'C2C 交易',
          style: TextStyle(fontSize: 15, color: Colors.white),
        ),
        actions: [
          IconButton(
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const C2cMyAdsPage())),
            icon: const Icon(Icons.assignment_outlined),
            tooltip: '我的广告',
          ),
          IconButton(
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const C2cPublishAdPage())),
            icon: const Icon(Icons.add),
          ),
          IconButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const C2cPaymentMethodsPage()),
            ),
            icon: const Icon(Icons.credit_card_outlined),
            tooltip: '支付方式',
          ),
          IconButton(
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const C2cOrdersPage())),
            icon: _orderIcon(),
            tooltip: '我的订单',
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            _summaryCard(),
            const SizedBox(height: 10),
            _kycStatus == 'approved' ? _quickActions() : _kycPrompt(),
            const SizedBox(height: 10),
            if (_pendingOrderCount > 0) ...[
              _pendingOrdersCard(),
              const SizedBox(height: 10),
            ],
            _tradePanel(),
            const SizedBox(height: 14),
            const Text(
              '市场广告',
              style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
            ),
            Text(
              '共 ${_ads.length} 条',
              style: const TextStyle(color: Color(0xFF9EA8C3), fontSize: 11),
            ),
            const SizedBox(height: 8),
            if (_loading)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(35),
                  child: CircularProgressIndicator(),
                ),
              )
            else if (_ads.isEmpty)
              _emptyMarketState()
            else
              ..._ads.map(_adCard),
          ],
        ),
      ),
    );
  }

  Widget _orderIcon() => Stack(
        clipBehavior: Clip.none,
        children: [
          const Icon(Icons.receipt_long_outlined),
          if (_pendingOrderCount > 0)
            Positioned(
              right: -7,
              top: -7,
              child: Container(
                constraints: const BoxConstraints(minWidth: 14, minHeight: 14),
                padding: const EdgeInsets.symmetric(horizontal: 3),
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                  color: Color(0xFF7897FF),
                  shape: BoxShape.circle,
                ),
                child: Text(
                  '$_pendingOrderCount',
                  style: const TextStyle(color: Colors.white, fontSize: 8),
                ),
              ),
            ),
        ],
      );

  Widget _summaryCard() {
    final nickname = (AuthManager.instance.nickname ?? '').trim();
    final display = nickname.isEmpty ? '我' : nickname;
    final avatar = AuthManager.instance.avatar ?? '';
    final approxCny = _sellPrice == null ? null : _balance * _sellPrice!;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF171F36),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: const Color(0xFF303B58)),
      ),
      child: Row(
        children: [
          ImAvatar(
            src: avatar,
            name: display,
            size: 40,
            borderRadius: const BorderRadius.all(Radius.circular(20)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        display,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (_tradePasswordSet) ...[
                      const SizedBox(width: 7),
                      const _MiniBadge('已绑支付', green: true),
                    ],
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  '可用余额',
                  style: TextStyle(color: Color(0xFF9EA8C3), fontSize: 10),
                ),
                Text(
                  '${_formatBalance(_balance)} USDT'
                  '${approxCny != null ? '  ≈ ${_formatBalance(approxCny)} CNY' : ''}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _formatBalance(num value) {
    final fixed = value.toStringAsFixed(2);
    final parts = fixed.split('.');
    final integer = parts.first.replaceAllMapped(
      RegExp(r'(?<!^)(?=(\d{3})+$)'),
      (_) => ',',
    );
    return parts.last == '00' ? integer : '$integer.${parts.last}';
  }

  Widget _emptyMarketState() {
    return Container(
      margin: const EdgeInsets.only(top: 2),
      padding: const EdgeInsets.fromLTRB(12, 13, 12, 13),
      decoration: BoxDecoration(
        color: const Color(0xFF171F36),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: const Color(0xFF303B58)),
      ),
      child: Column(
        children: [
          Text(
            _side == 'buy' ? '暂无买家求购' : '暂无卖家出售',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 7),
          const Text(
            '暂无匹配广告，你可以发布一笔',
            style: TextStyle(color: Color(0xFFB5BED5), fontSize: 10),
          ),
          const SizedBox(height: 13),
          SizedBox(
            height: 38,
            width: double.infinity,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(9),
                gradient: const LinearGradient(
                  colors: [Color(0xFF6687FF), Color(0xFF8D4DFF)],
                ),
              ),
              child: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const C2cPublishAdPage()),
                ),
                child: const Text(
                  '发布广告',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _quickActions() {
    return Row(
      children: [
        Expanded(
          child: _quickAction(
            icon: Icons.assignment_outlined,
            label: '我的广告',
            onTap: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const C2cMyAdsPage())),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _quickAction(
            icon: Icons.add,
            label: '发布广告',
            onTap: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const C2cPublishAdPage())),
          ),
        ),
      ],
    );
  }

  Widget _kycPrompt() {
    final isPending = _kycStatus == 'pending';
    final title = isPending ? '实名认证审核中' : '完成实名认证后即可交易';
    final subtitle = isPending
        ? '我们已收到你的资料，正在人工审核中，请耐心等待'
        : '实名认证后可发布广告、下单与绑定支付方式';
    final buttonText = isPending ? '查看审核状态' : '去实名认证';
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: const Color(0xFF171F36),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: const Color(0xFF303B58)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(subtitle,
              style: const TextStyle(color: Color(0xFF9EA8C3), fontSize: 10)),
          const SizedBox(height: 9),
          SizedBox(
            height: 38,
            width: double.infinity,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(9),
                gradient: const LinearGradient(
                  colors: [Color(0xFF6687FF), Color(0xFF8D4DFF)],
                ),
              ),
              child: TextButton(
                onPressed: _goToKyc,
                child: Text(
                  buttonText,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _goToKyc() {
    if (_kycStatus == 'pending') {
      Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => const C2cKycStatusPage()));
    } else {
      Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => const C2cKycPage()));
    }
  }

  Widget _pendingOrdersCard() {
    return GestureDetector(
      onTap: () => Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (_) => const C2cOrdersPage())),
      child: Container(
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: const Color(0xFF1A2348),
          borderRadius: BorderRadius.circular(17),
          border: Border.all(color: const Color(0xFF7897FF)),
        ),
        child: Row(
          children: [
            Text(
              '共 $_pendingOrderCount 笔待处理数据，点击查看',
              style: const TextStyle(
                color: Color(0xFFD7DCE8),
                fontSize: 10,
                fontWeight: FontWeight.w600,
              ),
            ),
            const Spacer(),
            const Icon(Icons.chevron_right, color: Color(0xFF7897FF), size: 18),
          ],
        ),
      ),
    );
  }

  Widget _quickAction({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) =>
      Material(
        color: const Color(0xFF171F36),
        borderRadius: BorderRadius.circular(11),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(11),
          splashColor: const Color(0xFF6687FF).withAlpha(50),
          child: SizedBox(
            height: 36,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, color: const Color(0xFF7091FF), size: 15),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: const TextStyle(
                    color: Color(0xFFD7DCE8),
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      );

  Widget _tabs() {
    return Row(
      children: [
        Expanded(
          child: _tab('我要买', _side == 'sell', () {
            setState(() => _side = 'sell');
            _load();
          }),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _tab('我要卖', _side == 'buy', () {
            setState(() => _side = 'buy');
            _load();
          }),
        ),
      ],
    );
  }

  Widget _tab(String text, bool active, VoidCallback onTap) => GestureDetector(
        onTap: onTap,
        child: Container(
          height: 38,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? const Color(0xFF6687FF) : const Color(0xFF11182D),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            text,
            style: TextStyle(
              color: active ? Colors.white : const Color(0xFFD0D5E3),
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      );

  Widget _tradePanel() {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFF171F36),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: const Color(0xFF303B58)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _tabs(),
          const SizedBox(height: 10),
          const Text(
            '浏览卖家挂单，用法币购买 USDT',
            style: TextStyle(color: Color(0xFFB5BED5), fontSize: 10),
          ),
          const SizedBox(height: 8),
          _horizontalFilters(
            [
              '全部',
              '支付宝',
              '微信',
              '银行卡',
              _matchAmount == null ? '按数量' : '数量 ${_formatFilterNumber(_matchAmount!)}',
              '更多筛选',
            ],
            selected: _paymentType == null
                ? 0
                : _paymentType == 'alipay'
                    ? 1
                    : _paymentType == 'wechat'
                        ? 2
                        : 3,
            onSelect: (index) {
              if (index >= 4) {
                _showFilters();
                return;
              }
              setState(
                () => _paymentType = index == 0
                    ? null
                    : ['alipay', 'wechat', 'bank'][index - 1],
              );
              _load();
            },
            paymentStyle: true,
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _horizontalFilters(
                  ['信用推荐', '价格从低到高', '价格从高到低'],
                  selected: _sort == 'credit'
                      ? 0
                      : _sort == 'price_asc'
                          ? 1
                          : 2,
                  onSelect: (index) {
                    setState(
                      () => _sort = ['credit', 'price_asc', 'price_desc'][index],
                    );
                    _load();
                  },
                ),
              ),
              const SizedBox(width: 8),
              _filterButton(),
            ],
          ),
        ],
      ),
    );
  }

  Widget _horizontalFilters(
    List<String> labels, {
    required int selected,
    ValueChanged<int>? onSelect,
    bool paymentStyle = false,
  }) =>
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (var i = 0; i < labels.length; i++) ...[
              if (i > 0) const SizedBox(width: 7),
              _filterChip(
                labels[i],
                active: i == selected,
                paymentStyle: paymentStyle,
                onTap: onSelect == null ? null : () => onSelect(i),
              ),
            ],
          ],
        ),
      );

  Widget _filterChip(
    String label, {
    bool active = false,
    VoidCallback? onTap,
    bool paymentStyle = false,
  }) {
    final highlighted =
        active ||
        (_hasAdvancedFilter &&
            (label == '更多筛选' ||
                (_matchAmount != null &&
                    label == '数量 ${_formatFilterNumber(_matchAmount!)}')));
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: highlighted
              ? (paymentStyle
                    ? const Color(0xFF7897FF)
                    : const Color(0xFF1A2D62))
              : const Color(0xFF11182D),
          borderRadius: BorderRadius.circular(15),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_paymentAsset(label) != null)
              SvgPicture.asset(_paymentAsset(label)!, width: 13, height: 13)
            else if (_paymentIcon(label) != null)
              Icon(_paymentIcon(label),
                  size: 12, color: _paymentColor(label)),
            if (_paymentAsset(label) != null ||
                _paymentIcon(label) != null) ...[
              const SizedBox(width: 4),
            ],
            Text(
              label,
              style: TextStyle(
                color: paymentStyle
                    ? Colors.white
                    : highlighted
                        ? const Color(0xFF7D9BFF)
                        : const Color(0xFFD0D5E3),
                fontSize: 10,
              ),
            ),
          ],
        ),
      ),
    );
  }

  IconData? _paymentIcon(String label) {
    if (label == '银行卡') return Icons.credit_card_outlined;
    return null;
  }

  String? _paymentAsset(String label) {
    if (label == '支付宝') return 'assets/alipay.svg';
    if (label == '微信') return 'assets/wechat.svg';
    return null;
  }

  Color _paymentColor(String label) {
    if (label == '支付宝') return const Color(0xFF3A8DFF);
    if (label == '微信') return const Color(0xFF19C77A);
    if (label == '银行卡') return const Color(0xFF4E8BFF);
    return const Color(0xFFD0D5E3);
  }

  bool get _hasAdvancedFilter =>
      _matchAmount != null || _minPrice != null || _maxPrice != null;

  String _formatFilterNumber(num value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(2);

  Future<void> _showFilters() async {
    final amountController = TextEditingController(
      text: _matchAmount == null ? '' : _formatFilterNumber(_matchAmount!),
    );
    final minController = TextEditingController(
      text: _minPrice == null ? '' : _formatFilterNumber(_minPrice!),
    );
    final maxController = TextEditingController(
      text: _maxPrice == null ? '' : _formatFilterNumber(_maxPrice!),
    );
    var selectedPayment = _paymentType;
    try {
      final applied = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        backgroundColor: const Color(0xFF18213A),
        builder: (sheetContext) => StatefulBuilder(
          builder: (context, setSheetState) => SafeArea(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => FocusScope.of(context).unfocus(),
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  12,
                  10,
                  12,
                  12 + MediaQuery.viewInsetsOf(context).bottom,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            '筛选广告',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: () => Navigator.of(sheetContext).pop(),
                          child: const Text(
                            '关闭',
                            style: TextStyle(
                              color: Color(0xFFB5BED5),
                              fontSize: 11,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const Divider(color: Color(0xFF303B58)),
                    const SizedBox(height: 10),
                    const Text(
                      '计划成交数量',
                      style: TextStyle(color: Color(0xFFD0D5E3), fontSize: 10),
                    ),
                    const SizedBox(height: 5),
                    _filterTextField(amountController, 'USDT 数量'),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: _filterTextField(minController, '最低单价'),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _filterTextField(maxController, '最高单价'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      '支付方式',
                      style: TextStyle(color: Color(0xFFD0D5E3), fontSize: 10),
                    ),
                    const SizedBox(height: 7),
                    Row(
                      children: [
                        _dialogPaymentChip(
                          '全部',
                          null,
                          selectedPayment,
                          setSheetState,
                          (v) => selectedPayment = v,
                        ),
                        const SizedBox(width: 8),
                        _dialogPaymentChip(
                          '银行卡',
                          'bank',
                          selectedPayment,
                          setSheetState,
                          (v) => selectedPayment = v,
                        ),
                        const SizedBox(width: 8),
                        _dialogPaymentChip(
                          '支付宝',
                          'alipay',
                          selectedPayment,
                          setSheetState,
                          (v) => selectedPayment = v,
                        ),
                        const SizedBox(width: 8),
                        _dialogPaymentChip(
                          '微信',
                          'wechat',
                          selectedPayment,
                          setSheetState,
                          (v) => selectedPayment = v,
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () {
                              amountController.clear();
                              minController.clear();
                              maxController.clear();
                              selectedPayment = null;
                              Navigator.of(sheetContext).pop(true);
                            },
                            child: const Text('重置'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: ElevatedButton(
                            onPressed: () => Navigator.of(sheetContext).pop(true),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF7897FF),
                              foregroundColor: Colors.white,
                            ),
                            child: const Text('应用'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      if (applied == true && mounted) {
        num? parse(String text) => num.tryParse(text.trim());
        setState(() {
          _matchAmount = parse(amountController.text);
          _minPrice = parse(minController.text);
          _maxPrice = parse(maxController.text);
          _paymentType = selectedPayment;
        });
        _load();
      }
    } finally {
      Future<void>.delayed(const Duration(milliseconds: 400), () {
        amountController.dispose();
        minController.dispose();
        maxController.dispose();
      });
    }
  }

  Widget _filterTextField(TextEditingController controller, String hint) =>
      TextField(
        controller: controller,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        style: const TextStyle(color: Colors.white, fontSize: 11),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: const TextStyle(color: Color(0xFF8994B1), fontSize: 11),
          filled: true,
          fillColor: const Color(0xFF1C263D),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 11,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(9),
            borderSide: const BorderSide(color: Color(0xFF34415E)),
          ),
        ),
      );

  Widget _dialogPaymentChip(
    String label,
    String? value,
    String? selected,
    StateSetter setSheetState,
    ValueChanged<String?> onChanged,
  ) =>
      GestureDetector(
        onTap: () {
          onChanged(value);
          setSheetState(() {});
        },
        child: _filterChip(label, active: selected == value, paymentStyle: true),
      );

  Widget _filterButton() {
    return Material(
      color: const Color(0xFF11182D),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: _showFilters,
        borderRadius: BorderRadius.circular(10),
        child: const Padding(
          padding: EdgeInsets.symmetric(horizontal: 11, vertical: 8),
          child: Text(
            '筛选',
            style: TextStyle(color: Color(0xFFD0D5E3), fontSize: 10),
          ),
        ),
      ),
    );
  }

  Widget _adCard(C2cAd ad) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFF171F36),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: const Color(0xFF303B58)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (ad.userNickname.isNotEmpty)
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Text(
                      ad.userNickname,
                      style: const TextStyle(
                        color: Color(0xFFD0D5E3),
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              Chip(
                label: Text(
                  _levelLabel(ad.merchantLevel.isNotEmpty
                      ? ad.merchantLevel
                      : ad.merchantLevelSnapshot),
                  style: const TextStyle(
                      color: Color(0xFFD0D5E3), fontSize: 10),
                ),
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
                backgroundColor: const Color(0xFF30394E),
                side: BorderSide.none,
              ),
              const Spacer(),
              Text(
                '信用 ${ad.creditScore} · 成交 ${ad.completedCount} 笔 · 完成率 ${(ad.completionRate30d * 100).round()}%',
                style: const TextStyle(color: Color(0xFFB7C0D5), fontSize: 10),
              ),
            ],
          ),
          const SizedBox(height: 7),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                ad.price.toStringAsFixed(2),
                style: const TextStyle(
                  color: Color(0xFF7897FF),
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(width: 5),
              Text(
                '$_fiat/USDT',
                style:
                    const TextStyle(color: Color(0xFFB7C0D5), fontSize: 11),
              ),
              const Spacer(),
              ElevatedButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) =>
                        C2cAdDetailPage(adId: ad.id, purchaseMode: true),
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF7897FF),
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  visualDensity: VisualDensity.compact,
                ),
                child: const Text('购买'),
              ),
            ],
          ),
          const Text(
            '越低越划算',
            style: TextStyle(color: Color(0xFFB7C0D5), fontSize: 10),
          ),
          if (ad.paymentMethods.isNotEmpty) ...[
            const SizedBox(height: 5),
            Wrap(
              spacing: 6,
              children: ad.paymentMethods
                  .map((method) => _paymentMethodBadge(method.type))
                  .toList(),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            '限额 ${ad.minSingle.toStringAsFixed(0)} - ${ad.maxSingle.toStringAsFixed(0)} $_fiat  ·  剩余 ${ad.remainingAmount.toStringAsFixed(0)} USDT',
            style: const TextStyle(color: Color(0xFFCBD2E1), fontSize: 10),
          ),
        ],
      ),
    );
  }

  String _levelLabel(String? level) => switch (level?.toUpperCase()) {
        'L2' => '认证',
        'L3' => '金牌',
        'L4' => '钻石',
        _ => '普通',
      };

  Widget _paymentMethodBadge(String type) {
    final normalized = type.toLowerCase();
    final asset = switch (normalized) {
      'alipay' => 'assets/alipay.svg',
      'wechat' => 'assets/wechat.svg',
      _ => null,
    };
    final icon = normalized == 'bank'
        ? const Icon(
            Icons.credit_card_outlined,
            color: Color(0xFF4E8BFF),
            size: 13,
          )
        : null;
    final label = normalized == 'alipay'
        ? '支付宝'
        : normalized == 'wechat'
            ? '微信'
            : '银行卡';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xFF0C1225),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (asset != null) SvgPicture.asset(asset, width: 13, height: 13),
          if (icon != null) icon,
          const SizedBox(width: 3),
          Text(
            label,
            style: const TextStyle(color: Color(0xFFB5BED5), fontSize: 8),
          ),
        ],
      ),
    );
  }
}

class _MiniBadge extends StatelessWidget {
  const _MiniBadge(this.text, {this.green = false});
  final String text;
  final bool green;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: green ? const Color(0xFF153B3B) : const Color(0xFF30394E),
          borderRadius: BorderRadius.circular(9),
        ),
        child: Text(
          text,
          style: TextStyle(
            color: green ? const Color(0xFF26D5A3) : const Color(0xFFD0D5E3),
            fontSize: 9,
          ),
        ),
      );
}
