import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../services/c2c_api.dart';
import 'c2c_edit_payment_method_page.dart';
import 'c2c_my_ads_page.dart';
import 'c2c_order_detail_page.dart';

/// C2C 广告详情：查看挂单信息；purchaseMode 时携带下单流程。
class C2cAdDetailPage extends StatefulWidget {
  const C2cAdDetailPage({
    super.key,
    required this.adId,
    this.purchaseMode = false,
  });
  final int adId;
  final bool purchaseMode;
  @override
  State<C2cAdDetailPage> createState() => _C2cAdDetailPageState();
}

class _C2cAdDetailPageState extends State<C2cAdDetailPage> {
  C2cAd? _ad;
  List<C2cPaymentMethod> _methods = const [];
  final _amount = TextEditingController();
  int? _selectedMethod;
  int? _selectedSellerMethod;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// 拉广告详情 + 本人启用的支付方式（去添加支付方式返回后重调刷新）。
  void _load() {
    Future.wait([
      C2cApi.getAdDetail(widget.adId),
      C2cApi.getPaymentMethods(),
    ]).then((results) {
      if (!mounted) return;
      final methods = results[1] as List<C2cPaymentMethod>;
      setState(() {
        _ad = results[0] as C2cAd;
        _methods = methods.where((e) => e.enabled).toList();
        _selectedMethod = _methods.isEmpty ? null : _methods.first.id;
        _selectedSellerMethod = _ad?.paymentMethods.isEmpty ?? true
            ? null
            : _ad!.paymentMethods.first.id;
      });
    }).catchError((Object error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$error')));
      }
    });
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ad = _ad;
    return Scaffold(
      backgroundColor: const Color(0xFF0B1022),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0B1022),
        foregroundColor: Colors.white,
        title: const Text('广告详情', style: TextStyle(fontSize: 15)),
      ),
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => FocusScope.of(context).unfocus(),
        child: ad == null
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.all(13),
                children: [
                  _overview(ad),
                  if (widget.purchaseMode) ...[
                    const SizedBox(height: 12),
                    _amountSection(ad),
                    const SizedBox(height: 12),
                    _paymentSection(
                      '向卖家付款',
                      '选择一种卖家收款方式，下单后按此付款',
                      ad.paymentMethods,
                      seller: true,
                    ),
                    const SizedBox(height: 12),
                    _paymentSection(
                      '我的付款方式',
                      '须与上方收款方式类型一致，用于标记确认从哪个账户付款',
                      _methods,
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      height: 40,
                      child: ElevatedButton(
                        onPressed: _canSubmitOrder(ad) ? _submitOrder : null,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF7897FF),
                          foregroundColor: Colors.white,
                          disabledBackgroundColor: const Color(0xFF11182D),
                          disabledForegroundColor: const Color(0xFF8994B1),
                        ),
                        child: const Text('下单购买'),
                      ),
                    ),
                  ] else ...[
                    const SizedBox(height: 12),
                    _notice(),
                  ],
                ],
              ),
      ),
    );
  }

  Widget _overview(C2cAd ad) {
    return Container(
      padding: const EdgeInsets.fromLTRB(13, 13, 13, 14),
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
              Text(
                ad.side == 'sell' ? '你将买入 USDT' : '你将卖出 USDT',
                style: const TextStyle(color: Color(0xFFD8DDEA), fontSize: 10),
              ),
              const Spacer(),
              _badge(
                  '${_merchantLevelLabel(ad.merchantLevelSnapshot)} ${ad.creditScore}'),
            ],
          ),
          const SizedBox(height: 5),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                ad.price.toStringAsFixed(2),
                style: const TextStyle(
                  color: Color(0xFF7897FF),
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(width: 5),
              Text(
                '${ad.fiatCode}/USDT',
                style: const TextStyle(color: Color(0xFFCBD2E1), fontSize: 12),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _stat('成交笔数', '${ad.completedCount}'),
              const SizedBox(width: 8),
              _stat('30日完成率', '${(ad.completionRate30d * 100).toStringAsFixed(1)}%'),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _stat(
                '限额',
                '${ad.minSingle.toStringAsFixed(0)}-${ad.maxSingle.toStringAsFixed(0)}',
              ),
              const SizedBox(width: 8),
              _stat('剩余', '${ad.remainingAmount.toStringAsFixed(0)} USDT'),
            ],
          ),
          if (ad.remark.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFF202A42),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Text(
                ad.remark,
                style: const TextStyle(color: Color(0xFFCBD2E1), fontSize: 11),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _stat(String label, String value) => Expanded(
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: const Color(0xFF0C1225),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(color: Color(0xFFB5BED5), fontSize: 9),
              ),
              const SizedBox(height: 5),
              Text(
                value,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      );

  Widget _amountSection(C2cAd ad) {
    return _panel(
      children: [
        Row(
          children: [
            const Text(
              'USDT 数量',
              style: TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
            const Spacer(),
            Text(
              '${ad.minSingle.toStringAsFixed(0)} - ${ad.remainingAmount.toStringAsFixed(0)} USDT',
              style: const TextStyle(color: Color(0xFFB5BED5), fontSize: 10),
            ),
          ],
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          textInputAction: TextInputAction.done,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => FocusScope.of(context).unfocus(),
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
            hintText: '输入成交数量',
            hintStyle: const TextStyle(color: Color(0xFF8994B1)),
            filled: true,
            fillColor: const Color(0xFF1C263D),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(9),
              borderSide: const BorderSide(color: Color(0xFF34415E)),
            ),
          ),
        ),
        if (_amount.text.isNotEmpty && _amountError(ad) != null) ...[
          const SizedBox(height: 5),
          Text(
            _amountError(ad)!,
            style: const TextStyle(color: Color(0xFFFF7180), fontSize: 10),
          ),
        ],
        if (double.tryParse(_amount.text) != null) ...[
          const SizedBox(height: 8),
          Text(
            '≈ ${(double.parse(_amount.text) * ad.price).toStringAsFixed(2)} CNY',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
        const SizedBox(height: 9),
        Row(
          children: ['最小', '一半', '最大']
              .map(
                (label) => Padding(
                  padding: const EdgeInsets.only(right: 7),
                  child: ActionChip(
                    label: Text(
                      label,
                      style: const TextStyle(
                        color: Color(0xFFD0D5E3),
                        fontSize: 10,
                      ),
                    ),
                    backgroundColor: const Color(0xFF0C1225),
                    side: BorderSide.none,
                    onPressed: () {
                      final value = label == '最小'
                          ? ad.minSingle
                          : label == '最大'
                              ? ad.remainingAmount
                              : ((ad.minSingle + ad.remainingAmount) / 2);
                      final text = value.toStringAsFixed(2);
                      _amount.value = TextEditingValue(
                        text: text,
                        selection: TextSelection.collapsed(offset: text.length),
                      );
                      // 直接修改 controller.text 不会触发 onChanged，必须刷新
                      // 成交数量、法币预估金额和「下单购买」按钮状态。
                      setState(() {});
                    },
                  ),
                ),
              )
              .toList(),
        ),
      ],
    );
  }

  Widget _paymentSection(
    String title,
    String subtitle,
    List<C2cPaymentMethod> methods, {
    bool seller = false,
  }) {
    if (methods.isEmpty) {
      return _panel(
        children: [
          Text(
            title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(subtitle,
              style: const TextStyle(color: Color(0xFFB5BED5), fontSize: 9)),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF1C263D),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFF34415E)),
            ),
            child: Column(
              children: [
                const Text(
                  '请先添加对应类型的支付方式',
                  style: TextStyle(
                    color: Color(0xFFFFB547),
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  '买U 前需添加与卖家收款方式同类型的本人支付方式',
                  style: TextStyle(
                    color: Color(0xFF8994B1),
                    fontSize: 9,
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  height: 34,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      gradient: const LinearGradient(
                        colors: [Color(0xFF6687FF), Color(0xFF8D4DFF)],
                      ),
                    ),
                    child: TextButton(
                      onPressed: () async {
                        // 添加完成返回后重拉本人支付方式，付款方式区即时显示
                        await Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const C2cEditPaymentMethodPage(),
                          ),
                        );
                        if (mounted) _load();
                      },
                      child: const Text(
                        '去添加支付方式',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }
    return _panel(
      children: [
        Text(
          title,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        Text(subtitle,
            style: const TextStyle(color: Color(0xFFB5BED5), fontSize: 9)),
        const SizedBox(height: 9),
        ...methods.map(
          (method) => GestureDetector(
            onTap: () => setState(() {
              if (seller) {
                _selectedSellerMethod = method.id;
              } else {
                _selectedMethod = method.id;
              }
            }),
            child: Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color:
                    (seller ? _selectedSellerMethod : _selectedMethod) == method.id
                        ? const Color(0xFF202D58)
                        : const Color(0xFF1C263D),
                borderRadius: BorderRadius.circular(9),
                border: Border.all(
                  color:
                      (seller ? _selectedSellerMethod : _selectedMethod) ==
                              method.id
                          ? const Color(0xFF7897FF)
                          : const Color(0xFF34415E),
                ),
              ),
              child: Row(
                children: [
                  _paymentMethodIcon(method.type),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _paymentMethodTitle(method),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          '${method.accountName} · ${method.accountNoMasked}',
                          style: const TextStyle(
                            color: Color(0xFFB5BED5),
                            fontSize: 9,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    (seller ? _selectedSellerMethod : _selectedMethod) ==
                            method.id
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                    color:
                        (seller ? _selectedSellerMethod : _selectedMethod) ==
                                method.id
                            ? const Color(0xFF7897FF)
                            : const Color(0xFF46516C),
                    size: 18,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  String? _amountError(C2cAd ad) {
    final value = double.tryParse(_amount.text.trim());
    if (value == null || value < ad.minSingle || value > ad.remainingAmount) {
      return '请输入有效数量';
    }
    return null;
  }

  String _paymentMethodTitle(C2cPaymentMethod method) {
    final type = switch (method.type.toLowerCase()) {
      'alipay' => '支付宝',
      'wechat' => '微信',
      _ => '银行卡',
    };
    if (method.type.toLowerCase() != 'bank' ||
        method.bankName.trim().isEmpty) {
      return type;
    }
    return '$type · ${method.bankName}';
  }

  Widget _paymentMethodIcon(String type) {
    switch (type.toLowerCase()) {
      case 'alipay':
        return SvgPicture.asset('assets/alipay.svg', width: 20, height: 20);
      case 'wechat':
        return SvgPicture.asset('assets/wechat.svg', width: 20, height: 20);
      default:
        return const Icon(
          Icons.credit_card_outlined,
          color: Color(0xFF4E8BFF),
          size: 20,
        );
    }
  }

  Widget _panel({required List<Widget> children}) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0xFF171F36),
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: const Color(0xFF303B58)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: children,
        ),
      );

  Future<void> _submitOrder() async {
    final ad = _ad;
    final amount = double.tryParse(_amount.text.trim());
    if (ad == null || amount == null || _selectedMethod == null) return;
    if (_amountError(ad) != null) return;
    try {
      final order = await C2cApi.createOrder(
        data: {
          'adId': ad.id,
          'usdtAmount': amount,
          'paymentMethodId': ad.paymentMethodIds.isEmpty
              ? _selectedSellerMethod
              : _selectedSellerMethod ?? ad.paymentMethodIds.first,
          'buyerPaymentMethodId': _selectedMethod,
          'clientRequestId': 'c2c-${DateTime.now().microsecondsSinceEpoch}',
        },
      );
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => C2cOrderDetailPage(order: order)),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$error')));
      }
    }
  }

  bool _canSubmitOrder(C2cAd ad) {
    final amount = double.tryParse(_amount.text.trim());
    return amount != null &&
        _amountError(ad) == null &&
        _selectedSellerMethod != null &&
        _selectedMethod != null;
  }

  Widget _notice() {
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: const Color(0xFF171F36),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: const Color(0xFF303B58)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '这是你发布的广告',
            style: TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            '不能与自己的广告成交，可去「我的广告」管理',
            style: TextStyle(color: Color(0xFFB5BED5), fontSize: 10),
          ),
          const SizedBox(height: 16),
          GestureDetector(
            onTap: () => Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const C2cMyAdsPage())),
            child: const Text(
              '我的广告 →',
              style: TextStyle(
                color: Color(0xFF7897FF),
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _badge(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: const Color(0xFF30394E),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          text,
          style: const TextStyle(color: Color(0xFFD0D5E3), fontSize: 9),
        ),
      );

  String _merchantLevelLabel(String level) => switch (level.toUpperCase()) {
        'L2' => '认证',
        'L3' => '金牌',
        'L4' => '钻石',
        _ => '普通',
      };
}
