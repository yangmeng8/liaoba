import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../services/c2c_api.dart';
import '../../services/im_api.dart';
import 'c2c_kyc_status_page.dart';

/// C2C 实名认证提交页（真实姓名 + 身份证正反面）。
/// 注意：后端 pay 模块暂未提供 KYC 接口，提交会失败，保留页面待后端就绪。
class C2cKycPage extends StatefulWidget {
  const C2cKycPage({super.key});
  @override
  State<C2cKycPage> createState() => _C2cKycPageState();
}

class _C2cKycPageState extends State<C2cKycPage> {
  final _nameController = TextEditingController();
  final _idController = TextEditingController();
  final _picker = ImagePicker();

  String? _frontPath;
  String? _backPath;
  String _frontUrl = '';
  String _backUrl = '';
  _KycDocument? _uploading;
  bool _submitting = false;

  bool get _canSubmit =>
      _nameController.text.trim().isNotEmpty &&
      _idController.text.trim().isNotEmpty &&
      _frontUrl.isNotEmpty &&
      _backUrl.isNotEmpty &&
      _uploading == null &&
      !_submitting;

  @override
  void initState() {
    super.initState();
    _nameController.addListener(_refreshSubmitState);
    _idController.addListener(_refreshSubmitState);
    _loadExistingApplication();
  }

  @override
  void dispose() {
    _nameController
      ..removeListener(_refreshSubmitState)
      ..dispose();
    _idController
      ..removeListener(_refreshSubmitState)
      ..dispose();
    super.dispose();
  }

  Future<void> _loadExistingApplication() async {
    try {
      final application = await C2cApi.getKycApplication();
      if (!mounted || application == null || application.realName.isEmpty) {
        return;
      }
      _nameController.text = application.realName;
    } catch (_) {
      // 无历史申请（或接口暂缺）时表单保持可用。
    }
  }

  void _refreshSubmitState() {
    if (mounted) setState(() {});
  }

