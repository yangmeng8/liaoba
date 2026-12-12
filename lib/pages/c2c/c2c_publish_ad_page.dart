import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../services/api_client.dart';
import '../../services/c2c_api.dart';

/// C2C 发布广告页（发布/重新发布，需交易密码确认）。
class C2cPublishAdPage extends StatefulWidget {
  const C2cPublishAdPage({super.key, this.initialAd});
  final C2cAd? initialAd;
  @override
  State<C2cPublishAdPage> createState() => _C2cPublishAdPageState();
}

class _C2cPublishAdPageState extends State<C2cPublishAdPage> {
  final _price = TextEditingController();
  final _total = TextEditingController();
  final _min = TextEditingController();
  final _max = TextEditingController();
  final _remark = TextEditingController();
  List<C2cPaymentMethod> _methods = const [];
  int? _selectedMethod;
  bool _sell = true;
  bool _tradePasswordSet = false;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    final ad = widget.initialAd;
    if (ad != null) {
      _sell = ad.side == 'sell';
      _price.text = ad.price.toStringAsFixed(2);
      _total.text = ad.totalAmount.toStringAsFixed(2);
      _min.text = ad.minSingle.toStringAsFixed(2);
      _max.text = ad.maxSingle.toStringAsFixed(2);
      _remark.text = ad.remark;
    }
    for (final controller in [_price, _total, _min, _max]) {
      controller.addListener(_onChanged);
    }
    _load();
  }

  @override
  void dispose() {
    _price.dispose();
    _total.dispose();
    _min.dispose();
    _max.dispose();
    _remark.dispose();
    super.dispose();
  }

  void _onChanged() => setState(() {});

  double? _number(TextEditingController controller) =>
      double.tryParse(controller.text.trim());

  bool get _valid {
    final price = _number(_price);
    final total = _number(_total);
    final min = _number(_min);
    final max = _number(_max);
    return price != null &&
        price > 0 &&
        total != null &&
        total > 0 &&
        min != null &&
        min > 0 &&
        max != null &&
        max >= min &&
        max <= total &&
        _selectedMethod != null &&
        _tradePasswordSet &&
        !_submitting;
  }

  Future<void> _load() async {
    final results = await Future.wait([
      C2cApi.getPaymentMethods().catchError((_) => const <C2cPaymentMethod>[]),
      C2cApi.hasTradePassword().catchError((_) => false),
    ]);
    if (!mounted) return;
    setState(() {
      _methods = results[0] as List<C2cPaymentMethod>;
      _tradePasswordSet = results[1] as bool;
      final enabled = _methods.where((e) => e.enabled).toList();
      _selectedMethod = enabled.isEmpty ? null : enabled.first.id;
      final initialIds = widget.initialAd?.paymentMethodIds ?? const <int>[];
      if (initialIds.isNotEmpty &&
          enabled.any((e) => e.id == initialIds.first)) {
        _selectedMethod = initialIds.first;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0B1022),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0B1022),
        foregroundColor: Colors.white,
        title: const Text('发布广告', style: TextStyle(fontSize: 15)),
      ),
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => FocusScope.of(context).unfocus(),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 24),
          children: [
            if (widget.initialAd != null) ...[
              _section(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: const [
                    Text(
                      '已带入上次广告内容',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    SizedBox(height: 6),
                    Text(
                      '请根据驳回原因调整后再发布，仍需验证交易密码',
                      style: TextStyle(color: Color(0xFFB5BED5), fontSize: 10),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],
            _section(_sideSelector()),
            const SizedBox(height: 10),
            _section(_priceFields()),
            const SizedBox(height: 10),
            _section(_limits()),
            const SizedBox(height: 10),
            _section(_paymentMethods()),
            const SizedBox(height: 10),
            _section(_tradePasswordPanel()),
            const SizedBox(height: 10),
            _section(_remarkField()),
            const SizedBox(height: 12),
            const Text(
              '发布需验证交易密码；广告可能进入审核，通过后才会上架展示',
              style: TextStyle(color: Color(0xFF9EA8C3), fontSize: 10),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 40,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: _valid
                      ? const Color(0xFF6687FF)
                      : const Color(0xFF11182D),
                  foregroundColor: _valid ? Colors.white : const Color(0xFF7B849E),
                  disabledBackgroundColor: const Color(0xFF11182D),
                  disabledForegroundColor: const Color(0xFF7B849E),
                ),
                onPressed: _valid ? _submit : null,
                child: const Text('发布'),
              ),
            ),
            if (!_valid && _missingHint != null) ...[
              const SizedBox(height: 8),
              Text(
                _missingHint!,
                style: const TextStyle(color: Color(0xFFFFB547), fontSize: 10),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// 发布按钮禁用时的缺失原因（按优先级返回第一条）。
  String? get _missingHint {
    if (!_tradePasswordSet) return '请先设置交易密码';
    final price = _number(_price);
    final total = _number(_total);
    final min = _number(_min);
    final max = _number(_max);
    if (price == null || price <= 0) return '请填写单价';
    if (total == null || total <= 0) return '请填写总量';
    if (min == null || min <= 0) return '请填写单笔最小限额';
    if (max == null) return '请填写单笔最大限额';
    if (max < min) return '单笔最大不能小于最小';
    if (max > total) return '单笔最大不能超过总量';
    if (_selectedMethod == null) return '请选择收款方式';
    return null;
  }

  Widget _section(Widget child) => Container(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 13),
        decoration: BoxDecoration(
          color: const Color(0xFF171F36),
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: const Color(0xFF303B58)),
        ),
        child: child,
      );

  Widget _sideSelector() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          height: 42,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: const Color(0xFF11182D),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Row(
            children: [
              Expanded(
                child: _segmented(
                  '出售 USDT',
                  _sell,
                  () => setState(() => _sell = true),
                ),
              ),
              Expanded(
                child: _segmented(
                  '求购 USDT',
                  !_sell,
                  () => setState(() => _sell = false),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 9),
        Text(
          _sell
              ? '出售 USDT：发布后将冻结对应总量，买家下单付款后你再确认收款'
              : '求购 USDT：发布后等待卖家接单并完成交易',
          style: const TextStyle(color: Color(0xFFB5BED5), fontSize: 10),
        ),
      ],
    );
  }

  Widget _segmented(String label, bool active, VoidCallback onTap) =>
      GestureDetector(
        onTap: onTap,
        child: Container(
          height: 36,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            gradient: active
                ? const LinearGradient(
                    colors: [Color(0xFF6687FF), Color(0xFF8D4DFF)],
                  )
                : null,
            color: active ? null : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: active ? Colors.white : const Color(0xFFAAB3C9),
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      );

  Widget _priceFields() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _label('价格与数量'),
        const SizedBox(height: 10),
        _input('单价 (CNY/USDT)', '如 7.25', _price, numeric: true),
        const SizedBox(height: 10),
        _input('总量 (USDT)', '本次广告总量', _total, numeric: true),
        const SizedBox(height: 5),
        const Text(
          '卖单冻结将含 USDT，请确保可用余额充足',
          style: TextStyle(color: Color(0xFF9EA8C3), fontSize: 9),
        ),
        if (_number(_price) != null && _number(_total) != null) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFF202D58),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Text(
              '预估法币总额\n≈ ${(_number(_price)! * _number(_total)!).toStringAsFixed(2)} CNY',
              style: const TextStyle(
                color: Color(0xFFD6DDF0),
                fontSize: 12,
                height: 1.5,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _limits() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _label('单笔限额'),
        const SizedBox(height: 4),
        const Text(
          '对方单笔下单须在此区间内',
          style: TextStyle(color: Color(0xFF9EA8C3), fontSize: 9),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(child: _input('单笔最小', '最小', _min, numeric: true)),
            const SizedBox(width: 10),
            Expanded(child: _input('单笔最大', '最大', _max, numeric: true)),
          ],
        ),
      ],
    );
  }

  Widget _paymentMethods() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _label('收款方式'),
        const SizedBox(height: 4),
        const Text(
          '选择一种本人启用的支付方式，对方下单时按此付款',
          style: TextStyle(color: Color(0xFF9EA8C3), fontSize: 9),
        ),
        const SizedBox(height: 10),
        ..._methods.where((e) => e.enabled).map(_methodTile),
        if (_methods.where((e) => e.enabled).isEmpty)
          const Text(
            '暂无启用的支付方式，请先在「支付方式」页添加',
            style: TextStyle(color: Color(0xFFFFB547), fontSize: 10),
          ),
      ],
    );
  }

  /// 交易密码面板：未设置时提供「设置交易密码」入口。
  Widget _tradePasswordPanel() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _label('交易密码'),
        const SizedBox(height: 4),
        Text(
          _tradePasswordSet ? '已设置 · 发布广告与放币时验证' : '未设置 · 发布广告前需先设置 6 位数字交易密码',
          style: TextStyle(
            color: _tradePasswordSet
                ? const Color(0xFF67D9B1)
                : const Color(0xFFFFB547),
            fontSize: 9,
          ),
        ),
        if (!_tradePasswordSet) ...[
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 34,
            child: OutlinedButton(
              onPressed: _showSetTradePasswordDialog,
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFFFFB547),
                side: const BorderSide(color: Color(0xFF5A4A2E)),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(9),
                ),
              ),
              child: const Text('设置交易密码', style: TextStyle(fontSize: 11)),
            ),
          ),
        ],
      ],
    );
  }

  /// 设置交易密码对话框：两次输入一致 + 6 位数字；谷歌验证码未开启可留空。
  Future<void> _showSetTradePasswordDialog() async {
    final passwordController = TextEditingController();
    final confirmController = TextEditingController();
    final totpController = TextEditingController();
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: const Color(0xFF18213A),
          title: const Text(
            '设置交易密码',
            style: TextStyle(color: Colors.white),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _passwordDialogField(passwordController, '6 位数字交易密码'),
              const SizedBox(height: 10),
              _passwordDialogField(confirmController, '再次输入确认'),
              const SizedBox(height: 10),
              TextField(
                controller: totpController,
                keyboardType: TextInputType.number,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  hintText: '谷歌验证码（未开启可留空）',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () {
                final password = passwordController.text.trim();
                if (password.length != 6 || int.tryParse(password) == null) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('密码须为 6 位数字')),
                  );
                  return;
                }
                if (password != confirmController.text.trim()) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('两次输入不一致')),
                  );
                  return;
                }
                Navigator.of(dialogContext).pop(true);
              },
              child: const Text('确认设置'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      try {
        await C2cApi.setTradePassword(
          password: passwordController.text.trim(),
          totpCode: totpController.text,
        );
        if (!mounted) return;
        setState(() => _tradePasswordSet = true);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('交易密码已设置')),
        );
      } on ApiException catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(e.msg)));
        }
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('$error')));
        }
      }
    } finally {
      passwordController.dispose();
      confirmController.dispose();
      totpController.dispose();
    }
  }

  Widget _passwordDialogField(TextEditingController controller, String hint) =>
      TextField(
        controller: controller,
        obscureText: true,
        maxLength: 6,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        style: const TextStyle(color: Colors.white),
        decoration: InputDecoration(hintText: hint, counterText: ''),
      );

  Widget _methodTile(C2cPaymentMethod method) => GestureDetector(
        onTap: () => setState(() => _selectedMethod = method.id),
        child: Container(
          margin: const EdgeInsets.only(bottom: 6),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xFF1C263D),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: _selectedMethod == method.id
                  ? const Color(0xFF6687FF)
                  : const Color(0xFF34415E),
            ),
          ),
          child: Row(
            children: [
              _paymentIcon(method.type),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${_paymentLabel(method.type)} · ${method.accountName}',
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                    ),
                    Text(
                      method.type == 'bank' && method.bankName.trim().isNotEmpty
                          ? '${method.bankName} · ${method.accountNoMasked}'
                          : method.accountNoMasked,
                      style: const TextStyle(
                        color: Color(0xFF9EA8C3),
                        fontSize: 10,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                _selectedMethod == method.id
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                color: _selectedMethod == method.id
                    ? const Color(0xFF6687FF)
                    : const Color(0xFF46516C),
                size: 19,
              ),
            ],
          ),
        ),
      );

  Widget _remarkField() {
    return _input('备注（可选）', '选填，展示给对方', _remark, maxLines: 3);
  }

  Widget _label(String text) => Text(
        text,
        style: const TextStyle(
          color: Color(0xFFD0D5E3),
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      );

  Widget _input(
    String label,
    String hint,
    TextEditingController controller, {
    int maxLines = 1,
    bool numeric = false,
  }) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _label(label),
          const SizedBox(height: 6),
          TextField(
            controller: controller,
            maxLines: maxLines,
            keyboardType: numeric
                ? const TextInputType.numberWithOptions(decimal: true)
                : null,
            inputFormatters: numeric
                ? [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))]
                : null,
            style: const TextStyle(color: Colors.white, fontSize: 12),
            decoration: InputDecoration(
              hintText: hint,
              hintStyle: const TextStyle(color: Color(0xFF8994B1), fontSize: 12),
              filled: true,
              fillColor: const Color(0xFF1C263D),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(9),
                borderSide: const BorderSide(color: Color(0xFF34415E)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(9),
                borderSide: const BorderSide(color: Color(0xFF34415E)),
              ),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
            ),
          ),
        ],
      );

  Widget _paymentIcon(String type) {
    switch (type.toLowerCase()) {
      case 'alipay':
        return SvgPicture.asset('assets/alipay.svg', width: 19, height: 19);
      case 'wechat':
        return SvgPicture.asset('assets/wechat.svg', width: 19, height: 19);
      default:
        return const Icon(
          Icons.credit_card_outlined,
          color: Color(0xFF4E8BFF),
          size: 19,
        );
    }
  }

  String _paymentLabel(String type) => switch (type.toLowerCase()) {
        'alipay' => '支付宝',
        'wechat' => '微信',
        _ => '银行卡',
      };

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    final password = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        final controller = TextEditingController();
        return AlertDialog(
          backgroundColor: const Color(0xFF18213A),
          title: const Text(
            '输入交易密码',
            style: TextStyle(color: Colors.white),
          ),
          content: TextField(
            controller: controller,
            obscureText: true,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            style: const TextStyle(color: Colors.white),
            decoration: const InputDecoration(
              hintText: '请输入交易密码',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(controller.text),
              child: const Text('确认'),
            ),
          ],
        );
      },
    );
    if (password == null || password.isEmpty || !mounted) return;
    setState(() => _submitting = true);
    try {
      await C2cApi.createAd(
        data: {
          'side': _sell ? 'sell' : 'buy',
          'fiatCode': 'CNY',
          'price': _number(_price),
          'totalAmount': _number(_total),
          'minSingle': _number(_min),
          'maxSingle': _number(_max),
          'paymentMethodIds': [_selectedMethod],
          'remark': _remark.text.trim(),
          'tradePassword': password,
        },
      );
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) {
        await showDialog<void>(
          context: context,
          builder: (_) => AlertDialog(
            backgroundColor: const Color(0xFF18213A),
            title: const Text('发布失败',
                style: TextStyle(color: Colors.white)),
            content: Text(e.msg, style: const TextStyle(color: Colors.white70)),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('知道了'),
              ),
            ],
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$error')));
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }
}
