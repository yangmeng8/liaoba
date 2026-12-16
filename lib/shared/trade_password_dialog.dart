import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../pages/me/general/trade_password_page.dart';
import '../services/c2c_api.dart';
import 'app_colors.dart';

/// 交易密码输入对话框（6 格数字；红包/转账等支付场景复用）。
/// 打开时自动检查是否已设置交易密码：
/// - 未设置：显示引导设置按钮，设置完成返回后自动切换为输入模式
/// - 已设置：直接进入输入模式，输满 6 位后点确认回调 [onConfirm]
Future<String?> showTradePasswordDialog(BuildContext context) {
  return showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const _TradePasswordDialog(),
  );
}

class _TradePasswordDialog extends StatefulWidget {
  const _TradePasswordDialog();

  @override
  State<_TradePasswordDialog> createState() => _TradePasswordDialogState();
}

class _TradePasswordDialogState extends State<_TradePasswordDialog> {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();

  /// null: 检查中；false: 未设置；true: 已设置
  bool? _passwordSet;

  @override
  void initState() {
    super.initState();
    C2cApi.hasTradePassword().catchError((_) => false).then((set) {
      if (mounted) setState(() => _passwordSet = set);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  /// 跳交易密码设置页；设置成功后回到输入模式。
  Future<void> _openSetPage() async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => const TradePasswordPage(isPasswordSet: false),
      ),
    );
    if (changed == true && mounted) {
      setState(() => _passwordSet = true);
    }
  }

  void _submit() {
    final password = _controller.text;
    if (password.length != 6) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请输入 6 位交易密码')),
      );
      return;
    }
    Navigator.of(context).pop(password);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF18213A),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: const Text(
        '交易密码',
        style: TextStyle(color: Colors.white, fontSize: 16),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_passwordSet == null)
            const SizedBox(
              height: 44,
              child: Center(
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          else if (!_passwordSet!)
            // 未设置交易密码：引导先去设置
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  '尚未设置交易密码，请先完成设置',
                  style: TextStyle(color: Color(0xFFB5BED5), fontSize: 13),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  height: 38,
                  child: ElevatedButton(
                    onPressed: _openSetPage,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.lime,
                      foregroundColor: Colors.black,
                    ),
                    child: const Text('去设置', style: TextStyle(fontSize: 13)),
                  ),
                ),
              ],
            )
          else ...[
            const Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '请输入交易密码',
                style: TextStyle(color: Color(0xFFB5BED5), fontSize: 12),
              ),
            ),
            const SizedBox(height: 10),
            _buildSixBoxes(),
          ],
        ],
      ),
      actions: _passwordSet != true
          ? [
              if (_passwordSet == false)
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('取消'),
                ),
            ]
          : [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('取消'),
              ),
              TextButton(
                onPressed: _submit,
                child: const Text('确认'),
              ),
            ],
    );
  }

  /// 6 格密码输入（底层隐藏 TextField 接管输入）。
  Widget _buildSixBoxes() {
    final text = _controller.text;
    return GestureDetector(
      onTap: () => _focusNode.requestFocus(),
      child: Stack(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: List.generate(6, (index) {
              final hasValue = index < text.length;
              return Container(
                width: 38,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: const Color(0xFF34415E)),
                  color: const Color(0xFF11182D),
                ),
                child: hasValue
                    ? const Icon(Icons.circle, size: 13, color: Colors.white)
                    : null,
              );
            }),
          ),
          Positioned.fill(
            child: Opacity(
              opacity: 0,
              child: TextField(
                focusNode: _focusNode,
                controller: _controller,
                autofocus: true,
                keyboardType: TextInputType.number,
                maxLength: 6,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _submit(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
