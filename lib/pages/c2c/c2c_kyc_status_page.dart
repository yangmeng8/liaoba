import 'package:flutter/material.dart';

import '../../services/c2c_api.dart';

/// C2C 实名认证状态页（审核进度 + 申请信息）。
/// 后端 pay 模块暂未提供 KYC 接口：页面保留，读取失败时展示错误文案。
class C2cKycStatusPage extends StatefulWidget {
  const C2cKycStatusPage({super.key, this.application});

  final C2cKycApplication? application;

  @override
  State<C2cKycStatusPage> createState() => _C2cKycStatusPageState();
}

class _C2cKycStatusPageState extends State<C2cKycStatusPage> {
  C2cKycApplication? _application;
  String? _error;

  @override
  void initState() {
    super.initState();
    _application = widget.application;
    _load();
  }

  Future<void> _load() async {
    try {
      final application = await C2cApi.getKycApplication();
      if (!mounted) return;
      setState(() {
        _application = application ?? _application;
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '$error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final application = _application;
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
      body: _error != null && application == null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _error!,
                    style: const TextStyle(color: Color(0xFFB5BED5)),
                  ),
                  const SizedBox(height: 14),
                  ElevatedButton(
                    onPressed: _load,
                    child: const Text('重试'),
                  ),
                ],
              ),
            )
          : application == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(13, 0, 13, 30),
                    children: [
                      _statusCard(application),
                      const SizedBox(height: 12),
                      _progressPanel(application),
                      const SizedBox(height: 12),
                      _applicationPanel(application),
                      const SizedBox(height: 20),
                      const Center(
                        child: Text(
                          '审核完成后将通过站内信通知，也可随时回到本页查看结果',
                          style: TextStyle(
                            color: Color(0xFF8994B1),
                            fontSize: 9,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
    );
  }

  Widget _statusCard(C2cKycApplication application) {
    final status = application.status.toLowerCase();
    final pending = status == 'pending' || status.isEmpty;
    final approved = status == 'approved';
    final title = approved
        ? '认证通过'
        : pending
            ? '审核中'
            : '审核未通过';
    final subtitle = approved
        ? '你的实名认证已通过，可以正常进行 C2C 交易'
        : pending
            ? '我们已收到你的资料，正在人工审核中，请耐心等待'
            : (application.rejectReason?.isNotEmpty == true
                ? application.rejectReason!
                : '请根据驳回原因修改后重新提交');
    return _panel(
      padding: const EdgeInsets.fromLTRB(12, 13, 12, 15),
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              color: Color(0xFF203365),
              shape: BoxShape.circle,
            ),
            child: Icon(
              approved
                  ? Icons.check_rounded
                  : pending
                      ? Icons.access_time_rounded
                      : Icons.close_rounded,
              color: const Color(0xFF7897FF),
              size: 34,
            ),
          ),
          const SizedBox(height: 10),
          const Text(
            '当前状态',
            style: TextStyle(color: Color(0xFF8994B1), fontSize: 9),
          ),
          const SizedBox(height: 3),
          Text(
            title,
            style: const TextStyle(
              color: Color(0xFF7897FF),
              fontSize: 19,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 7),
          Text(
            subtitle,
            style: const TextStyle(color: Color(0xFFB5BED5), fontSize: 10),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Widget _progressPanel(C2cKycApplication application) {
    final status = application.status.toLowerCase();
    final approved = status == 'approved';
    final rejected = status == 'rejected';
    return _panel(
      padding: const EdgeInsets.fromLTRB(12, 13, 12, 13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '审核进度',
            style: TextStyle(
              color: Color(0xFFD0D5E3),
              fontSize: 10,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 13),
          _step(
            number: '✓',
            title: '已提交',
            active: true,
            completed: true,
            showLine: true,
            lineColor: const Color(0xFF7897FF),
          ),
          _step(
            number: approved || rejected ? '✓' : '2',
            title: '人工审核',
            subtitle: approved || rejected ? null : '预计 1–2 个工作日内完成',
            active: !approved && !rejected,
            completed: approved || rejected,
            showLine: true,
            lineColor: approved || rejected
                ? const Color(0xFF7897FF)
                : const Color(0xFF34405D),
          ),
          _step(
            number: approved ? '✓' : '3',
            title: rejected ? '审核未通过' : '审核完成',
            active: approved || rejected,
            completed: approved || rejected,
            showLine: false,
            lineColor: const Color(0xFF34405D),
          ),
        ],
      ),
    );
  }

  Widget _step({
    required String number,
    required String title,
    String? subtitle,
    required bool active,
    required bool completed,
    required bool showLine,
    Color lineColor = const Color(0xFF34405D),
  }) {
    final color = active || completed
        ? const Color(0xFF7897FF)
        : const Color(0xFF17203A);
    final titleColor = active || completed
        ? Colors.white
        : const Color(0xFF8994B1);
    return SizedBox(
      height: showLine ? 44 : 27,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 25,
            child: Stack(
              alignment: Alignment.topCenter,
              children: [
                if (showLine)
                  Positioned(
                    top: 22,
                    bottom: 0,
                    child: Container(width: 1, color: lineColor),
                  ),
                Container(
                  width: 22,
                  height: 22,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    number,
                    style: TextStyle(
                      color: active || completed
                          ? Colors.white
                          : const Color(0xFF8994B1),
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  color: titleColor,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: const TextStyle(color: Color(0xFF8994B1), fontSize: 8),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _applicationPanel(C2cKycApplication application) {
    return _panel(
      padding: const EdgeInsets.fromLTRB(12, 13, 12, 13),
      child: Column(
        children: [
          const Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '申请信息',
              style: TextStyle(
                color: Color(0xFFD0D5E3),
                fontSize: 10,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(height: 10),
          _infoRow('真实姓名', application.realName),
          const SizedBox(height: 9),
          _infoRow(
            '证件号码',
            application.idNumberMasked.isNotEmpty
                ? application.idNumberMasked
                : application.idNumber,
          ),
          const SizedBox(height: 9),
          _infoRow('提交时间', _formatTime(application.createTime)),
        ],
      ),
    );
  }

  Widget _infoRow(String label, String value) => Row(
        children: [
          Text(
            label,
            style: const TextStyle(color: Color(0xFF8994B1), fontSize: 10),
          ),
          const Spacer(),
          Flexible(
            child: Text(
              value.isEmpty ? '-' : value,
              textAlign: TextAlign.right,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 10,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      );

  Widget _panel({required Widget child, required EdgeInsets padding}) =>
      Container(
        padding: padding,
        decoration: BoxDecoration(
          color: const Color(0xFF171F36),
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: const Color(0xFF303B58)),
        ),
        child: child,
      );

  String _formatTime(int milliseconds) {
    if (milliseconds <= 0) return '-';
    final date = DateTime.fromMillisecondsSinceEpoch(milliseconds).toLocal();
    String two(int value) => value.toString().padLeft(2, '0');
    return '${date.year}/${two(date.month)}/${two(date.day)} '
        '${two(date.hour)}:${two(date.minute)}:${two(date.second)}';
  }
}