  Future<void> _pickDocument(_KycDocument document) async {
    if (_uploading != null) return;
    final picked = await _picker.pickImage(
      source: ImageSource.gallery,
      imageQuality: 90,
    );
    if (picked == null) return;

    setState(() {
      _uploading = document;
      _setLocalPath(document, picked.path);
      _setUrl(document, '');
    });
    try {
      final uploaded = await ImApi.uploadFile(
        filePath: picked.path,
        directory: 'kyc',
      );
      if (!mounted) return;
      setState(() => _setUrl(document, uploaded));
    } catch (error) {
      if (!mounted) return;
      setState(() => _setLocalPath(document, null));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('证件上传失败：$error')),
      );
    } finally {
      if (mounted) setState(() => _uploading = null);
    }
  }

  void _setLocalPath(_KycDocument document, String? path) {
    switch (document) {
      case _KycDocument.front:
        _frontPath = path;
      case _KycDocument.back:
        _backPath = path;
    }
  }

  void _setUrl(_KycDocument document, String url) {
    switch (document) {
      case _KycDocument.front:
        _frontUrl = url;
      case _KycDocument.back:
        _backUrl = url;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0B1022),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0B1022),
        foregroundColor: Colors.white,
        title: const Text(
          '实名认证',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
      ),
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => FocusScope.of(context).unfocus(),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
          children: [
            _whyPanel(),
            const SizedBox(height: 12),
            _basicInfoPanel(),
            const SizedBox(height: 12),
            _documentsPanel(),
            const SizedBox(height: 13),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 2),
              child: Text(
                '你的信息仅用于身份审核，不会对外公开。',
                style: TextStyle(color: Color(0xFF8994B1), fontSize: 9),
              ),
            ),
            const SizedBox(height: 12),
            _submitButton(),
          ],
        ),
      ),
    );
  }

  Widget _whyPanel() {
    return _panel(
      children: [
        const Text(
          '为什么需要实名？',
          style: TextStyle(
            color: Colors.white,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 5),
        const Text(
          '实名认证用于保障 C2C 交易安全，审核通过后即可发布广告与下单',
          style: TextStyle(
            color: Color(0xFFB5BED5),
            fontSize: 10,
            height: 1.5,
          ),
        ),
        const SizedBox(height: 9),
        _instruction('1', '请使用本人真实姓名与身份证件'),
        const SizedBox(height: 7),
        _instruction('2', '证件照片需清晰、无遮挡、无反光'),
        const SizedBox(height: 7),
        _instruction('3', '手持证件需露出完整面部与证件信息'),
      ],
    );
  }

  Widget _instruction(String number, String text) => Row(
        children: [
          Container(
            width: 15,
            height: 15,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              color: Color(0xFF1D3478),
              shape: BoxShape.circle,
            ),
            child: Text(
              number,
              style: const TextStyle(color: Color(0xFF9DB3FF), fontSize: 9),
            ),
          ),
          const SizedBox(width: 7),
          Text(text,
              style: const TextStyle(color: Color(0xFFB5BED5), fontSize: 9)),
        ],
      );

  Widget _basicInfoPanel() {
    return _panel(
      children: [
        const Align(
          alignment: Alignment.centerLeft,
          child: Text(
            '基本信息',
            style: TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(height: 13),
        _fieldLabel('真实姓名'),
        const SizedBox(height: 6),
        _field(
          controller: _nameController,
          hintText: '与证件一致的姓名',
          keyboardType: TextInputType.name,
        ),
        const SizedBox(height: 12),
        _fieldLabel('证件号码'),
        const SizedBox(height: 6),
        _field(
          controller: _idController,
          hintText: '身份证号码',
          keyboardType: TextInputType.visiblePassword,
          textCapitalization: TextCapitalization.characters,
        ),
      ],
    );
  }

  Widget _fieldLabel(String label) => Align(
        alignment: Alignment.centerLeft,
        child: Text(
          label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 10,
            fontWeight: FontWeight.w700,
          ),
        ),
      );

  Widget _field({
    required TextEditingController controller,
    required String hintText,
    required TextInputType keyboardType,
    TextCapitalization textCapitalization = TextCapitalization.none,
  }) =>
      TextField(
        controller: controller,
        keyboardType: keyboardType,
        textCapitalization: textCapitalization,
        style: const TextStyle(color: Colors.white, fontSize: 12),
        decoration: InputDecoration(
          hintText: hintText,
          hintStyle: const TextStyle(color: Color(0xFF8994B1), fontSize: 12),
          filled: true,
          fillColor: const Color(0xFF1B243B),
          contentPadding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(9),
            borderSide: const BorderSide(color: Color(0xFF35405A)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(9),
            borderSide: const BorderSide(color: Color(0xFF35405A)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(9),
            borderSide: const BorderSide(color: Color(0xFF7897FF)),
          ),
        ),
      );

  Widget _documentsPanel() {
    return _panel(
      children: [
        const Align(
          alignment: Alignment.centerLeft,
          child: Text(
            '上传证件',
            style: TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(height: 4),
        const Align(
          alignment: Alignment.centerLeft,
          child: Text(
            '请依次上传二张证件照片，支持拍照或相册。',
            style: TextStyle(color: Color(0xFFB5BED5), fontSize: 9),
          ),
        ),
        const SizedBox(height: 13),
        _documentTitle('证件正面'),
        const SizedBox(height: 5),
        _uploadBox(
          document: _KycDocument.front,
          path: _frontPath,
          hint: '人像面，信息清晰',
        ),
        const SizedBox(height: 11),
        _documentTitle('证件反面'),
        const SizedBox(height: 5),
        _uploadBox(
          document: _KycDocument.back,
          path: _backPath,
          hint: '国徽面，信息清晰',
        ),
      ],
    );
  }

  Widget _documentTitle(String title) => Align(
        alignment: Alignment.centerLeft,
        child: Text(
          title,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 10,
            fontWeight: FontWeight.w600,
          ),
        ),
      );

  Widget _uploadBox({
    required _KycDocument document,
    required String? path,
    required String hint,
  }) {
    final uploading = _uploading == document;
    return InkWell(
      onTap: uploading ? null : () => _pickDocument(document),
      borderRadius: BorderRadius.circular(9),
      child: Container(
        height: 116,
        width: double.infinity,
        decoration: BoxDecoration(
          color: const Color(0xFF0B1022),
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: const Color(0xFF34405D),
            style: BorderStyle.solid,
          ),
        ),
        child: path == null
            ? Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    alignment: Alignment.center,
                    decoration: const BoxDecoration(
                      color: Color(0xFF15224A),
                      shape: BoxShape.circle,
                    ),
                    child: uploading
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(
                            Icons.add_photo_alternate_outlined,
                            color: Color(0xFF7897FF),
                            size: 17,
                          ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    uploading ? '上传中...' : '点击上传',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    hint,
                    style: const TextStyle(
                      color: Color(0xFF8994B1),
                      fontSize: 9,
                    ),
                  ),
                ],
              )
            : ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.file(
                  File(path),
                  fit: BoxFit.contain,
                  width: double.infinity,
                  height: double.infinity,
                ),
              ),
      ),
    );
  }

  Widget _submitButton() {
    final enabled = _canSubmit;
    return SizedBox(
      height: 38,
      width: double.infinity,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(9),
          gradient: enabled
              ? const LinearGradient(
                  colors: [Color(0xFF6687FF), Color(0xFF8D4DFF)],
                )
              : null,
          color: enabled ? null : const Color(0xFF151D34),
        ),
        child: TextButton(
          onPressed: enabled ? _submit : null,
          child: Text(
            '提交认证',
            style: TextStyle(
              color: enabled ? Colors.white : const Color(0xFF65708D),
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }

  Widget _panel({required List<Widget> children}) => Container(
        padding: const EdgeInsets.fromLTRB(12, 13, 12, 13),
        decoration: BoxDecoration(
          color: const Color(0xFF171F36),
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: const Color(0xFF303B58)),
        ),
        child: Column(children: children),
      );

  Future<void> _submit() async {
    if (!_canSubmit) return;
    FocusScope.of(context).unfocus();
    setState(() => _submitting = true);
    try {
      final submitted = await C2cApi.submitKyc(
        realName: _nameController.text.trim(),
        idNumber: _idController.text.trim(),
        idFrontUrl: _frontUrl,
        idBackUrl: _backUrl,
      );
      if (!mounted) return;
      await Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => C2cKycStatusPage(application: submitted),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('提交认证失败：$error')),
        );
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }
}

enum _KycDocument { front, back }
