import 'package:flutter/material.dart';

import '../../models/redpack_models.dart';
import '../../services/api_client.dart';
import '../../services/auth_manager.dart';
import '../../services/redpack_api.dart';
import '../../shared/app_theme.dart';
import '../../shared/im_avatar.dart';

/// 红包详情页（领取金额 + 领取记录；由 app_im 迁移，liaoba 主题）。
class RedEnvelopeDetailPage extends StatefulWidget {
  final String redpackId;

  /// 是否为红包发送方。
  final bool isFromSelf;

  /// 领取成功跳转过来时高亮当前领取金额。
  final bool autoHighlight;

  const RedEnvelopeDetailPage({
    super.key,
    required this.redpackId,
    required this.isFromSelf,
    this.autoHighlight = false,
  });

  @override
  State<RedEnvelopeDetailPage> createState() => _RedEnvelopeDetailPageState();
}

class _RedEnvelopeDetailPageState extends State<RedEnvelopeDetailPage> {
  RedPackDetail? _detail;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadDetail();
  }

  Future<void> _loadDetail() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final detail = await RedpackApi.getRedPackDetail(widget.redpackId);
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = ApiClient.errorMessage(e);
        _loading = false;
      });
    }
  }

  /// 当前用户领取到的金额。
  num? get _myReceivedAmount {
    final me = AuthManager.instance.userId;
    final record = _detail?.records.where((r) => r.userId == me).toList();
    if (record != null && record.isNotEmpty) return record.first.amount ?? 0;
    return null;
  }

  String _formatTime(int? timeMs) {
    if (timeMs == null || timeMs <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(timeMs).toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${dt.year}-${two(dt.month)}-${two(dt.day)} '
        '${two(dt.hour)}:${two(dt.minute)}:${two(dt.second)}';
  }

  String _formatNum(num value) {
    final s = value.toString();
    if (s.contains('.')) {
      final fixed = value.toStringAsFixed(2);
      return fixed.endsWith('0') && fixed.length > 3
          ? fixed.substring(0, fixed.length - 1)
          : fixed;
    }
    return s;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Scaffold(
      backgroundColor: colors.bg,
      body: Column(
        children: [
          // 顶栏（金棕主题）
          Container(
            color: const Color(0xFFC1A568),
            child: SafeArea(
              bottom: false,
              child: SizedBox(
                height: 64,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: IconButton(
                        tooltip: '返回',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.chevron_left,
                            size: 34, color: Colors.white),
                      ),
                    ),
                    const Text(
                      '红包详情',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(child: _buildBody(colors)),
        ],
      ),
    );
  }

  Widget _buildBody(ThemeColors colors) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, style: TextStyle(color: colors.muted)),
            const SizedBox(height: 12),
            TextButton(onPressed: _loadDetail, child: const Text('重试')),
          ],
        ),
      );
    }

    final detail = _detail;
    if (detail == null) return const SizedBox.shrink();

    // 清零 ListView 默认的 MediaQuery 顶部 padding（顶栏已消费状态栏
    // 安全区，否则金色头部上方会出现一段背景色空隙）；底部安全区保留
    return ListView(
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
      children: [
        _buildHeader(detail),
        if (detail.records.isNotEmpty) _buildRecordsSection(detail, colors),
        if (widget.isFromSelf)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: Text(
                '未领取的红包，将于24小时后发起退款',
                style: TextStyle(fontSize: 13, color: Color(0xFF9AA0B0)),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildHeader(RedPackDetail detail) {
    final myAmount = _myReceivedAmount;

    return Container(
      width: double.infinity,
      color: const Color(0xFFC1A568),
      padding: const EdgeInsets.only(top: 20, bottom: 26),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              ImAvatar(
                src: detail.avatar ?? '',
                name: detail.nickname ?? '',
                size: 24,
                borderRadius: const BorderRadius.all(Radius.circular(12)),
              ),
              const SizedBox(width: 6),
              Text(
                detail.nickname ?? '',
                style: const TextStyle(color: Colors.white, fontSize: 15),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            detail.postscript ?? '恭喜发财，大吉大利',
            style: const TextStyle(color: Colors.white70, fontSize: 13),
          ),
          if (myAmount != null) ...[
            const SizedBox(height: 24),
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: _formatNum(myAmount),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 40,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const TextSpan(
                    text: ' USDT',
                    style: TextStyle(color: Colors.white70, fontSize: 18),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              '已存入钱包，可用于发红包',
              style: TextStyle(color: Colors.white70, fontSize: 13),
            ),
          ],
          if (widget.isFromSelf && detail.records.isEmpty) ...[
            const SizedBox(height: 20),
            Text(
              '红包金额${_formatNum(detail.totalAmount ?? 0)}USDT，等待对方领取',
              style: const TextStyle(color: Colors.white70, fontSize: 13),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRecordsSection(RedPackDetail detail, ThemeColors colors) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            color: colors.bg,
            height: 10,
          ),
          Container(
            width: double.infinity,
            color: colors.card,
            padding: const EdgeInsets.all(16),
            child: Text(
              '已领取${detail.records.length}/${detail.total ?? 0}个，'
              '共${_formatNum(detail.totalAmount ?? 0)} USDT',
              style: TextStyle(color: colors.muted, fontSize: 14),
            ),
          ),
          ...detail.records.map((record) => _buildRecordItem(record, colors)),
        ],
      );

  Widget _buildRecordItem(RedPackRecord record, ThemeColors colors) {
    final isMe = record.userId == AuthManager.instance.userId;
    return Container(
      color: colors.card,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          ImAvatar(
            src: record.avatar ?? '',
            name: record.nickname ?? '',
            size: 40,
            borderRadius: const BorderRadius.all(Radius.circular(20)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  record.nickname ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: colors.text, fontSize: 15),
                ),
                const SizedBox(height: 4),
                Text(
                  _formatTime(record.createTime),
                  style: TextStyle(color: colors.muted, fontSize: 12),
                ),
              ],
            ),
          ),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: _formatNum(record.amount ?? 0),
                  style: TextStyle(
                    color: colors.text,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const TextSpan(
                  text: ' USDT',
                  style: TextStyle(fontSize: 12, color: Color(0xFF9AA0B0)),
                ),
              ],
            ),
          ),
          if (isMe) ...[
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: const Color(0xFFC1A568).withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(4),
              ),
              child: const Text(
                '我',
                style: TextStyle(color: Color(0xFFC1A568), fontSize: 11),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
