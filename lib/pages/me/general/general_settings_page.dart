import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import '../../../services/auth_api.dart';
import '../../../services/auth_manager.dart';
import '../../../services/c2c_api.dart';
import '../../../services/im_websocket.dart';
import '../../../services/jpush_registration_upload.dart';
import '../../../services/version_service.dart';
import '../../../shared/app_colors.dart';
import '../../../shared/app_theme.dart';
import '../../../shared/group_avatar.dart';
import '../../logInAndSignUp/login_page.dart';
import 'security/account_security_page.dart';
import 'feedback_page.dart';
import 'about_page.dart';
import 'trade_password_page.dart';

class GeneralSettingsPage extends StatefulWidget {
  const GeneralSettingsPage({super.key});

  @override
  State<GeneralSettingsPage> createState() => _GeneralSettingsPageState();
}

class _GeneralSettingsPageState extends State<GeneralSettingsPage> {
  /// 当前缓存占用（临时目录文件总量），进页计算。
  String _cacheSize = '';

  /// 当前 App 版本号（检查更新 cell 右侧展示）。
  String _currentVersion = '';

  /// 交易密码是否已设置（pay/trade-password/status；失败按未设置展示）。
  bool _tradePasswordSet = false;
  bool _tradePasswordLoading = true;

  @override
  void initState() {
    super.initState();
    _refreshCacheSize();
    _refreshCurrentVersion();
    _refreshTradePasswordStatus();
  }

  /// 拉交易密码设置状态（行右侧展示「未设置/已设置」）。
  Future<void> _refreshTradePasswordStatus() async {
    bool set = false;
    try {
      set = await C2cApi.hasTradePassword();
    } catch (_) {
      set = false;
    }
    if (!mounted) return;
    setState(() {
      _tradePasswordSet = set;
      _tradePasswordLoading = false;
    });
  }

