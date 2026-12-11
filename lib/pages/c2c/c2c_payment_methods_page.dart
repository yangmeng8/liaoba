import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../services/c2c_api.dart';
import 'c2c_edit_payment_method_page.dart';

/// C2C 支付方式管理列表（启用/停用/删除/编辑）。
class C2cPaymentMethodsPage extends StatefulWidget {
  const C2cPaymentMethodsPage({super.key});
  @override
  State<C2cPaymentMethodsPage> createState() => _C2cPaymentMethodsPageState();
}

class _C2cPaymentMethodsPageState extends State<C2cPaymentMethodsPage> {
  List<C2cPaymentMethod> _methods = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final methods = await C2cApi.getPaymentMethods();
      if (mounted) setState(() => _methods = methods);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$error')));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0B1022),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0B1022),
        foregroundColor: Colors.white,
        title: const Text('支付方式', style: TextStyle(fontSize: 15)),
        actions: [
          TextButton(
            onPressed: () async {
              await Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const C2cEditPaymentMethodPage(),
                ),
              );
              if (mounted) _load();
            },
            child: const Text(
              '添加',
              style: TextStyle(color: Color(0xFF7897FF), fontSize: 11),
            ),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(13, 13, 13, 20),
          children: [
            _header(),
            const SizedBox(height: 12),
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(40),
                child: Center(child: CircularProgressIndicator()),
              )
            else ...[
              ..._methods.map(_methodCard),
              const SizedBox(height: 4),
              _addButton(),
            ],
          ],
        ),
      ),
    );
  }

  Widget _header() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF171F36),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: const Color(0xFF303B58)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '收款与付款账户',
            style: TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            '发布广告或接单时，将使用已启用的支付方式。请确保账户名与实名认证一致。',
            style: TextStyle(color: Color(0xFFB5BED5), fontSize: 9),
          ),
          const SizedBox(height: 6),
          Text(
            '已启用 ${_methods.where((method) => method.enabled).length} / ${_methods.length}',
            style: const TextStyle(color: Color(0xFF7897FF), fontSize: 10),
          ),
        ],
      ),
    );
  }

  Widget _paymentIcon(String type) {
    switch (type.toLowerCase()) {
      case 'alipay':
        return SvgPicture.asset('assets/alipay.svg', width: 18, height: 18);
      case 'wechat':
        return SvgPicture.asset('assets/wechat.svg', width: 18, height: 18);
      default:
        return const Icon(
          Icons.credit_card_outlined,
          color: Color(0xFF4E8BFF),
          size: 18,
        );
    }
  }

  String _paymentLabel(String type) => switch (type.toLowerCase()) {
        'alipay' => '支付宝',
        'wechat' => '微信',
        _ => '银行卡',
      };

  Widget _methodCard(C2cPaymentMethod method) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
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
              Container(
                width: 32,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xFF0C1225),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: _paymentIcon(method.type),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          _paymentLabel(method.type),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(width: 7),
                        if (method.enabled)
                          const Text(
                            '已启用',
                            style: TextStyle(
                              color: Color(0xFF7897FF),
                              fontSize: 9,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      method.accountName,
                      style: const TextStyle(color: Colors.white, fontSize: 11),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${method.bankName} · ${method.accountNoMasked}',
                      style: const TextStyle(
                        color: Color(0xFFB5BED5),
                        fontSize: 9,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              TextButton(
                onPressed: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => C2cEditPaymentMethodPage(method: method),
                    ),
                  );
                  if (mounted) _load();
                },
                child: const Text(
                  '编辑',
                  style: TextStyle(color: Color(0xFF7897FF), fontSize: 10),
                ),
              ),
              const Spacer(),
              SizedBox(
                width: 105,
                height: 34,
                child: ElevatedButton(
                  onPressed: () async {
                    try {
                      await C2cApi.setPaymentMethodEnabled(
                        method.id,
                        !method.enabled,
                      );
                      if (mounted) _load();
                    } catch (error) {
                      if (mounted) {
                        ScaffoldMessenger.of(
                          context,
                        ).showSnackBar(SnackBar(content: Text('$error')));
                      }
                    }
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0C1225),
                    foregroundColor: Colors.white,
                  ),
                  child: Text(
                    method.enabled ? '停用' : '启用',
                    style: const TextStyle(fontSize: 10),
                  ),
                ),
              ),
              const SizedBox(width: 7),
              SizedBox(
                width: 105,
                height: 34,
                child: ElevatedButton(
                  onPressed:
                      method.enabled ? () => _confirmDelete(method) : null,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF2B2038),
                    foregroundColor: const Color(0xFFFF7180),
                    disabledBackgroundColor: const Color(0xFF171F36),
                    disabledForegroundColor: const Color(0xFF46516C),
                  ),
                  child: const Text('删除', style: TextStyle(fontSize: 10)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDelete(C2cPaymentMethod method) async {
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: const Color(0xFF18213A),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Center(
                      child: Text(
                        '删除支付方式?',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(sheetContext).pop(),
                    icon: const Icon(Icons.close, color: Color(0xFFB5BED5)),
                  ),
                ],
              ),
              const Divider(color: Color(0xFF303B58)),
              const SizedBox(height: 8),
              const Text(
                '删除后不可恢复；若广告正在使用该方式，可能无法删除。',
                style: TextStyle(color: Color(0xFFB5BED5), fontSize: 10),
              ),
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 9),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xFF0C1225),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Text(
                  '${_paymentLabel(method.type)} · ${method.accountName}',
                  style: const TextStyle(color: Colors.white, fontSize: 11),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(sheetContext).pop(false),
                      child: const Text('取消'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () => Navigator.of(sheetContext).pop(true),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFFF7180),
                        foregroundColor: Colors.white,
                      ),
                      child: const Text('删除'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await C2cApi.deletePaymentMethod(method.id);
      if (mounted) _load();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$error')));
      }
    }
  }

  Widget _addButton() {
    return SizedBox(
      height: 38,
      child: OutlinedButton.icon(
        onPressed: () async {
          await Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const C2cEditPaymentMethodPage()),
          );
          if (mounted) _load();
        },
        icon: const Icon(Icons.add, size: 16),
        label: const Text('再添加一种', style: TextStyle(fontSize: 10)),
        style: OutlinedButton.styleFrom(
          foregroundColor: const Color(0xFF7897FF),
          side: const BorderSide(color: Color(0xFF34415E)),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
      ),
    );
  }
}
