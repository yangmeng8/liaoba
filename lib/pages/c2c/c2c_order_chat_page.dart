import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../models/im_message.dart';
import '../../services/c2c_api.dart';
import '../../services/im_api.dart';

/// C2C 订单沟通页：基于 IM 私聊消息（/app-api/im/message/private/*）轮询渲染。
class C2cOrderChatPage extends StatefulWidget {
  const C2cOrderChatPage({super.key, required this.orderNo});
  final String orderNo;

  @override
  State<C2cOrderChatPage> createState() => _C2cOrderChatPageState();
}

class _C2cOrderChatPageState extends State<C2cOrderChatPage> {
  static const int _kTypeText = 101;
  static const int _kTypeImage = 102;

  final ScrollController _scrollController = ScrollController();
  final TextEditingController _inputController = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  Timer? _pollTimer;

  C2cOrderImContext? _ctx;
  List<ImPrivateMessage> _messages = const [];
  bool _loading = true;
  bool _sending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _init();
    _pollTimer = Timer.periodic(const Duration(seconds: 8), (_) => _reload());
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _scrollController.dispose();
    _inputController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    try {
      final ctx = await C2cApi.getOrderImContext(widget.orderNo);
      final msgs = await ImApi.getPrivateMessageList(
        receiverId: ctx.peerUserId,
        limit: 50,
      );
      if (!mounted) return;
      setState(() {
        _ctx = ctx;
        _messages = _normalize(msgs);
        _loading = false;
        _error = null;
      });
      _markLatestRead();
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _reload() async {
    final ctx = _ctx;
    if (ctx == null || !mounted) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    try {
      final msgs = await ImApi.getPrivateMessageList(
        receiverId: ctx.peerUserId,
        limit: 50,
      );
      if (!mounted) return;
      final normalized = _normalize(msgs);
      final bottomPinned = _isAtBottom();
      setState(() => _messages = normalized);
      if (bottomPinned) _scrollToBottom();
      _markLatestRead();
    } catch (_) {}
  }

  // 列表接口返回的是"最新的若干条，按时间倒序"，这里转成按正序显示，
  // 同时过滤掉非本订单上下文的系统消息：type=1204 是好友关系事件，不展示。
  static const _kBlockedTypes = <int>{1204};
  List<ImPrivateMessage> _normalize(List<ImPrivateMessage> src) {
    final list = src.where((m) => !_kBlockedTypes.contains(m.type)).toList();
    list.sort((a, b) => _ms(a.sendTime).compareTo(_ms(b.sendTime)));
    return list;
  }

  static int _ms(DateTime? time) => time?.millisecondsSinceEpoch ?? 0;

  bool _isAtBottom() {
    if (!_scrollController.hasClients) return true;
    return _scrollController.position.pixels >=
        _scrollController.position.maxScrollExtent - 24;
  }

  void _scrollToBottom() {
    if (!_scrollController.hasClients) return;
    final p = _scrollController.position;
    _scrollController.animateTo(
      p.maxScrollExtent,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
    );
  }

  Future<void> _markLatestRead() async {
    final ctx = _ctx;
    final last = _messages.isEmpty ? null : _messages.last;
    if (ctx == null || last == null) return;
    if (last.id <= 0) return;
    try {
      await ImApi.markPrivateRead(
        receiverId: ctx.peerUserId,
        messageId: last.id,
      );
    } catch (_) {}
  }

  Future<void> _send() async {
    final ctx = _ctx;
    final text = _inputController.text.trim();
    if (ctx == null || text.isEmpty || _sending) return;
    if (!ctx.canSendMessage) return;

    setState(() => _sending = true);
    try {
      final content = jsonEncode({'content': text});
      final ts = DateTime.now().microsecondsSinceEpoch;
      final rnd = Random().nextInt(0x7FFFFFFF).toRadixString(16);
      final pending = ImPrivateMessage(
        id: 0,
        clientMessageId: 'cli-$ts-$rnd',
        senderId: 0, // 还没返回，UI 上用 clientMessageId 识别占位
        receiverId: ctx.peerUserId,
        type: _kTypeText,
        content: content,
        status: 0,
        receiptStatus: 0,
        sendTime: DateTime.now(),
      );
      setState(() {
        _messages = List<ImPrivateMessage>.from(_messages)..add(pending);
        _inputController.clear();
      });
      _scrollToBottom();

      final saved = await ImApi.sendPrivateMessage(
        clientMessageId: pending.clientMessageId,
        receiverId: ctx.peerUserId,
        type: _kTypeText,
        content: content,
        receipt: true,
      );
      if (!mounted) return;
      setState(() {
        _messages = List<ImPrivateMessage>.from(_messages)
          ..removeWhere((m) => m.clientMessageId == pending.clientMessageId)
          ..add(saved ?? pending);
      });
      _scrollToBottom();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('发送失败：${e.toString().split('\n').first}')),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _pickAndSendImage() async {
    final ctx = _ctx;
    if (ctx == null || _sending || !ctx.canSendMessage) return;
    final picker = ImagePicker();
    final xfile = await picker.pickImage(
        source: ImageSource.gallery, imageQuality: 85);
    if (xfile == null || !mounted) return;
    setState(() => _sending = true);
    try {
      final remote = await ImApi.uploadFile(
        filePath: xfile.path,
        directory: 'member/im',
      );
      final content = jsonEncode({'url': remote});
      final ts = DateTime.now().microsecondsSinceEpoch;
      final rnd = Random().nextInt(0x7FFFFFFF).toRadixString(16);
      final cid = 'cli-$ts-$rnd';
      final pending = ImPrivateMessage(
        id: 0,
        clientMessageId: cid,
        senderId: 0,
        receiverId: ctx.peerUserId,
        type: _kTypeImage,
        content: content,
        status: 0,
        receiptStatus: 0,
        sendTime: DateTime.now(),
      );
      if (!mounted) return;
      setState(() {
        _messages = List<ImPrivateMessage>.from(_messages)..add(pending);
      });
      _scrollToBottom();

      final saved = await ImApi.sendPrivateMessage(
        clientMessageId: cid,
        receiverId: ctx.peerUserId,
        type: _kTypeImage,
        content: content,
        receipt: true,
      );
      if (!mounted) return;
      setState(() {
        _messages = List<ImPrivateMessage>.from(_messages)
          ..removeWhere((m) => m.clientMessageId == cid)
          ..add(saved ?? pending);
      });
      _scrollToBottom();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('图片发送失败：${e.toString().split('\n').first}')),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  // ---------------- 内容解析 helpers ----------------
  bool _isImageMessage(ImPrivateMessage m) {
    if (m.type == _kTypeImage) return true;
    try {
      final d = jsonDecode(m.content);
      if (d is Map) {
        final u = d['url']?.toString() ?? '';
        if (u.isNotEmpty && (u.contains('/') || u.startsWith('http'))) {
          return true;
        }
      }
    } catch (_) {}
    return false;
  }

  // 图片 content 里的原始 url：本后端上传返回的是可直接访问的 URL。
  String? _imageUrl(ImPrivateMessage m) {
    if (!_isImageMessage(m)) return null;
    try {
      final d = jsonDecode(m.content);
      if (d is Map) {
        final u = d['url']?.toString();
        if (u != null && u.isNotEmpty) return u;
      }
    } catch (_) {}
    return null;
  }

  String _renderText(ImPrivateMessage m) {
    // type=101：普通文本；JSON content.{"content":"xxx"}
    if (m.type == _kTypeText) {
      try {
        final decoded = jsonDecode(m.content);
        if (decoded is Map) {
          final c = decoded['content'];
          if (c != null) return c.toString();
        }
      } catch (_) {}
    }
    // 订单动态/系统类消息：content 直接是一段文字（带 [C2C] 前缀）
    return m.content;
  }

  String _formatTime(DateTime? time) {
    final ms = _ms(time);
    if (ms <= 0) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    final ymd =
        '${d.year}/${d.month.toString().padLeft(2, '0')}/${d.day.toString().padLeft(2, '0')}';
    final hm =
        '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    return '$ymd $hm';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F1130),
      appBar: AppBar(
        backgroundColor: const Color(0xFF141635),
        title: const Text('订单沟通',
            style: TextStyle(color: Colors.white, fontSize: 17)),
        centerTitle: true,
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('加载失败：$_error',
                          style: const TextStyle(color: Colors.white70)),
                      const SizedBox(height: 14),
                      ElevatedButton(
                        onPressed: () {
                          setState(() {
                            _loading = true;
                            _error = null;
                          });
                          _init();
                        },
                        child: const Text('重试'),
                      ),
                    ],
                  ),
                ))
              : _body(_ctx!),
    );
  }

  Widget _body(C2cOrderImContext ctx) {
    final canSend = ctx.canSendMessage && !_sending;
    return Column(
      children: [
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => FocusScope.of(context).unfocus(),
            child: SingleChildScrollView(
              controller: _scrollController,
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildHeaderTip(ctx.orderNo),
                  const SizedBox(height: 14),
                  ..._messages.map((m) => _buildMessage(ctx, m)),
                ],
              ),
            ),
          ),
        ),
        _buildInput(ctx, canSend),
      ],
    );
  }

  Widget _buildHeaderTip(String orderNo) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
      decoration: BoxDecoration(
        color: const Color(0xFF181A3D),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.chat_bubble_outline,
              color: Color(0xFF8F7DFF), size: 26),
          const SizedBox(height: 8),
          const Text('本单专属沟通',
              style: TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          const Text(
            '请在这里确认付款、收款或凭证细节，勿透露密码或验证码',
            style: TextStyle(color: Color(0xFFB8BCE0), fontSize: 12, height: 1.5),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 10),
          if (orderNo.isNotEmpty)
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFF242666),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(orderNo,
                  style: const TextStyle(
                      color: Color(0xFFB4B8FF), fontSize: 12, height: 1.4)),
            ),
        ],
      ),
    );
  }

  Widget _buildMessage(C2cOrderImContext ctx, ImPrivateMessage m) {
    // [C2C] 系统消息优先走订单动态大卡片
    if (m.content.startsWith('[C2C]')) {
      return _buildSystemCard(m);
    }
    final isImg = _isImageMessage(m);
    final me = m.isSelf;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: me
          ? Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Flexible(
                  child: isImg
                      ? _ImageBubble(
                          align: _BubbleAlign.right,
                          url: _imageUrl(m),
                          onTap: () => _previewImage(_imageUrl(m)),
                        )
                      : _Bubble(
                          align: _BubbleAlign.right,
                          text: _renderText(m),
                        ),
                ),
              ],
            )
          : Row(
              mainAxisAlignment: MainAxisAlignment.start,
              children: [
                Flexible(
                  child: isImg
                      ? _ImageBubble(
                          align: _BubbleAlign.left,
                          url: _imageUrl(m),
                          onTap: () => _previewImage(_imageUrl(m)),
                        )
                      : _Bubble(
                          align: _BubbleAlign.left,
                          text: _renderText(m),
                        ),
                ),
              ],
            ),
    );
  }

  Future<void> _previewImage(String? url) async {
    if (url == null || url.isEmpty || !mounted) return;
    showDialog(
      context: context,
      barrierColor: Colors.black.withAlpha((0.92 * 255).round()),
      builder: (_) => _ImagePreviewDialog(url: url),
    );
  }

  Widget _buildSystemCard(ImPrivateMessage m) {
    final text = m.content;
    String? title;
    String? body;
    String time = '';
    // 把 [C2C] 订单 xxx：买家已标记付款... 这种切一下
    final c2cIdx = text.indexOf('：');
    if (c2cIdx > 0 && text.startsWith('[C2C]')) {
      title = text.substring(0, c2cIdx).trim();
      body = text.substring(c2cIdx + 1).trim();
    }
    if (_ms(m.sendTime) > 0) {
      time = _formatTime(m.sendTime);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        decoration: BoxDecoration(
          color: const Color(0xFF181A3D),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('订单动态',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            if (title != null && body != null) ...[
              Text(title,
                  style: const TextStyle(
                      color: Color(0xFFD1D3F5),
                      fontSize: 13,
                      fontWeight: FontWeight.w500)),
              const SizedBox(height: 4),
              Text(body,
                  style: const TextStyle(color: Colors.white70, fontSize: 13)),
            ] else
              Text(text,
                  style: const TextStyle(color: Colors.white70, fontSize: 13)),
            if (time.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(time,
                  style: const TextStyle(
                      color: Color(0xFF8A8FC9), fontSize: 11)),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildInput(C2cOrderImContext ctx, bool canSend) {
    final hint = ctx.canSendMessage ? '请输入消息' : '当前状态不可发送消息';
    final canAct = canSend; // 拍照/选图也受 canSendMessage 控制
    return Container(
      padding: EdgeInsets.fromLTRB(
        14,
        10,
        14,
        MediaQuery.of(context).padding.bottom,
      ),
      color: const Color(0xFF141635),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 40,
            height: 40,
            child: IconButton(
              onPressed: canAct ? _pickAndSendImage : null,
              padding: EdgeInsets.zero,
              icon: Icon(
                Icons.photo_library_outlined,
                color: canAct
                    ? const Color(0xFFB4B8FF)
                    : const Color(0xFF4C4F85),
                size: 22,
              ),
              tooltip: '选择图片',
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Container(
              height: 40,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: const Color(0xFF1E214D),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: const Color(0xFF2A2F6E), width: 1),
              ),
              child: TextField(
                controller: _inputController,
                focusNode: _focusNode,
                style: const TextStyle(color: Colors.white, fontSize: 14),
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _send(),
                enabled: ctx.canSendMessage,
                decoration: InputDecoration(
                  border: InputBorder.none,
                  isCollapsed: true,
                  hintText: hint,
                  hintStyle: const TextStyle(
                      color: Color(0xFF8A8FC9), fontSize: 14),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            height: 40,
            child: ElevatedButton(
              onPressed: canSend ? _send : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF6F52FF),
                disabledBackgroundColor: const Color(0xFF2C2F6E),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 18),
              ),
              child: _sending
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          color: Colors.white, strokeWidth: 2),
                    )
                  : const Text('发送',
                      style: TextStyle(
                          color: Colors.white, fontWeight: FontWeight.w600)),
            ),
          ),
        ],
      ),
    );
  }
}