  /// 进入交易密码设置/修改页；保存成功后刷新行状态。
  Future<void> _openTradePasswordPage() async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => TradePasswordPage(isPasswordSet: _tradePasswordSet),
      ),
    );
    if (changed == true && mounted) {
      setState(() => _tradePasswordSet = true);
    }
  }

  /// 拉当前版本号（package_info_plus）。
  Future<void> _refreshCurrentVersion() async {
    final version = await VersionService.instance.getCurrentVersion();
    if (!mounted) return;
    setState(() => _currentVersion = version);
  }

  /// 手动检查更新（无更新 toast 提示；有更新弹更新框）。
  Future<void> _checkUpdate() async {
    await VersionService.instance.checkAndShow(context: context, manual: true);
  }

  /// 统计临时目录文件总大小（聊天图片/视频/录音/编辑器等临时产物）。
  Future<void> _refreshCacheSize() async {
    var bytes = 0;
    try {
      final dir = await getTemporaryDirectory();
      if (await dir.exists()) {
        await for (final e in dir.list(recursive: true, followLinks: false)) {
          if (e is File) {
            try {
              bytes += await e.length();
            } catch (_) {
              // 文件被占用/已删除，忽略
            }
          }
        }
      }
    } catch (_) {
      // 目录不可用按 0 处理
    }
    if (mounted) setState(() => _cacheSize = _formatBytes(bytes));
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0B';
    if (bytes < 1024) return '${bytes}B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)}KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)}MB';
  }

  /// 清理缓存：图片内存解码缓存 + 群头像成员表 + 临时目录文件。
  Future<void> _clearCache() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => _ClearCacheDialog(cacheSize: _cacheSize),
    );
    if (confirmed != true || !mounted) return;

    // 1. Flutter 图片内存解码缓存
    PaintingBinding.instance.imageCache.clear();
    // 2. 群头像九宫格成员表缓存（下次进入重新拉取）
    GroupAvatar.clearCache();
    // 3. 临时目录（聊天媒体/录音/编辑器等；正被占用的文件删除失败自动跳过）
    try {
      final dir = await getTemporaryDirectory();
      if (await dir.exists()) {
        await for (final e in dir.list(followLinks: false)) {
          try {
            if (e is File) {
              await e.delete();
            } else if (e is Directory) {
              await e.delete(recursive: true);
            }
          } catch (_) {
            // 单个文件占用中，跳过
          }
        }
      }
    } catch (_) {
      // 目录不可用忽略
    }
    await _refreshCacheSize();
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('清理完成')));
    }
  }

  Future<void> _showLogoutConfirm(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => _LogoutConfirmDialog(),
    );
    if (confirmed != true || !context.mounted) return;

    // 停用极光推送：消息处理开关在函数第一拍同步关闭（拦住延迟回调），
    // 其余原生清理（清角标/通知/别名/停止推送）异步进行——
    // iOS 上清角标等原生调用可能长时间不返回，await 会卡住登出跳转
    JPushRegistrationUpload.stopPushOnLogout();

    // 断开 IM 长连接（置 manualClosed 阻止自动重连）
    ImWebSocket.instance.disconnect();

    // 先调服务端登出（使当前 token 失效），无论成败都继续清理本地
    try {
      await AuthApi.logout();
    } catch (e) {
      // 服务端登出失败（如网络问题）也照常本地登出，不阻塞流程
      debugPrint('logout api error: $e');
    }

    // 清除本地登录态（token、用户信息），下次启动需重新登录
    await AuthManager.instance.clear();
    // 清空群头像成员表缓存（切换账号后九宫格不串号）
    GroupAvatar.clearCache();
    if (!context.mounted) return;
    // 清空整个导航栈并跳转登录页，避免用户返回到已登出的页面。
    // rootNavigator：本页可能嵌在设置弹框的内嵌导航里（桌面端），
    // 退出需要清掉根栈（含弹框路由）回到登录页；手机端整页模式行为不变。
    Navigator.of(context, rootNavigator: true).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginPage()),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: context.colors.bg,
        body: Column(
          children: [
            // 顶部导航栏
            Container(
              color: context.colors.surface,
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
                          onPressed: () => Navigator.of(context).pop(),
                          icon: Icon(Icons.chevron_left,
                              size: 34, color: context.colors.surfaceText),
                        ),
                      ),
                      Text(
                        '通用设置',
                        style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w500,
                            color: context.colors.surfaceText),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // 可滚动列表
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  _SettingGroup(
                    children: [
                      _SettingRow(
                        title: '账户安全',
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const AccountSecurityPage(),
                          ),
                        ),
                      ),
                      _SettingRow(
                        title: '交易密码',
                        // 右侧展示设置状态；加载中显示占位
                        trailing: _tradePasswordLoading
                            ? '—'
                            : (_tradePasswordSet ? '修改' : '未设置'),
                        onTap: _openTradePasswordPage,
                      ),
                    ],
                  ),
                  const _SectionLabel('其他设置'),
                  _SettingGroup(
                    children: [
                      _SettingRow(
                        title: '意见反馈',
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(
                              builder: (_) => const FeedbackPage()),
                        ),
                      ),
                      _SettingRow(
                        title: '关于我们',
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const AboutPage()),
                        ),
                      ),
                      _SettingRow(
                        title: '检查更新',
                        // 右侧显示当前版本号
                        trailing:
                            _currentVersion.isEmpty ? '—' : 'v$_currentVersion',
                        onTap: _checkUpdate,
                      ),
                      _SettingRow(
                        title: '清理缓存',
                        // 右侧显示当前占用，计算中显示占位
                        trailing: _cacheSize.isEmpty ? '—' : _cacheSize,
                        onTap: _clearCache,
                      ),
                      // const _SettingRow(
                      //     title: '网络错误线路优化', trailing: '线路 1'),
                    ],
                  ),
                  // Padding(
                  //   padding: const EdgeInsets.fromLTRB(28, 10, 28, 0),
                  //   child: Text(
                  //     '网络链接正常时出现报错可尝试点击此按钮优化线路',
                  //     style:
                  //         TextStyle(fontSize: 14, color: context.colors.muted),
                  //   ),
                  // ),
                ],
              ),
            ),

            // 固定在底部的退出登录按钮
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(26, 16, 26, 0),
                child: SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: FilledButton(
                    onPressed: () => _showLogoutConfirm(context),
                    style: FilledButton.styleFrom(
                      backgroundColor: context.colors.card,
                      foregroundColor: const Color(0xFFFF3B5C),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    child: const Text(
                      '退出登录',
                      style:
                          TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
}

/// 清理缓存确认弹框（与退出登录弹框同风格）。
class _ClearCacheDialog extends StatelessWidget {
  final String cacheSize;
  const _ClearCacheDialog({required this.cacheSize});

  @override
  Widget build(BuildContext context) => Dialog(
        backgroundColor: context.colors.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
        // 桌面宽窗口：限制弹框最大宽度（手机窗口本身窄于上限，样式不变）
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '提示',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: context.colors.text,
                ),
              ),
              const SizedBox(height: 24),
              Text(
                '确定要清理缓存吗？\n将删除 $cacheSize 的临时缓存文件（聊天图片、视频等预览需重新加载）',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 16, color: context.colors.muted),
              ),
              const SizedBox(height: 32),
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 46,
                      child: ElevatedButton(
                        onPressed: () => Navigator.of(context).pop(false),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: context.colors.bg,
                          foregroundColor: context.colors.text,
                          elevation: 0,
                          side: BorderSide(color: context.colors.divider),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(23),
                          ),
                        ),
                        child: Text(
                          '取消',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: context.colors.text,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: SizedBox(
                      height: 46,
                      child: ElevatedButton(
                        onPressed: () => Navigator.of(context).pop(true),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.lime,
                          foregroundColor: Colors.black,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(23),
                          ),
                        ),
                        child: const Text(
                          '清理',
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      );
}

