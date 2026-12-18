import 'package:flutter/material.dart';

import '../../services/api_client.dart';
import '../../services/pay_api.dart';
import '../../shared/app_theme.dart';
import 'top_up_withdrawal_page.dart';

/// 钱包记录 tab（充值 / 提现；无转账）。
enum WalletRecordTab { deposit, withdrawal }

/// 钱包记录页：充值订单 / 提现记录分页列表。
class WalletRecordsPage extends StatefulWidget {
  const WalletRecordsPage({super.key, this.initialTab = WalletRecordTab.deposit});

  final WalletRecordTab initialTab;

  @override
  State<WalletRecordsPage> createState() => _WalletRecordsPageState();
}

class _WalletRecordsPageState extends State<WalletRecordsPage> {
  static const _pageSize = 10;

  final _scrollController = ScrollController();
  final List<_RecordItem> _items = [];

  late WalletRecordTab _tab = widget.initialTab;
  int _total = 0;
  int _nextPage = 1;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;

  bool get _hasMore => _items.length < _total;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _loadInitial();
  }

  @override
  void dispose() {
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients || !_hasMore || _loadingMore) return;
    if (_scrollController.position.extentAfter < 180) _loadMore();
  }

  Future<void> _loadInitial() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _loadingMore = false;
        _error = null;
        _nextPage = 1;
        _items.clear();
        _total = 0;
      });
    }
    try {
      final page = await _fetchPage(pageNo: 1);
      if (!mounted) return;
      setState(() {
        _items
          ..clear()
          ..addAll(page.items);
        _total = page.total;
        _nextPage = 2;
      });
    } catch (e) {
      if (mounted) setState(() => _error = ApiClient.errorMessage(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadMore() async {
    if (!_hasMore || _loadingMore) return;
    setState(() => _loadingMore = true);
    try {
      final page = await _fetchPage(pageNo: _nextPage);
      if (!mounted) return;
      setState(() {
        _items.addAll(page.items);
        _total = page.total;
        _nextPage++;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(ApiClient.errorMessage(e)),
            behavior: SnackBarBehavior.floating),
      );
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<_RecordPageData> _fetchPage({required int pageNo}) async {
    switch (_tab) {
      case WalletRecordTab.deposit:
        final page =
            await PayApi.getDepositOrders(pageNo: pageNo, pageSize: _pageSize);
        return _RecordPageData(
          total: page.total,
          items: page.list.map((e) => _RecordItem.deposit(e)).toList(),
        );
      case WalletRecordTab.withdrawal:
        final page =
            await PayApi.getWithdrawals(pageNo: pageNo, pageSize: _pageSize);
        return _RecordPageData(
          total: page.total,
          items: page.list.map((e) => _RecordItem.withdrawal(e)).toList(),
        );
    }
  }

  void _changeTab(WalletRecordTab tab) {
    if (_tab == tab) return;
    setState(() => _tab = tab);
    _loadInitial();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Scaffold(
      backgroundColor: colors.bg,
      body: Column(
        children: [
          // 顶栏
          Container(
            color: colors.surface,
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
                        icon: Icon(Icons.chevron_left,
                            size: 34, color: colors.surfaceText),
                      ),
                    ),
                    Text(
                      '钱包记录',
                      style: TextStyle(
                        color: colors.surfaceText,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
            child: _TabBar(selected: _tab, onChanged: _changeTab),
          ),
          Expanded(
            child: _loading && _items.isEmpty
                ? const Center(child: CircularProgressIndicator())
                : _error != null && _items.isEmpty
                    ? Center(
                        child: TextButton(
                          onPressed: _loadInitial,
                          child: Text(_error!,
                              style: TextStyle(color: colors.muted)),
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: _loadInitial,
                        child: ListView.builder(
                          controller: _scrollController,
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(12, 6, 12, 22),
                          itemCount: _items.isEmpty ? 1 : _items.length + 1,
                          itemBuilder: (context, index) {
                            if (_items.isEmpty) {
                              return Padding(
                                padding: const EdgeInsets.only(top: 140),
                                child: Center(
                                  child: Text('暂无记录',
                                      style:
                                          TextStyle(color: colors.muted)),
                                ),
                              );
                            }
                            if (index < _items.length) {
                              return _RecordCard(item: _items[index]);
                            }
                            if (_loadingMore) {
                              return const Padding(
                                padding: EdgeInsets.symmetric(vertical: 18),
                                child:
                                    Center(child: CircularProgressIndicator()),
                              );
                            }
                            return Padding(
                              padding:
                                  const EdgeInsets.symmetric(vertical: 18),
                              child: Center(
                                child: Text('没有更多了',
                                    style:
                                        TextStyle(color: colors.muted)),
                              ),
                            );
                          },
                        ),
                      ),
          ),
        ],
      ),
    );
  }
}

class _TabBar extends StatelessWidget {
  const _TabBar({required this.selected, required this.onChanged});

  final WalletRecordTab selected;
  final ValueChanged<WalletRecordTab> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      height: 40,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.divider),
      ),
      child: Row(
        children: [
          _TabItem(
            label: '充值',
            selected: selected == WalletRecordTab.deposit,
            onTap: () => onChanged(WalletRecordTab.deposit),
          ),
          _TabItem(
            label: '提现',
            selected: selected == WalletRecordTab.withdrawal,
            onTap: () => onChanged(WalletRecordTab.withdrawal),
          ),
        ],
      ),
    );
  }
}

class _TabItem extends StatelessWidget {
  const _TabItem({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? colors.sectionBg : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? colors.text : colors.muted,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

class _RecordCard extends StatelessWidget {
  const _RecordCard({required this.item});

  final _RecordItem item;

  /// 充值订单卡点击：用该订单数据打开充值信息面板
  ///（地址/支付金额/倒计时/二维码/注意事项，轮询到账照常）。
  void _openDepositSheet(BuildContext context) {
    final order = item.depositOrder;
    if (order == null) return;
    showTopUpInformationSheet(
      context,
      chain: order.chain,
      existingOrder: order,
      onBalanceChanged: () async {
        // 充值到账后广播刷新「我的」余额胶囊等
        balanceRefreshSignal.add(null);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return GestureDetector(
      onTap: item.depositOrder != null
          ? () => _openDepositSheet(context)
          : null,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: colors.card,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colors.divider),
        ),
        child: item.depositOrder != null
            ? _DepositCard(order: item.depositOrder!)
            : _WithdrawalCard(record: item.withdrawalRecord!),
      ),
    );
  }
}

/// 充值订单卡。
class _DepositCard extends StatelessWidget {
  const _DepositCard({required this.order});

  final DepositOrder order;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                order.orderNo,
                style: TextStyle(
                    color: colors.text,
                    fontSize: 14,
                    fontWeight: FontWeight.w700),
              ),
            ),
            _StatusChip(text: _depositStatusText(order.status)),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          '${formatWalletAmount(order.requestAmount)} ${order.token.isEmpty ? 'USDT' : order.token}',
          style: TextStyle(
              color: colors.text,
              fontSize: 15,
              fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Text(
          order.networkLabel.isNotEmpty ? order.networkLabel : order.chain,
          style: TextStyle(color: colors.muted, fontSize: 11),
        ),
        const SizedBox(height: 6),
        Text(
          '过期时间 ${_formatDateTime(order.expiresAt)}',
          style: TextStyle(color: colors.muted, fontSize: 11),
        ),
      ],
    );
  }
}

