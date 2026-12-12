import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../../services/auth_api.dart';
import '../../services/auth_manager.dart';
import '../../services/pay_api.dart';
import '../../shared/app_theme.dart';
import '../../shared/desktop_layout.dart';
import '../../shared/im_avatar.dart';
import '../../shared/settings_dialog.dart';
import 'chat_settings_page.dart';
import 'favorites_page.dart';
import 'my_qrcode_page.dart';
import 'notification_settings_page.dart';
import 'profile_page.dart';
import 'general/general_settings_page.dart';
import 'general/appearanceSettings/appearance_settings_page.dart';
import '../wallet/top_up_withdrawal_page.dart';
import '../c2c/c2c_page.dart';

class MePage extends StatefulWidget {
  const MePage({super.key});

  @override
  State<MePage> createState() => _MePageState();
}

class _MePageState extends State<MePage> {
  /// 用户资料变化订阅（头像/昵称/签名在资料页修改后即时刷新本页显示）。
  StreamSubscription<void>? _profileSub;

  @override
  void initState() {
    super.initState();
    // 进页刷新用户资料（昵称/头像）；缓存兜底，失败静默
    AuthApi.loadUserProfile()
        .then((_) {
          if (mounted) setState(() {});
        })
        .catchError((_) {});
    // 资料页改头像/昵称/签名等：changes 广播触发重建
    //（IndexedStack 常驻 tab，切回时不会自动 rebuild）
    _profileSub = AuthManager.instance.changes.listen((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _profileSub?.cancel();
    super.dispose();
  }

  /// 桌面三栏：设置类页面居中弹框展示（弹框内嵌套导航，子页面在弹框内切换，
  /// 类似 Telegram PC 设置面板）；手机/窄窗口保持整页 push。
  /// 返回「我的」后广播余额刷新（充值/提现/C2C 可能已改变余额）。
  static Future<void> _openSettings(BuildContext context, Widget page) async {
    if (isDesktopLayout(context)) {
      await showSettingsDialog(context, page: page);
    } else {
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    }
    balanceRefreshSignal.add(null);
  }

  static VoidCallback? _onItemTap(String title, BuildContext context) {
    switch (title) {
      case '个人资料':
        return () => _openSettings(context, const ProfilePage());
      case '外观设置':
        return () => _openSettings(context, const AppearanceSettingsPage());
      case '聊天设置':
        return () => _openSettings(context, const ChatSettingsPage());
      case '我的收藏':
        return () => _openSettings(context, const FavoritesPage());
      case '通知设置':
        return () => _openSettings(context, const NotificationSettingsPage());
      case '通用':
        return () => _openSettings(context, const GeneralSettingsPage());
      case '充值':
        return () => _openSettings(
          context,
          const TopUpAndWithdrawalPage(initialMode: TopUpWithdrawalMode.topUp),
        );
      case '提现':
        return () => _openSettings(
          context,
          const TopUpAndWithdrawalPage(
            initialMode: TopUpWithdrawalMode.withdrawal,
          ),
        );
      case 'C2C交易':
        return () => _openSettings(context, const C2cPage());
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final items = [
      (Icons.badge_outlined, '个人资料'),
      // (Icons.inventory_2_outlined, '我的收藏'),
      // (Icons.notifications_none, '通知设置'),
      // (Icons.chat_outlined, '聊天设置'),
      (Icons.palette_outlined, '外观设置'),
      (Icons.smart_toy_outlined, '通用'),
      (Icons.account_balance_wallet_outlined, '充值'),
      (Icons.currency_exchange_outlined, '提现'),
      (Icons.swap_horiz, 'C2C交易'),
    ];
    // 登录用户资料（磁盘缓存 + 进页刷新）；接口无昵称时兜底「我」
    final nickname = (AuthManager.instance.nickname ?? '').trim().isNotEmpty
        ? AuthManager.instance.nickname!.trim()
        : '我';
    final avatar = AuthManager.instance.avatar ?? '';
    return Column(
      children: [
        Container(
          height: 210,
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Color(0xFF6D747B), Color(0xFF34404C)],
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
            ),
          ),
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(28, 22, 18, 0),
              child: Stack(
                children: [
                  // 头像/昵称/二维码行：垂直居中于顶部区域
                  Center(
                    child: Row(
                      children: [
                        // 用户头像（网络头像 / 字母色卡兜底，圆形）
                        ImAvatar(
                          src: avatar,
                          name: nickname,
                          size: 74,
                          borderRadius: const BorderRadius.all(
                            Radius.circular(37),
                          ),
                        ),
                        const SizedBox(width: 18),
                        Expanded(
                          child: Text(
                            nickname,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 21,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        InkWell(
                          onTap: () =>
                              _openSettings(context, const MyQrcodePage()),
                          borderRadius: BorderRadius.circular(20),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.qr_code_2,
                                color: Colors.white,
                                size: 26,
                              ),
                              SizedBox(width: 10),
                              Icon(
                                Icons.chevron_right,
                                color: Colors.white,
                                size: 26,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  // USDT 钱包余额胶囊：悬浮右上角，点击进充值
                  Positioned(
                    top: 0,
                    right: 0,
                    child: _UsdtBalancePill(
                      onTap: () => _openSettings(
                        context,
                        const TopUpAndWithdrawalPage(
                          initialMode: TopUpWithdrawalMode.topUp,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        Expanded(
          child: Container(
            color: context.colors.bg,
            child: Material(
              clipBehavior: Clip.antiAlias,
              color: context.colors.card,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(22),
              ),
              child: ListView.builder(
                padding: const EdgeInsets.only(top: 8),
                itemCount: items.length,
                itemBuilder: (context, i) => ListTile(
                  onTap: _onItemTap(items[i].$2, context),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 0,
                  ),
                  iconColor: context.colors.text,
                  leading: Icon(items[i].$1, size: 24),
                  title: Text(
                    items[i].$2,
                    style: TextStyle(fontSize: 18, color: context.colors.text),
                  ),
                  trailing: Icon(
                    Icons.chevron_right,
                    size: 24,
                    color: context.colors.muted,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 顶部 USDT 余额胶囊：进页拉取 pay/wallet/balance，
/// 失败静默显示「--」；点击进入充值页。
class _UsdtBalancePill extends StatefulWidget {
  const _UsdtBalancePill({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_UsdtBalancePill> createState() => _UsdtBalancePillState();
}

class _UsdtBalancePillState extends State<_UsdtBalancePill> {
  WalletBalance? _balance;
  bool _failed = false;

  /// 余额刷新订阅：返回「我的」/ 切到「我的」tab / C2C 交易完成后重新拉取。
  StreamSubscription<void>? _refreshSub;

  @override
  void initState() {
    super.initState();
    _loadBalance();
    _refreshSub = balanceRefreshSignal.stream.listen((_) => _loadBalance());
  }

  @override
  void dispose() {
    _refreshSub?.cancel();
    super.dispose();
  }

  void _loadBalance() {
    PayApi.getBalance()
        .then((b) {
          if (mounted) setState(() => _balance = b);
        })
        .catchError((_) {
          if (mounted) setState(() => _failed = true);
        });
  }

  @override
  Widget build(BuildContext context) {
    final text = _balance != null
        ? formatWalletAmount(_balance!.balance)
        : (_failed ? '--' : '…');
    return GestureDetector(
      onTap: widget.onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: const Color(0x33FFFFFF),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SvgPicture.asset('assets/icon_usdt.svg', width: 14, height: 14),
            const SizedBox(width: 4),
            Text(
              text,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 2),
            const Text(
              'USDT',
              style: TextStyle(color: Colors.white70, fontSize: 9),
            ),
          ],
        ),
      ),
    );
  }
}
