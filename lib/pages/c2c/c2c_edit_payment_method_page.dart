import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:image_picker/image_picker.dart';

import '../../services/c2c_api.dart';
import '../../services/im_api.dart';

/// C2C 添加/编辑支付方式（银行卡/支付宝/微信 + 收款码上传）。
class C2cEditPaymentMethodPage extends StatefulWidget {
  const C2cEditPaymentMethodPage({super.key, this.method});
  final C2cPaymentMethod? method;

  @override
  State<C2cEditPaymentMethodPage> createState() =>
      _C2cEditPaymentMethodPageState();
}

class _C2cEditPaymentMethodPageState extends State<C2cEditPaymentMethodPage> {
  late C2cPaymentMethod _method;
  late String _type;
  late final TextEditingController _name;
  late final TextEditingController _account;
  late final TextEditingController _bank;
  String _qrCodeUrl = '';
  String? _qrLocalPath;
  bool _uploadingQr = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _method =
        widget.method ??
        const C2cPaymentMethod(
          id: 0,
          type: 'bank',
          accountName: '',
          accountNoMasked: '',
          bankName: '',
          enabled: true,
        );
    _type = _method.type;
    _name = TextEditingController(text: _method.accountName);
    _account = TextEditingController();
    _bank = TextEditingController(text: _method.bankName);
    _loadPaymentData();
  }

  Future<void> _loadPaymentData() async {
    try {
      final methods = await C2cApi.getPaymentMethods();
      if (!mounted) return;
      final matches = methods.where((item) => item.id == _method.id);
      String? kycRealName;
      try {
        // KYC 实名回填户名；pay 模块暂无 KYC 接口时静默忽略。
        final kyc = await C2cApi.getKycApplication();
        kycRealName = kyc?.realName;
      } catch (_) {}
      setState(() {
        if (_method.id != 0 && matches.isNotEmpty) {
          _method = matches.first;
          _type = _method.type;
          _name.text = _method.accountName;
          _bank.text = _method.bankName;
        }
        if (kycRealName != null && kycRealName.isNotEmpty) {
          _name.text = kycRealName;
        }
      });
    } catch (error) {
      debugPrint('[EditPaymentMethod] 加载支付方式失败: $error');
    }
  }

  Future<void> _pickQrCode() async {
    if (_uploadingQr) return;
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      imageQuality: 90,
    );
    if (picked == null) return;
    setState(() {
      _uploadingQr = true;
      _qrLocalPath = picked.path;
    });
    try {
      final uploaded = await ImApi.uploadFile(
        filePath: picked.path,
        directory: 'c2c-pay',
      );
      if (mounted) setState(() => _qrCodeUrl = uploaded);
    } catch (error) {
      if (mounted) {
        setState(() {
          _qrLocalPath = null;
          _qrCodeUrl = '';
        });
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('收款码上传失败：$error')));
      }
    } finally {
      if (mounted) setState(() => _uploadingQr = false);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _account.dispose();
    _bank.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final canSave =
        !_saving &&
        _name.text.trim().isNotEmpty &&
        _account.text.trim().isNotEmpty;
    return Scaffold(
      backgroundColor: const Color(0xFF0B1022),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0B1022),
        foregroundColor: Colors.white,
        title: Text(
          _method.id == 0 ? '添加支付方式' : '编辑支付方式',
          style: const TextStyle(fontSize: 15),
        ),
      ),
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => FocusScope.of(context).unfocus(),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(13, 13, 13, 20),
          children: [
            _typePanel(),
            const SizedBox(height: 12),
            _accountPanel(),
            if (_type != 'bank') ...[const SizedBox(height: 12), _qrPanel()],
            const SizedBox(height: 12),
            const Text(
              '支付信息仅用于 C2C 交易展示，不会对外公开。',
              style: TextStyle(color: Color(0xFF8994B1), fontSize: 9),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 40,
              child: ElevatedButton(
                onPressed: canSave ? _save : null,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF7897FF),
                  disabledBackgroundColor: const Color(0xFF151D32),
                  foregroundColor: Colors.white,
                  disabledForegroundColor: const Color(0xFF7F899F),
                ),
                child: const Text('保存支付方式'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _typePanel() {
    return _panel(
      children: [
        const Text(
          '选择类型',
          style: TextStyle(color: Color(0xFFD0D5E3), fontSize: 10),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            _typeButton('bank', '银行卡', Icons.credit_card_outlined),
            const SizedBox(width: 7),
            _typeButton('alipay', '支付宝', null, 'assets/alipay.svg'),
            const SizedBox(width: 7),
            _typeButton('wechat', '微信', null, 'assets/wechat.svg'),
          ],
        ),
        const SizedBox(height: 9),
        Text(
          _type == 'bank'
              ? '用于银行卡收款，需填写卡号与开户行'
              : _type == 'alipay'
                  ? '用于支付宝收款，可上传收款码方便对方扫码'
                  : '用于微信收款，可上传收款码方便对方扫码',
          style: const TextStyle(color: Color(0xFF7897FF), fontSize: 9),
        ),
      ],
    );
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty || _account.text.trim().isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请填写完整的账户信息')));
      return;
    }
    setState(() => _saving = true);
    try {
      if (_method.id == 0) {
        await C2cApi.createPaymentMethod(
          type: _type,
          accountName: _name.text.trim(),
          accountNo: _account.text.trim(),
          bankName: _type == 'bank' ? _bank.text.trim() : '',
          qrCodeUrl: _qrCodeUrl,
        );
      } else {
        await C2cApi.savePaymentMethod(
          _method.id,
          type: _type,
          accountName: _name.text.trim(),
          accountNo: _account.text.trim(),
          bankName: _type == 'bank' ? _bank.text.trim() : '',
          qrCodeUrl: _qrCodeUrl,
        );
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$error')));
      }
    }
  }

  Widget _typeButton(
    String type,
    String label,
    IconData? icon, [
    String? asset,
  ]) =>
      Expanded(
        child: GestureDetector(
          onTap: () => setState(() {
            _type = type;
            // 切换支付方式后，原支付方式的收款码不能继续沿用。
            _qrCodeUrl = '';
            _qrLocalPath = null;
          }),
          child: Container(
            height: 50,
            decoration: BoxDecoration(
              color: _type == type
                  ? const Color(0xFF7897FF)
                  : const Color(0xFF0C1225),
              borderRadius: BorderRadius.circular(9),
              border: _type == type
                  ? Border.all(color: const Color(0xFF7897FF), width: 2)
                  : null,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (asset != null)
                  SvgPicture.asset(asset, width: 16, height: 16)
                else
                  Icon(icon, color: const Color(0xFF4E8BFF), size: 16),
                const SizedBox(height: 3),
                Text(
                  label,
                  style: const TextStyle(color: Color(0xFFD0D5E3), fontSize: 10),
                ),
              ],
            ),
          ),
        ),
      );

  Widget _accountPanel() {
    return _panel(
      children: [
        const Text(
          '账户信息',
          style: TextStyle(color: Color(0xFFD0D5E3), fontSize: 10),
        ),
        const SizedBox(height: 10),
        _label('户名'),
        _readonlyField(_name.text),
        const Text(
          '须与实名认证完全一致，已自动锁定',
          style: TextStyle(color: Color(0xFF8994B1), fontSize: 9),
        ),
        const SizedBox(height: 10),
        _label(_type == 'bank' ? '银行卡号' : '账号'),
        _field(
          _account,
          _type == 'bank' ? '请输入银行卡号' : '手机号 / 账号',
        ),
        if (_method.id != 0)
          Text(
            '当前账号：${_method.accountNoMasked}，修改请重新输入完整账号',
            style: const TextStyle(color: Color(0xFF8994B1), fontSize: 9),
          ),
        if (_type == 'bank') ...[
          const SizedBox(height: 10),
          _label('银行名称'),
          _field(_bank, '请输入银行名称'),
        ],
      ],
    );
  }

  Widget _qrPanel() {
    return _panel(
      children: [
        const Text(
          '上传收款码',
          style: TextStyle(color: Color(0xFFD0D5E3), fontSize: 10),
        ),
        const SizedBox(height: 5),
        const Text(
          '清晰完整的收款码，便于买家付款',
          style: TextStyle(color: Color(0xFFB5BED5), fontSize: 9),
        ),
        const SizedBox(height: 10),
        GestureDetector(
          onTap: _pickQrCode,
          child: Container(
            height: 116,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xFF0C1225),
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: const Color(0xFF34415E)),
            ),
            child: _uploadingQr
                ? const CircularProgressIndicator(color: Color(0xFF7897FF))
                : _qrLocalPath != null
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.file(
                          File(_qrLocalPath!),
                          width: double.infinity,
                          height: double.infinity,
                          fit: BoxFit.contain,
                        ),
                      )
                    : const Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.add_photo_alternate_outlined,
                            color: Color(0xFF7897FF),
                          ),
                          SizedBox(height: 7),
                          Text('上传收款码',
                              style:
                                  TextStyle(color: Colors.white, fontSize: 11)),
                          SizedBox(height: 3),
                          Text(
                            '可选，建议上传',
                            style:
                                TextStyle(color: Color(0xFF8994B1), fontSize: 9),
                          ),
                        ],
                      ),
          ),
        ),
      ],
    );
  }

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 5),
        child: Text(
          text,
          style: const TextStyle(color: Color(0xFFD0D5E3), fontSize: 10),
        ),
      );

  Widget _field(TextEditingController controller, String hint) => Padding(
        padding: const EdgeInsets.only(bottom: 5),
        child: TextField(
          controller: controller,
          onChanged: (_) => setState(() {}),
          style: const TextStyle(color: Colors.white, fontSize: 11),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(color: Color(0xFF8994B1), fontSize: 11),
            filled: true,
            fillColor: const Color(0xFF1C263D),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(9),
              borderSide: const BorderSide(color: Color(0xFF34415E)),
            ),
          ),
        ),
      );

  Widget _readonlyField(String value) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 5),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
        decoration: BoxDecoration(
          color: const Color(0xFF0C1225),
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: const Color(0xFF1F2A45)),
        ),
        child: Text(
          value.isEmpty ? '-' : value,
          style: const TextStyle(color: Color(0xFFD0D5E3), fontSize: 11),
        ),
      );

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
}