/// 退出登录确认弹框。
class _LogoutConfirmDialog extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Dialog(
        backgroundColor: context.colors.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
        // 桌面宽窗口：限制弹框最大宽度（手机窗口本身窄于上限，样式不变）
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '提示',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: context.colors.text,
                ),
              ),
              const SizedBox(height: 24),
              Text(
                '是否退出登录',
                style: TextStyle(fontSize: 16, color: context.colors.muted),
              ),
              const SizedBox(height: 32),
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 46,
                      child: ElevatedButton(
                        onPressed: () => Navigator.of(context).pop(false),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: context.colors.bg,
                          foregroundColor: context.colors.text,
                          elevation: 0,
                          side: BorderSide(color: context.colors.divider),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(23),
                          ),
                        ),
                        child: Text(
                          '取消',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: context.colors.text,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: SizedBox(
                      height: 46,
                      child: ElevatedButton(
                        onPressed: () => Navigator.of(context).pop(true),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.lime,
                          foregroundColor: Colors.black,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(23),
                          ),
                        ),
                        child: const Text(
                          '确定',
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      );
}

class _SettingGroup extends StatelessWidget {
  final List<Widget> children;
  const _SettingGroup({required this.children});

  @override
  Widget build(BuildContext context) => Container(
        color: context.colors.card,
        child: Column(children: children),
      );
}

class _SectionLabel extends StatelessWidget {
  final String text;
  const _SectionLabel(this.text);

  @override
  Widget build(BuildContext context) => Container(
        height: 50,
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Text(
          text,
          style: TextStyle(fontSize: 19, color: context.colors.muted),
        ),
      );
}

class _SettingRow extends StatelessWidget {
  final String title;
  final String? trailing;
  final VoidCallback? onTap;
  const _SettingRow({required this.title, this.trailing, this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return InkWell(
      onTap: onTap,
      child: Container(
        height: 60,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: colors.divider)),
        ),
        child: Row(
          children: [
            Expanded(
                child: Text(title,
                    style: TextStyle(fontSize: 21, color: colors.text))),
            if (trailing != null)
              Text(
                trailing!,
                style: TextStyle(fontSize: 17, color: colors.muted),
              ),
            const SizedBox(width: 10),
            Icon(Icons.chevron_right, size: 28, color: colors.muted),
          ],
        ),
      ),
    );
  }
}
