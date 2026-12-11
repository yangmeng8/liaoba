import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/c2c_api.dart';
import 'c2c_order_detail_page.dart';
import 'c2c_page.dart';

/// C2C 我的订单列表（状态页签 + 倒计时）。
class C2cOrdersPage extends StatefulWidget {
  const C2cOrdersPage({super.key});
  @override
  State<C2cOrdersPage> createState() => _C2cOrdersPageState();
}

class _C2cOrdersPageState extends State<C2cOrdersPage> {
  List<({String label, String? status})> get _tabs => [
        (label: '全部', status: null),
        (label: '待付款', status: 'pending_pay'),
        (label: '待放币', status: 'pending_release'),
        (label: '申诉中', status: 'appealing'),
        (label: '已完成', status: 'completed'),
        (label: '已取消', status: 'cancelled'),
      ];

  int _selected = 0;
  bool _loading = true;
  List<C2cOrder> _orders = const [];
  Timer? _countdownTimer;

  @override
  void initState() {
    super.initState();
    _load();
    _countdownTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final result = await C2cApi.getOrders(status: _tabs[_selected].status);
      if (mounted) setState(() => _orders = result.orders);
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
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: const Color(0xFF0B1022),
        appBar: AppBar(
          backgroundColor: const Color(0xFF0B1022),
          foregroundColor: Colors.white,
          title: const Text('我的订单', style: TextStyle(fontSize: 15)),
        ),
        body: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 20),
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (var i = 0; i < _tabs.length; i++) ...[
                      if (i > 0) const SizedBox(width: 8),
                      GestureDetector(
                        onTap: () {
                          if (_selected == i) return;
                          setState(() => _selected = i);
                          _load();
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: _selected == i
                                ? const Color(0xFF7897FF)
                                : const Color(0xFF11182D),
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Text(
                            _tabs[i].label,
                            style: TextStyle(
                              color: _selected == i
                                  ? Colors.white
                                  : const Color(0xFFB5BED5),
                              fontSize: 10,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(50),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_orders.isEmpty)
                _emptyState()
              else
                ..._orders.map(_orderCard),
            ],
          ),
        ),
      );

  Widget _orderCard(C2cOrder order) => GestureDetector(
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => C2cOrderDetailPage(order: order))),
        child: Container(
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
                  _statusChip(order.status),
                  const SizedBox(width: 6),
                  Chip(
                    label: Text(
                      order.isSellerRole ? '我是卖家' : '我是买家',
                      style: const TextStyle(fontSize: 10, color: Colors.white),
                    ),
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    backgroundColor: const Color(0xFF0C1225),
                    side: BorderSide.none,
                  ),
                  const Spacer(),
                  const Icon(Icons.chevron_right, color: Color(0xFFB5BED5)),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '${_number(order.usdtAmount)} USDT',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                '${_number(order.fiatAmount)} ${order.fiatCode} · ${_number(order.price)}',
                style: const TextStyle(color: Color(0xFFD0D5E3), fontSize: 11),
              ),
              const SizedBox(height: 10),
              if (order.status == 'pending_pay')
                _countdown(order.payExpireAt, '付款剩余时间')
              else if (order.status == 'pending_release')
                _countdown(order.releaseExpireAt, '放币剩余时间')
              else
                Text(
                  _description(order.status),
                  style: const TextStyle(color: Color(0xFFB5BED5), fontSize: 10),
                ),
              const SizedBox(height: 9),
              const Divider(height: 1, color: Color(0xFF202B44)),
              const SizedBox(height: 7),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      order.orderNo,
                      style: const TextStyle(color: Color(0xFF8994B1), fontSize: 9),
                    ),
                  ),
                  Text(
                    _date(order.createTime),
                    style: const TextStyle(color: Color(0xFF8994B1), fontSize: 9),
                  ),
                ],
              ),
            ],
          ),
        ),
      );

  Widget _statusChip(String status) => Chip(
        label: Text(
          _statusLabel(status),
          style: TextStyle(
            color: status == 'appealing'
                ? const Color(0xFFFF8B9A)
                : const Color(0xFFD0D5E3),
            fontSize: 10,
          ),
        ),
        padding: EdgeInsets.zero,
        visualDensity: VisualDensity.compact,
        backgroundColor: status == 'appealing'
            ? const Color(0xFF49253B)
            : const Color(0xFF30394E),
        side: BorderSide.none,
      );

  Widget _countdown(int deadline, String label) {
    final remaining = (deadline - DateTime.now().millisecondsSinceEpoch).clamp(
      0,
      86400000,
    );
    final totalSeconds = remaining ~/ 1000;
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    final centiseconds = (remaining % 1000) ~/ 10;
    final text =
        '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}.${centiseconds.toString().padLeft(2, '0')}';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0xFF202D58),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Row(
        children: [
          Text(label,
              style: const TextStyle(color: Color(0xFFD0D5E3), fontSize: 9)),
          const Spacer(),
          Text(
            text,
            style: const TextStyle(
              color: Color(0xFF7897FF),
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  Widget _emptyState() => Container(
        margin: const EdgeInsets.only(top: 4),
        padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
        decoration: BoxDecoration(
          color: const Color(0xFF171F36),
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: const Color(0xFF303B58)),
        ),
        child: Column(
          children: [
            const Text(
              '该状态下暂无订单',
              style: TextStyle(
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 7),
            const Text(
              '去 C2C 市场浏览广告，买或卖一笔 USDT',
              style: TextStyle(color: Color(0xFFB5BED5), fontSize: 10),
            ),
            const SizedBox(height: 13),
            SizedBox(
              width: double.infinity,
              height: 38,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(9),
                  gradient: const LinearGradient(
                    colors: [Color(0xFF6687FF), Color(0xFF8D4DFF)],
                  ),
                ),
                child: TextButton(
                  onPressed: () => Navigator.of(
                    context,
                  ).push(MaterialPageRoute(builder: (_) => const C2cPage())),
                  child: const Text(
                    '去交易',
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
      );

  String _statusLabel(String status) => switch (status) {
        'pending_pay' => '待付款',
        'pending_release' => '待放币',
        'appealing' => '申诉中',
        'completed' => '已完成',
        'cancelled' => '已取消',
        _ => status,
      };

  String _description(String status) => switch (status) {
        'pending_pay' => '请在付款期限内完成转账',
        'pending_release' => '等待卖家放币',
        'appealing' => '申诉处理中',
        'completed' => '订单已完成',
        'cancelled' => '订单已取消',
        _ => '订单处理中',
      };

  String _number(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(2);

  String _date(int timestamp) {
    if (timestamp <= 0) return '--';
    final d = DateTime.fromMillisecondsSinceEpoch(timestamp).toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.year}/${two(d.month)}/${two(d.day)} ${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
  }
}
