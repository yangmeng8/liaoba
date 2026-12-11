import 'package:flutter/material.dart';

import '../../services/c2c_api.dart';
import 'c2c_ad_detail_page.dart';
import 'c2c_publish_ad_page.dart';

/// C2C 我的广告列表（状态页签 + 下架/重新发布）。
class C2cMyAdsPage extends StatefulWidget {
  const C2cMyAdsPage({super.key});
  @override
  State<C2cMyAdsPage> createState() => _C2cMyAdsPageState();
}

class _C2cMyAdsPageState extends State<C2cMyAdsPage> {
  List<C2cAd> _ads = const [];
  bool _loading = true;
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final ads = await C2cApi.getMyAds();
      if (mounted) setState(() => _ads = ads);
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

  Future<void> _offlineAd(C2cAd ad) async {
    try {
      await C2cApi.offlineAd(ad.id);
      await _load();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$error')));
      }
    }
  }

  List<C2cAd> get _visible => _ads.where((ad) {
        return switch (_tab) {
          0 => true,
          1 => ad.status == 'online',
          2 => ad.status == 'pending',
          3 => ad.status == 'rejected',
          _ => ad.status == 'offline' || ad.status == 'finished',
        };
      }).toList();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0B1022),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0B1022),
        foregroundColor: Colors.white,
        title: const Text('我的广告', style: TextStyle(fontSize: 15)),
        actions: [
          IconButton(
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const C2cPublishAdPage())),
            icon: const Icon(Icons.add),
          ),
        ],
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
                  '全部',
                  '上架中',
                  '待审核',
                  '审核驳回',
                  '已结束',
                ].asMap().entries.map(
                      (e) => Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: _tabChip(e.value, e.key),
                      ),
                    ).toList(),
              ),
            ),
            const SizedBox(height: 18),
            if (_loading)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(30),
                  child: CircularProgressIndicator(),
                ),
              )
            else if (_visible.isEmpty)
              _emptyState()
            else
              ..._visible.map(_adCard),
          ],
        ),
      ),
    );
  }

  Widget _tabChip(String label, int index) => GestureDetector(
        onTap: () => setState(() => _tab = index),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: _tab == index
                ? const Color(0xFF6687FF)
                : const Color(0xFF171F36),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: _tab == index ? Colors.white : const Color(0xFFB8C0D3),
              fontSize: 11,
            ),
          ),
        ),
      );

  Widget _emptyState() {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 13, 12, 13),
      decoration: BoxDecoration(
        color: const Color(0xFF171F36),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: const Color(0xFF303B58)),
      ),
      child: Column(
        children: [
          const Text(
            '该状态下暂无广告',
            style: TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 7),
          const Text(
            '发布广告后，买家或卖家会在这里看到你的挂单',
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
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const C2cPublishAdPage()),
                ),
                child: const Text(
                  '发布广告',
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
  }

  Widget _adCard(C2cAd ad) {
    final rejected = ad.status == 'rejected';
    final offline = ad.status == 'offline';
    final progress = ad.totalAmount == 0
        ? 0.0
        : (ad.remainingAmount / ad.totalAmount).clamp(0.0, 1.0);
    final card = Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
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
              _statusChip(ad),
              const Spacer(),
              if (ad.status == 'online')
                const Icon(Icons.chevron_right, color: Color(0xFFB5BED5)),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            '发布于 ${_formatTime(ad.createTime)}',
            style: const TextStyle(color: Color(0xFFB5BED5), fontSize: 9),
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                ad.price.toStringAsFixed(2),
                style: const TextStyle(
                  color: Color(0xFF7897FF),
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(width: 5),
              Text(
                '${ad.fiatCode}/USDT',
                style: const TextStyle(color: Colors.white, fontSize: 17),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Text(
                '剩余 ${ad.remainingAmount.round()} / ${ad.totalAmount.round()} USDT',
                style: const TextStyle(color: Colors.white, fontSize: 10),
              ),
              const Spacer(),
              Text(
                '${(progress * 100).toStringAsFixed(0)}%',
                style: const TextStyle(color: Color(0xFFD0D5E3), fontSize: 10),
              ),
            ],
          ),
          const SizedBox(height: 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 5,
              backgroundColor: const Color(0xFF46516C),
              valueColor: AlwaysStoppedAnimation(
                rejected || offline
                    ? const Color(0xFF46516C)
                    : const Color(0xFF6D8CFF),
              ),
            ),
          ),
          const SizedBox(height: 9),
          Text(
            '限额 ${ad.minSingle.round()}-${ad.maxSingle.round()} USDT',
            style: const TextStyle(color: Color(0xFFB5BED5), fontSize: 9),
          ),
          if (ad.status == 'online') ...[
            const SizedBox(height: 9),
            const Text(
              '广告已上架，等待对方下单',
              style: TextStyle(color: Color(0xFFB5BED5), fontSize: 9),
            ),
          ],
          if (offline) ...[
            const SizedBox(height: 9),
            const Text(
              '广告已下架，可重新发布',
              style: TextStyle(color: Color(0xFFB5BED5), fontSize: 9),
            ),
          ],
          if (rejected && ad.rejectReason != null) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFF38283C),
                borderRadius: BorderRadius.circular(9),
              ),
              child: RichText(
                text: TextSpan(
                  style: const TextStyle(
                    color: Color(0xFFFFB1B8),
                    fontSize: 10,
                  ),
                  children: [
                    const TextSpan(text: '驳回原因\n'),
                    TextSpan(
                      text: ad.rejectReason,
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 9),
            const Text(
              '卖单冻结资金已退回。请按驳回原因修改后重新发布',
              style: TextStyle(color: Color(0xFFB5BED5), fontSize: 9),
            ),
          ],
          const SizedBox(height: 10),
          _actionButton(ad, rejected),
        ],
      ),
    );
    return ad.status == 'online'
        ? GestureDetector(
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => C2cAdDetailPage(adId: ad.id)),
            ),
            child: card,
          )
        : card;
  }

  Widget _actionButton(C2cAd ad, bool rejected) {
    final label = rejected ? '重新发布' : ad.status == 'online' ? '下架' : '重新发布';
    if (rejected) {
      return SizedBox(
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
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => C2cPublishAdPage(initialAd: ad),
              ),
            ),
            child: Text(label, style: const TextStyle(color: Colors.white)),
          ),
        ),
      );
    }
    return OutlinedButton(
      onPressed: ad.status == 'online'
          ? () => _offlineAd(ad)
          : () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => C2cPublishAdPage(initialAd: ad),
                ),
              ),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(double.infinity, 38),
        foregroundColor: Colors.white,
        side: const BorderSide(color: Color(0xFF46516C)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
      ),
      child: Text(label),
    );
  }

  String _formatTime(int milliseconds) {
    if (milliseconds <= 0) return '--';
    final date = DateTime.fromMillisecondsSinceEpoch(milliseconds);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${date.year}/${two(date.month)}/${two(date.day)} '
        '${two(date.hour)}:${two(date.minute)}:${two(date.second)}';
  }

  Widget _statusChip(C2cAd ad) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _badge(
            ad.side == 'sell' ? '出售 USDT' : '求购 USDT',
            const Color(0xFF30394E),
          ),
          const SizedBox(width: 6),
          _badge(
            _statusText(ad.status),
            ad.status == 'online'
                ? const Color(0xFF164B42)
                : ad.status == 'rejected'
                    ? const Color(0xFF522B3B)
                    : const Color(0xFF30394E),
            textColor: ad.status == 'online'
                ? const Color(0xFF67D9B1)
                : ad.status == 'rejected'
                    ? const Color(0xFFFF7180)
                    : const Color(0xFFD0D5E3),
          ),
        ],
      );

  Widget _badge(String text, Color color, {Color textColor = Colors.white}) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(text, style: TextStyle(color: textColor, fontSize: 10)),
      );

  String _statusText(String status) => switch (status) {
        'online' => '上架中',
        'pending' => '待审核',
        'rejected' => '审核驳回',
        'offline' => '已下架',
        _ => '已结束',
      };
}