/// 提现记录卡。
class _WithdrawalCard extends StatelessWidget {
  const _WithdrawalCard({required this.record});

  final WalletWithdrawalRecord record;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '${formatWalletAmount(record.amount)} USDT',
                style: TextStyle(
                    color: colors.text,
                    fontSize: 15,
                    fontWeight: FontWeight.w700),
              ),
            ),
            _StatusChip(text: _withdrawStatusText(record.status)),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          '地址 ${record.toAddress}',
          style: TextStyle(color: colors.muted, fontSize: 11),
        ),
        const SizedBox(height: 6),
        Text(
          '手续费 ${formatWalletAmount(record.fee)} USDT',
          style: TextStyle(color: colors.muted, fontSize: 11),
        ),
        const SizedBox(height: 6),
        Text(
          _formatDateTime(record.createTime),
          style: TextStyle(color: colors.muted, fontSize: 11),
        ),
      ],
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: colors.sectionBg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: TextStyle(
            color: colors.text,
            fontSize: 10,
            fontWeight: FontWeight.w700),
      ),
    );
  }
}

enum _RecordKind { deposit, withdrawal }

class _RecordItem {
  const _RecordItem._(this.kind, {this.depositOrder, this.withdrawalRecord});

  factory _RecordItem.deposit(DepositOrder order) =>
      _RecordItem._(_RecordKind.deposit, depositOrder: order);

  factory _RecordItem.withdrawal(WalletWithdrawalRecord record) =>
      _RecordItem._(_RecordKind.withdrawal, withdrawalRecord: record);

  final _RecordKind kind;
  final DepositOrder? depositOrder;
  final WalletWithdrawalRecord? withdrawalRecord;
}

class _RecordPageData {
  const _RecordPageData({required this.total, required this.items});

  final int total;
  final List<_RecordItem> items;
}

String _depositStatusText(int status) {
  switch (status) {
    case 0:
      return '待支付';
    case 1:
      return '支付匹配';
    case 2:
      return '充值到账';
    case 3:
      return '已过期';
    case 4:
      return '人工审核';
    case 5:
      return '已拒绝';
    case 6:
      return '已取消';
    default:
      return '未知';
  }
}

String _withdrawStatusText(int status) {
  switch (status) {
    case 0:
    case 1:
      return '处理中';
    case 2:
      return '成功';
    case 3:
      return '失败';
    case 4:
      return '已拒绝';
    default:
      return '未知';
  }
}

String _formatDateTime(DateTime? value) {
  if (value == null) return '--';
  String two(int v) => v.toString().padLeft(2, '0');
  return '${value.year}/${value.month}/${value.day} '
      '${two(value.hour)}:${two(value.minute)}:${two(value.second)}';
}