enum _BubbleAlign { left, right }

class _Bubble extends StatelessWidget {
  const _Bubble({required this.align, required this.text});
  final _BubbleAlign align;
  final String text;

  @override
  Widget build(BuildContext context) {
    final isRight = align == _BubbleAlign.right;
    return Container(
      constraints: BoxConstraints(
        maxWidth: MediaQuery.of(context).size.width * 0.72,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: isRight ? const Color(0xFF6F52FF) : const Color(0xFF1E214D),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(text,
          style: const TextStyle(color: Colors.white, fontSize: 14, height: 1.45)),
    );
  }
}

class _ImageBubble extends StatelessWidget {
  const _ImageBubble({
    required this.align,
    required this.url,
    required this.onTap,
  });
  final _BubbleAlign align;
  final String? url;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final maxW = MediaQuery.of(context).size.width * 0.72;
    const maxH = 260.0;
    final isRight = align == _BubbleAlign.right;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        constraints: BoxConstraints(
          maxWidth: maxW,
          maxHeight: maxH,
          minWidth: 120,
          minHeight: 120,
        ),
        decoration: BoxDecoration(
          color: isRight ? const Color(0xFF2E2073) : const Color(0xFF1E214D),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isRight
                ? const Color(0xFF4B3AB0)
                : const Color(0xFF2A2F6E),
            width: 1,
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(13),
          child: (url == null || url!.isEmpty)
              ? Container(
                  color: const Color(0xFF14173D),
                  child: const Center(
                    child: Icon(Icons.broken_image_outlined,
                        color: Color(0xFF8A8FC9), size: 26),
                  ),
                )
              : Image.network(
                  url!,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => Container(
                    color: const Color(0xFF14173D),
                    child: const Center(
                      child: Icon(Icons.broken_image_outlined,
                          color: Color(0xFF8A8FC9), size: 26),
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

class _ImagePreviewDialog extends StatelessWidget {
  const _ImagePreviewDialog({required this.url});
  final String url;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 24),
      child: Stack(
        children: [
          Center(
            child: InteractiveViewer(
              minScale: 0.8,
              maxScale: 5,
              child: Image.network(
                url,
                errorBuilder: (_, _, _) => const Center(
                  child: Icon(Icons.broken_image_outlined,
                      color: Colors.white, size: 40),
                ),
              ),
            ),
          ),
          Positioned(
            right: 4,
            top: 4,
            child: SafeArea(
              child: IconButton(
                icon: const Icon(Icons.close, color: Colors.white, size: 26),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
