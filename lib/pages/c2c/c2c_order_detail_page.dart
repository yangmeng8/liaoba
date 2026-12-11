import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:image_picker/image_picker.dart';

import '../../services/c2c_api.dart';
import '../../services/im_api.dart';
import 'c2c_order_chat_page.dart';

/// C2C 订单详情：买家标记付款/取消，卖家确认放币，双方可发起申诉。
class C2cOrderDetailPage extends StatefulWidget {
  const C2cOrderDetailPage({super.key, required this.order});
  final C2cOrder order;
  @override
  State<C2cOrderDetailPage> createState() => _C2cOrderDetailPageState();
}

class _C2cOrderDetailPageState extends State<C2cOrderDetailPage> {
  Timer? _timer;
  Timer? _pollTimer;
  int _seconds = 0;
  int _payRemainingMs = 0;
  int _releaseRemainingMs = 0;
  int _markPaidRemaining = 0;
  int? _markPaidDeadlineMs;
  bool _metaLoaded = false;
  final _cancelReasonController = TextEditingController();
  late C2cOrder _order;
  C2cAppeal? _appeal;
  bool _appealMissing = false;

  @override
  void initState() {
    super.initState();
    _order = widget.order;
    if (_order.status == 'appealing') _loadAppeal();
    C2cApi.getMeta().then((meta) {
      if (!mounted) return;
      setState(() {
        _markPaidDeadlineMs =
            DateTime.now().millisecondsSinceEpoch +
            meta.markPaidMinSeconds * 1000;
        _metaLoaded = true;
      }
      );
      _tick();
    }).catchError((_) {
      // 元数据失败时保留按钮，避免底部操作区看起来像没有渲染。
      if (!mounted) return;
      setState(() => _metaLoaded = true);
    });
    _tick();
    _timer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) _tick();
    });
    _pollTimer = Timer.periodic(
      const Duration(seconds: 10),
      (_) => _pollOrderDetail(),
    );
  }

  void _tick() {
    final now = DateTime.now().millisecondsSinceEpoch;
    final payRemainingMs = (_order.payExpireAt - now).clamp(0, 86400000);
    final releaseRemainingMs = (_order.releaseExpireAt - now).clamp(
      0,
      86400000,
    );
    final value = (payRemainingMs / 1000).ceil();
    final markRemaining = _markPaidDeadlineMs == null
        ? 0
        : ((_markPaidDeadlineMs! - now) / 1000).ceil().clamp(0, 86400);
    if (!mounted) return;
    setState(() {
      _seconds = value.clamp(0, 86400);
      _payRemainingMs = payRemainingMs;
      _releaseRemainingMs = releaseRemainingMs;
      _markPaidRemaining = markRemaining;
    });
  }

  Future<void> _pollOrderDetail() async {
    if (!mounted || _order.status == 'cancelled') return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    try {
      final order = await C2cApi.getOrderDetail(_order.orderNo);
      if (!mounted) return;
      setState(() => _order = order);
      _tick();
      if (order.status == 'appealing' && !_appealMissing) _loadAppeal();
    } catch (error) {
      debugPrint('[OrderDetail] 轮询订单详情失败: $error');
    }
  }

  Future<void> _loadAppeal() async {
    if (_appealMissing) return;
    try {
      final appeal = await C2cApi.getAppeal(_order.orderNo);
      if (mounted) setState(() => _appeal = appeal);
    } catch (_) {
      // 无申诉记录（或接口异常）：安静降级为不展示申诉进度面板。
      _appealMissing = true;
    }
  }

  Future<void> _startAppeal() async {
    final reasonController = TextEditingController();
    final evidenceUrls = <String>[];
    final previewPaths = <String>[];
    var uploading = false;
    var submitting = false;
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: const Color(0xFF18213A),
        builder: (sheetContext) => StatefulBuilder(
          builder: (context, setSheetState) {
            final canSubmit =
                reasonController.text.trim().isNotEmpty &&
                !uploading &&
                !submitting;

            Future<void> pickEvidence() async {
              if (uploading || submitting) return;
              final picked = await ImagePicker().pickMultiImage(
                imageQuality: 85,
              );
              if (picked.isEmpty) return;
              setSheetState(() => uploading = true);
              try {
                for (final image in picked) {
                  final url = await ImApi.uploadFile(
                    filePath: image.path,
                    directory: 'c2c-appeal',
                  );
                  evidenceUrls.add(url);
                  previewPaths.add(image.path);
                }
                setSheetState(() {});
              } catch (error) {
                if (sheetContext.mounted) {
                  ScaffoldMessenger.of(sheetContext).showSnackBar(
                      SnackBar(content: Text('凭证上传失败：$error')));
                }
              } finally {
                if (sheetContext.mounted) {
                  setSheetState(() => uploading = false);
                }
              }
            }

            Future<void> submitAppeal() async {
              if (!canSubmit) return;
              setSheetState(() => submitting = true);
              try {
                final order = await C2cApi.appealOrder(
                  _order.orderNo,
                  reason: reasonController.text,
                  evidenceUrls: evidenceUrls,
                );
                if (!mounted) return;
                setState(() => _order = order);
                if (sheetContext.mounted) Navigator.of(sheetContext).pop();
              } catch (error) {
                if (sheetContext.mounted) {
                  setSheetState(() => submitting = false);
                  ScaffoldMessenger.of(
                    sheetContext,
                  ).showSnackBar(SnackBar(content: Text('$error')));
                }
              }
            }

            return SafeArea(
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
                          child: Center(
                            child: Text(
                              '申诉',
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
                          icon: const Icon(
                            Icons.close,
                            color: Color(0xFFB5BED5),
                            size: 19,
                          ),
                        ),
                      ],
                    ),
                    const Divider(color: Color(0xFF303B58)),
                    const SizedBox(height: 10),
                    const Text(
                      '申诉说明',
                      style: TextStyle(color: Color(0xFFD0D5E3), fontSize: 10),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: reasonController,
                      maxLines: 3,
                      onChanged: (_) => setSheetState(() {}),
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                      decoration: InputDecoration(
                        hintText: '请输入申诉原因',
                        hintStyle: const TextStyle(
                          color: Color(0xFF8994B1),
                          fontSize: 11,
                        ),
                        filled: true,
                        fillColor: const Color(0xFF1C263D),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(9),
                          borderSide: const BorderSide(
                            color: Color(0xFF34415E),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      height: 38,
                      child: OutlinedButton(
                        onPressed: pickEvidence,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFFB5BED5),
                          side: const BorderSide(color: Color(0xFF34415E)),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(9),
                          ),
                        ),
                        child: uploading
                            ? const SizedBox(
                                width: 17,
                                height: 17,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Color(0xFF7897FF),
                                ),
                              )
                            : Text('上传凭证 (${evidenceUrls.length})'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      height: 40,
                      child: ElevatedButton(
                        onPressed: canSubmit ? submitAppeal : null,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF7897FF),
                          disabledBackgroundColor: const Color(0xFF1A243A),
                          foregroundColor: Colors.white,
                          disabledForegroundColor: const Color(0xFF7F899F),
                        ),
                        child: const Text('提交申诉'),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      );
    } finally {
      // BottomSheet 关闭时可能还会完成一次重建，延迟释放避免
      // TextField 在退出动画期间继续访问已销毁的 controller。
      Future<void>.delayed(
        const Duration(milliseconds: 400),
        reasonController.dispose,
      );
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pollTimer?.cancel();
    _cancelReasonController.dispose();
    super.dispose();
  }

  String _time(int milliseconds) {
    final totalSeconds = milliseconds ~/ 1000;
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    final millis = milliseconds % 1000;
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}.${millis.toString().padLeft(3, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final o = _order;
    final seller = o.sellerSnapshot;
    final isBuyer = !o.isSellerRole;
    final canMarkPaid =
        isBuyer &&
        o.status == 'pending_pay' &&
        _metaLoaded &&
        _markPaidRemaining <= 0 &&
        _seconds > 0;
    final canRelease = o.isSellerRole && o.status == 'pending_release';
    return Scaffold(
      backgroundColor: const Color(0xFF0B1022),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0B1022),
        foregroundColor: Colors.white,
        title: const Text('订单详情', style: TextStyle(fontSize: 15)),
        actions: [
          IconButton(
            icon: const Icon(Icons.chat_bubble_outline),
            tooltip: '订单沟通',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => C2cOrderChatPage(orderNo: _order.orderNo),
              ),
            ),
          ),
          const SizedBox(width: 4),
        ],
      ),
      bottomNavigationBar: o.status != 'pending_pay' && !canRelease
          ? null
          : SafeArea(
              top: false,
              child: Container(
                color: const Color(0xFF171F36),
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: double.infinity,
                      height: 40,
                      child: ElevatedButton(
                        onPressed: canRelease
                            ? _showReleaseDialog
                            : canMarkPaid
                                ? _showPaidDialog
                                : null,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: (canRelease || canMarkPaid)
                              ? const Color(0xFF7897FF)
                              : const Color(0xFF1A243A),
                          disabledBackgroundColor: const Color(0xFF1A243A),
                          foregroundColor: Colors.white,
                          disabledForegroundColor: const Color(0xFF7F899F),
                        ),
                        child: Text(canRelease
                            ? '确认放币'
                            : !_metaLoaded
                                ? '我已付款  (加载中...)'
                                : _markPaidRemaining > 0
                                    ? '我已付款  ($_markPaidRemaining s)'
                                    : '我已付款'),
                      ),
                    ),
                    if (isBuyer) ...[
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: _cancelOrder,
                        child: const Text(
                          '取消订单',
                          style: TextStyle(color: Colors.white),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
      body: ListView(
        padding: const EdgeInsets.all(13),
        children: [
          _summary(o),
          if (o.status == 'appealing') ...[
            const SizedBox(height: 12),
            _appealProgress(),
          ],
          const SizedBox(height: 12),
          _progress(),
          if (o.status != 'cancelled') ...[
            const SizedBox(height: 12),
            _sellerInfo(seller),
          ],
          const SizedBox(height: 12),
          _orderInfo(o),
          if (o.status == 'pending_release')
            Center(
              child: TextButton(
                onPressed: _startAppeal,
                child: const Text(
                  '遇到问题？发起申诉',
                  style: TextStyle(color: Color(0xFFB5BED5), fontSize: 10),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _showPaidDialog() async {
    final checks = <bool>[false, false, false];
    final proofUrls = <String>[];
    final previewPaths = <String>[];
    final remarkController = TextEditingController();
    var uploading = false;
    var submitting = false;

    try {
      final completed = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        backgroundColor: const Color(0xFF18213A),
        builder: (sheetContext) => StatefulBuilder(
          builder: (context, setSheetState) {
            final canSubmit =
                checks.every((checked) => checked) &&
                proofUrls.isNotEmpty &&
                !uploading &&
                !submitting;

            Future<void> pickProof() async {
              if (uploading || submitting) return;
              final picked = await ImagePicker().pickImage(
                source: ImageSource.gallery,
                imageQuality: 85,
              );
              if (picked == null) return;
              setSheetState(() => uploading = true);
              try {
                final url = await ImApi.uploadFile(
                  filePath: picked.path,
                  directory: 'c2c-payment',
                );
                proofUrls.add(url);
                previewPaths.add(picked.path);
                setSheetState(() {});
              } catch (error) {
                if (sheetContext.mounted) {
                  ScaffoldMessenger.of(sheetContext).showSnackBar(
                      SnackBar(content: Text('截图上传失败：$error')));
                }
              } finally {
                if (sheetContext.mounted) {
                  setSheetState(() => uploading = false);
                }
              }
            }

            Future<void> submit() async {
              if (!canSubmit) return;
              setSheetState(() => submitting = true);
              try {
                final order = await C2cApi.markOrderPaid(
                  _order.orderNo,
                  proofUrls: proofUrls,
                  paymentRemark: remarkController.text,
                );
                if (!mounted) return;
                setState(() => _order = order);
                if (sheetContext.mounted) {
                  Navigator.of(sheetContext).pop(true);
                }
              } catch (error) {
                if (sheetContext.mounted) {
                  setSheetState(() => submitting = false);
                  ScaffoldMessenger.of(
                    sheetContext,
                  ).showSnackBar(SnackBar(content: Text('$error')));
                }
              }
            }

            return SafeArea(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  12,
                  10,
                  12,
                  12 + MediaQuery.viewInsetsOf(context).bottom,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Center(
                              child: Text(
                                '确认已付款?',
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
                            icon: const Icon(
                              Icons.close,
                              color: Color(0xFFB5BED5),
                              size: 19,
                            ),
                          ),
                        ],
                      ),
                      const Divider(color: Color(0xFF303B58)),
                      const SizedBox(height: 8),
                      const Text(
                        '请确认你已向卖家完成转账，虚假标记可能导致信用受损。',
                        style: TextStyle(
                          color: Color(0xFFB5BED5),
                          fontSize: 10,
                        ),
                      ),
                      const SizedBox(height: 13),
                      const Text(
                        '上传付款凭证',
                        style: TextStyle(color: Colors.white, fontSize: 11),
                      ),
                      const SizedBox(height: 5),
                      const Text(
                        '请上传 1–3 张转账截图，便于卖家核对',
                        style: TextStyle(color: Color(0xFFB5BED5), fontSize: 9),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          ...List.generate(previewPaths.length, (index) {
                            return Stack(
                              clipBehavior: Clip.none,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Image.file(
                                    File(previewPaths[index]),
                                    width: 64,
                                    height: 64,
                                    fit: BoxFit.cover,
                                  ),
                                ),
                                Positioned(
                                  right: -7,
                                  top: -7,
                                  child: GestureDetector(
                                    onTap: () {
                                      proofUrls.removeAt(index);
                                      previewPaths.removeAt(index);
                                      setSheetState(() {});
                                    },
                                    child: const CircleAvatar(
                                      radius: 9,
                                      backgroundColor: Color(0xFF46516C),
                                      child: Icon(
                                        Icons.close,
                                        size: 12,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            );
                          }),
                          if (previewPaths.length < 3)
                            GestureDetector(
                              onTap: pickProof,
                              child: Container(
                                width: 64,
                                height: 64,
                                decoration: BoxDecoration(
                                  color: const Color(0xFF11182D),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: const Color(0xFF34415E),
                                  ),
                                ),
                                child: Center(
                                  child: uploading
                                      ? const SizedBox(
                                          width: 18,
                                          height: 18,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: Color(0xFF7897FF),
                                          ),
                                        )
                                      : const Icon(
                                          Icons.add,
                                          color: Color(0xFFB5BED5),
                                        ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      ...[
                        '我已按订单金额完成转账',
                        '收款户名与卖家一致（${_order.sellerSnapshot['accountName']?.toString() ?? '-'}）',
                        '收款账号与卖家一致（${_order.sellerSnapshot['accountNo']?.toString() ?? _order.sellerSnapshot['accountNoMasked']?.toString() ?? '-'}）',
                      ].asMap().entries.map(
                            (entry) => GestureDetector(
                              onTap: () => setSheetState(
                                () => checks[entry.key] = !checks[entry.key],
                              ),
                              child: Container(
                                margin: const EdgeInsets.only(bottom: 6),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 9,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF0C1225),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      checks[entry.key]
                                          ? Icons.check_box
                                          : Icons.check_box_outline_blank,
                                      color: checks[entry.key]
                                          ? const Color(0xFF7897FF)
                                          : const Color(0xFF7F899F),
                                      size: 17,
                                    ),
                                    const SizedBox(width: 7),
                                    Expanded(
                                      child: Text(
                                        entry.value,
                                        style: const TextStyle(
                                          color: Color(0xFFD0D5E3),
                                          fontSize: 10,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      const Text(
                        '转账备注',
                        style: TextStyle(color: Colors.white, fontSize: 10),
                      ),
                      const SizedBox(height: 5),
                      TextField(
                        controller: remarkController,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                        ),
                        decoration: InputDecoration(
                          hintText: '选填，如转账后四位或备注信息',
                          hintStyle: const TextStyle(
                            color: Color(0xFF8994B1),
                            fontSize: 10,
                          ),
                          filled: true,
                          fillColor: const Color(0xFF1C263D),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(9),
                            borderSide: const BorderSide(
                              color: Color(0xFF34415E),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        height: 40,
                        child: ElevatedButton(
                          onPressed: canSubmit ? submit : null,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF7897FF),
                            disabledBackgroundColor: const Color(0xFF1A243A),
                            foregroundColor: Colors.white,
                            disabledForegroundColor: const Color(0xFF7F899F),
                          ),
                          child: const Text('我已付款'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      );
      if (completed == true && mounted) _tick();
    } finally {
      remarkController.dispose();
    }
  }

  /// 卖家确认放币：输入交易密码后调用放币接口。
  Future<void> _showReleaseDialog() async {
    final controller = TextEditingController();
    final password = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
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
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text.trim()),
            child: const Text('确认放币'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (password == null || password.isEmpty || !mounted) return;
    try {
      final order = await C2cApi.releaseOrder(
        _order.orderNo,
        tradePassword: password,
      );
      if (mounted) setState(() => _order = order);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$error')));
      }
    }
  }

  Future<void> _cancelOrder() async {
    _cancelReasonController.clear();
    final reason = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF18213A),
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Center(
                        child: Text(
                          '取消订单?',
                          style: TextStyle(
                            color: Colors.white,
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
                const SizedBox(height: 10),
                const Text(
                  '取消后订单结束，请仅在未付款时取消。',
                  style: TextStyle(color: Color(0xFFB5BED5), fontSize: 11),
                ),
                const SizedBox(height: 13),
                const Text(
                  '取消原因',
                  style: TextStyle(color: Color(0xFFD0D5E3), fontSize: 10),
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: _cancelReasonController,
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                  decoration: InputDecoration(
                    hintText: '选填，说明取消原因',
                    hintStyle: const TextStyle(color: Color(0xFF8994B1)),
                    filled: true,
                    fillColor: const Color(0xFF1C263D),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(9),
                      borderSide: const BorderSide(color: Color(0xFF34415E)),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  height: 40,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(9),
                      gradient: const LinearGradient(
                        colors: [Color(0xFF6687FF), Color(0xFF8D4DFF)],
                      ),
                    ),
                    child: TextButton(
                      onPressed: () => Navigator.of(
                        sheetContext,
                      ).pop(_cancelReasonController.text.trim()),
                      child: const Text(
                        '取消订单',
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
          ),
        );
      },
    );
    if (reason == null || !mounted) return;
    try {
      final order = await C2cApi.cancelOrder(
        _order.orderNo,
        reason: reason,
      );
      if (mounted) setState(() => _order = order);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$error')));
      }
    }
  }

  Widget _summary(C2cOrder o) {
    return _panel(
      children: [
        Row(
          children: [
            Text(
              _statusTitle(o.status),
              style: TextStyle(
                color: o.status == 'cancelled'
                    ? const Color(0xFFB5BED5)
                    : o.status == 'appealing'
                        ? const Color(0xFFFF7180)
                        : const Color(0xFF7897FF),
                fontSize: 11,
              ),
            ),
            const Spacer(),
            Text(
              o.isSellerRole ? '我是卖家' : '我是买家',
              style: const TextStyle(color: Colors.white, fontSize: 10),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          '${o.usdtAmount.toStringAsFixed(0)} USDT',
          style: TextStyle(
            color: o.status == 'appealing'
                ? const Color(0xFFFF7180)
                : const Color(0xFF7897FF),
            fontSize: 20,
            fontWeight: FontWeight.w800,
          ),
        ),
        RichText(
          text: TextSpan(
            children: [
              TextSpan(
                text: '${o.fiatAmount.toStringAsFixed(2)} CNY',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              TextSpan(
                text: '  · 单价 ${o.price}',
                style: const TextStyle(color: Color(0xFFB5BED5), fontSize: 10),
              ),
            ],
          ),
        ),
        if (o.status == 'cancelled') ...[
          const SizedBox(height: 14),
          const Text(
            '订单已取消',
            style: TextStyle(color: Color(0xFFB5BED5), fontSize: 10),
          ),
        ] else if (o.status == 'appealing') ...[
          const SizedBox(height: 14),
          const Text(
            '申诉已提交，请等待平台处理',
            style: TextStyle(color: Color(0xFFB5BED5), fontSize: 10),
          ),
        ] else if (o.status == 'pending_release') ...[
          const SizedBox(height: 14),
          Text(
            o.isSellerRole ? '买家已付款，请确认放币' : '已标记付款，等待卖家确认放币',
            style: const TextStyle(color: Color(0xFFB5BED5), fontSize: 10),
          ),
          const SizedBox(height: 10),
          _remainingTimePanel('放币剩余时间', _releaseRemainingMs),
        ] else ...[
          const SizedBox(height: 14),
          const Text(
            '请按下方收款信息完成付款，再点击「我已付款」',
            style: TextStyle(color: Color(0xFFB5BED5), fontSize: 10),
          ),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF202D58),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              children: [
                const Text(
                  '付款剩余时间',
                  style: TextStyle(color: Color(0xFFD0D5E3), fontSize: 10),
                ),
                const SizedBox(height: 4),
                Text(
                  _time(_payRemainingMs),
                  style: const TextStyle(
                    color: Color(0xFF7897FF),
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  String _statusTitle(String status) => switch (status) {
        'cancelled' => '已取消',
        'appealing' => '申诉中',
        'pending_release' => '待放币',
        'completed' => '已完成',
        _ => '待付款',
      };

  Widget _progress() {
    return _panel(
      children: [
        const Text(
          '交易进度',
          style: TextStyle(color: Color(0xFFD0D5E3), fontSize: 10),
        ),
        const SizedBox(height: 10),
        _step('1', '订单创建', true, error: _order.status == 'cancelled'),
        _step(
          '2',
          '买家已付款',
          _order.status == 'appealing' || _order.status == 'pending_release' ||
              _order.status == 'completed',
        ),
        _step(
          '3',
          _order.status == 'cancelled'
              ? '订单已取消'
              : _order.status == 'appealing'
                  ? '申诉处理中'
                  : '卖家已放币',
          _order.status == 'cancelled' ||
              _order.status == 'appealing' ||
              _order.status == 'completed',
          error: _order.status == 'cancelled',
          isLast: true,
        ),
      ],
    );
  }

  Widget _remainingTimePanel(String label, int milliseconds) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0xFF202D58),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          children: [
            Text(
              label,
              style: const TextStyle(color: Color(0xFFD0D5E3), fontSize: 10),
            ),
            const SizedBox(height: 4),
            Text(
              _time(milliseconds),
              style: const TextStyle(
                color: Color(0xFF7897FF),
                fontSize: 21,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      );

  Widget _appealProgress() {
    final appeal = _appeal;
    final status = appeal?.status ?? 'pending';
    final statusText = switch (status) {
      'resolved' => '已处理',
      'rejected' => '已驳回',
      _ => '待仲裁',
    };
    return _panel(
      children: [
        const Row(
          children: [
            Text(
              '申诉进度',
              style: TextStyle(color: Colors.white, fontSize: 11),
            ),
            Spacer(),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: const Color(0xFF49253B),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Text(
            statusText,
            style: const TextStyle(color: Color(0xFFFF8B9A), fontSize: 9),
          ),
        ),
        if (appeal != null && appeal.evidenceUrls.isNotEmpty) ...[
          const SizedBox(height: 10),
          SizedBox(
            height: 64,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: appeal.evidenceUrls.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, index) => ClipRRect(
                borderRadius: BorderRadius.circular(9),
                child: Image.network(
                  appeal.evidenceUrls[index],
                  width: 64,
                  height: 64,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => Container(
                    width: 64,
                    height: 64,
                    color: const Color(0xFF0C1225),
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _step(
    String number,
    String text,
    bool active, {
    bool error = false,
    bool isLast = false,
  }) =>
      IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 22,
              child: Column(
                children: [
                  CircleAvatar(
                    radius: 11,
                    backgroundColor: active
                        ? error
                            ? const Color(0xFFFF7180)
                            : const Color(0xFF7897FF)
                        : const Color(0xFF0C1225),
                    child: Text(
                      number,
                      style: const TextStyle(color: Colors.white, fontSize: 10),
                    ),
                  ),
                  if (!isLast)
                    Expanded(
                      child: Align(
                        alignment: Alignment.topCenter,
                        child: Container(
                            width: 1, color: const Color(0xFF53617F)),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Padding(
                // 步骤节点之间留出更大间距，连接线更长且能抵达下一步。
                padding: EdgeInsets.only(bottom: isLast ? 0 : 20),
                child: Text(
                  text,
                  style: TextStyle(
                    color: active
                        ? error
                            ? const Color(0xFFFF7180)
                            : const Color(0xFF7897FF)
                        : Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ),
      );

  Widget _sellerInfo(Map<String, dynamic> s) {
    return _panel(
      children: [
        Row(
          children: [
            const Text(
              '卖家收款信息',
              style: TextStyle(
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
            const Spacer(),
            _paymentTypeView(s['type']?.toString()),
          ],
        ),
        const SizedBox(height: 10),
        if (_order.status != 'appealing' && _order.status != 'pending_release')
          _copyRow(
            '请按此金额付款',
            '${_order.fiatAmount.toStringAsFixed(2)} CNY',
            highlighted: true,
          ),
        _copyRow('户名', s['accountName']?.toString() ?? '-'),
        _copyRow(
          '账号',
          s['accountNo']?.toString() ?? s['accountNoMasked']?.toString() ?? '-',
        ),
        _copyRow('银行名称', s['bankName']?.toString() ?? '-'),
      ],
    );
  }

  Widget _paymentTypeView(String? type) {
    final normalized = type?.toLowerCase() ?? 'bank';
    final label = switch (normalized) {
      'alipay' => '支付宝',
      'wechat' => '微信',
      _ => '银行卡',
    };
    final asset = switch (normalized) {
      'alipay' => 'assets/alipay.svg',
      'wechat' => 'assets/wechat.svg',
      _ => null,
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (asset != null)
          SvgPicture.asset(asset, width: 13, height: 13)
        else
          const Icon(
            Icons.credit_card_outlined,
            color: Color(0xFF4E8BFF),
            size: 14,
          ),
        const SizedBox(width: 4),
        Text(
          label,
          style: const TextStyle(color: Color(0xFFB5BED5), fontSize: 10),
        ),
      ],
    );
  }

  Widget _copyRow(String label, String value, {bool highlighted = false}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 7),
      padding: EdgeInsets.symmetric(
        horizontal: 10,
        vertical: highlighted ? 12 : 10,
      ),
      decoration: BoxDecoration(
          color: highlighted
              ? const Color(0xFF222D55)
              : const Color(0xFF0C1225),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Row(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(color: Color(0xFFB5BED5), fontSize: 9),
              ),
              const SizedBox(height: 4),
              Text(
                value,
                style: TextStyle(
                  color: highlighted ? const Color(0xFF7897FF) : Colors.white,
                  fontSize: highlighted ? 17 : 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const Spacer(),
          GestureDetector(
            onTap: () async {
              await Clipboard.setData(ClipboardData(text: value));
              if (!mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('已复制'), duration: Duration(milliseconds: 800)),
              );
            },
            behavior: HitTestBehavior.opaque,
            child: const Padding(
              padding: EdgeInsets.all(4),
              child: Text(
                '复制',
                style: TextStyle(color: Color(0xFF7897FF), fontSize: 10),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _orderInfo(C2cOrder o) {
    return _panel(
      children: [
        const Text(
          '订单信息',
          style: TextStyle(color: Color(0xFFB5BED5), fontSize: 10),
        ),
        const SizedBox(height: 12),
        _copyRow('订单号', o.orderNo),
        _copyRow('手续费', '${o.fee.toStringAsFixed(2)} USDT'),
        if (o.status == 'cancelled' &&
            o.cancelReason != null &&
            o.cancelReason!.isNotEmpty)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(top: 2),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            decoration: BoxDecoration(
              color: const Color(0xFF38283C),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Text(
              o.cancelReason!,
              style: const TextStyle(color: Color(0xFFFF7180), fontSize: 10),
            ),
          ),
      ],
    );
  }

  Widget _panel({required List<Widget> children}) => Container(
        padding: const EdgeInsets.all(13),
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
