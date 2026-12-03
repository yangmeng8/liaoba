import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_slidable/flutter_slidable.dart';

import '../../models/im_conversation.dart';
import '../../services/api_client.dart';
import '../../shared/app_colors.dart';
import '../../shared/app_theme.dart';
import '../../shared/desktop_layout.dart';
import '../../shared/group_avatar.dart';
import '../../shared/im_avatar.dart';
import '../../shared/settings_dialog.dart';
import '../../shared/widgets.dart';
import '../../stores/conversation_store.dart';
import '../../stores/presence_store.dart';
import '../chat/chat_page.dart';
import '../contacts/create_group_page.dart';
import '../contacts/friend_apply_page.dart';
import '../contacts/qr_scan_page.dart';

/// 消息 Tab：会话列表（客户端由消息流聚合，对应 H5 conversationStore）。
class MessagesPage extends StatefulWidget {
  /// 桌面三栏布局：会话点击回调（右栏打开聊天）。
  /// null 时走移动端整页 push。
  final ValueChanged<ImConversation>? onOpenConversation;

  /// 桌面三栏布局：打开群聊回调（右栏打开群聊；新建群聊成功也走这里）。
  /// null 时走移动端整页跳转聊天室。
  final ValueChanged<ImGroup>? onOpenGroupChat;

  /// 桌面三栏布局：右栏当前打开的会话 key（'type_targetId'），
  /// 中栏对应 item 高亮蓝色背景（Telegram 风格选中态）。null 无高亮。
  final String? activeConversationKey;

  const MessagesPage({
    super.key,
    this.onOpenConversation,
    this.onOpenGroupChat,
    this.activeConversationKey,
  });

  @override
  State<MessagesPage> createState() => _MessagesPageState();
}

class _MessagesPageState extends State<MessagesPage> {
  bool _loading = false;
  String? _error;

  /// 过滤条件：0=全部 1=特别关注 2=未读 3=群聊。
  int _filterIndex = 0;

  /// 搜索关键词（会话标题 + 最后一条消息内容）。
  String _keyword = '';

  /// 好友在线状态订阅（头像角标实时刷新）。
  StreamSubscription? _presenceSub;

  @override
  void initState() {
    super.initState();
    _load();
    // 好友上线/下线 → 刷新私聊会话头像角标
    _presenceSub = PresenceStore.instance.changes.listen((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _presenceSub?.cancel();
    super.dispose();
  }

  /// [refresh] true 时读位置走 list 全量快照（下拉刷新/失败重试用；
  /// 冷启动由 store 游标自动判定）。
  Future<void> _load({bool refresh = false}) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await ConversationStore.instance.load(refreshReads: refresh);
    } catch (e) {
      if (mounted) setState(() => _error = ApiClient.errorMessage(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// 加号下拉菜单（微信风格：浮层定位在按钮正下方，非底部弹层）。
  void _showPlusMenu(BuildContext anchorContext) {
    showHeaderMenu(
      anchorContext: anchorContext,
      items: const [
        HeaderMenuItem(icon: Icons.person_add_alt_1_outlined, label: '添加好友'),
        HeaderMenuItem(icon: Icons.groups_outlined, label: '创建群聊'),
        HeaderMenuItem(icon: Icons.qr_code_scanner, label: '扫一扫'),
      ],
      onSelect: (i) {
        if (i == 2) {
          // 扫一扫仍整页打开（桌面端为占位页）
          Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const QrScanPage()),
          );
          return;
        }
        showPanelPage(
          context,
          i == 0
              ? const FriendApplyPage()
              : CreateGroupPage(onCreated: widget.onOpenGroupChat),
        );
      },
    );
  }

  /// 按当前 chip + 搜索关键词过滤会话列表。
  List<ImConversation> get _filtered {
    final list = ConversationStore.instance.conversations;
    final byChip = switch (_filterIndex) {
      1 => list.where((c) => c.pinned).toList(),
      2 => list.where((c) => c.unreadCount > 0).toList(),
      3 => list.where((c) => c.type == ImConversationType.group).toList(),
      _ => list,
    };
    final kw = _keyword.trim().toLowerCase();
    if (kw.isEmpty) return byChip;
    return byChip
        .where((c) =>
            c.title.toLowerCase().contains(kw) ||
            c.lastMessageText.toLowerCase().contains(kw))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    // 桌面三栏：中栏小头部（搜索 + 添加），列表占满剩余高度
    if (isDesktopLayout(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildDesktopHeader(colors),
          Expanded(
            child: ListenableBuilder(
              listenable: ConversationStore.instance,
              builder: (context, _) => _buildBody(colors),
            ),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start, // 强制整列子项左对齐，避免默认 center 居中
      children: [
        AppHeader(
          title: '消息',
          showSearch: true,
          onSearchChanged: (kw) => setState(() => _keyword = kw),
          actions: [
            // IconButton(
            //   onPressed: () {},
            //   icon: const Icon(Icons.edit_outlined, size: 24),
            // ),
            Builder(
              builder: (btnCtx) => IconButton(
                onPressed: () => _showPlusMenu(btnCtx),
                icon: const Icon(Icons.add_circle_outline, size: 25),
              ),
            ),
          ],
        ),
        // 父级控制 FilterChips 的左边距（与 AppHeader 的 20 接近，但更靠左 2px）
        // Padding(
        //   padding: const EdgeInsets.only(left: 18),
        //   child: FilterChips(
        //     selectedIndex: _filterIndex,
        //     onChanged: (i) => setState(() => _filterIndex = i),
        //   ),
        // ),
        // 订阅 ConversationStore：WebSocket 推送触发的补拉完成后实时刷新列表
        Expanded(
          child: ListenableBuilder(
            listenable: ConversationStore.instance,
            builder: (context, _) => _buildBody(colors),
          ),
        ),
      ],
    );
  }

  /// 桌面中栏头部（微信 PC 风格）：紧凑搜索框 + 添加按钮。
  Widget _buildDesktopHeader(ThemeColors colors) {
    return Container(
      color: colors.card,
      padding: const EdgeInsets.fromLTRB(12, 10, 4, 8),
      child: Row(
        children: [
          Expanded(
            child: Container(
              height: 34,
              decoration: BoxDecoration(
                color: colors.bg,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  const SizedBox(width: 10),
                  Icon(Icons.search, size: 18, color: colors.muted),
                  const SizedBox(width: 6),
                  Expanded(
                    child: TextField(
                      onChanged: (kw) => setState(() => _keyword = kw),
                      decoration: InputDecoration(
                        isCollapsed: true,
                        border: InputBorder.none,
                        hintText: '搜索',
                        hintStyle:
                            TextStyle(fontSize: 14, color: colors.muted),
                      ),
                      style: TextStyle(fontSize: 14, color: colors.text),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Builder(
            builder: (btnCtx) => IconButton(
              onPressed: () => _showPlusMenu(btnCtx),
              icon: const Icon(Icons.add_circle_outline, size: 22),
              color: colors.text,
            ),
          ),
        ],
      ),
    );
  }

  /// 左滑删除会话。私聊弹双选项：仅我的设备（单向）/ 我和好友都删（双向
  /// doubleDelete=true，双方会话与聊天记录互不可见）；群聊/频道保持
  /// 单向删除（仅自己不显示）。
  Future<void> _deleteConversation(ImConversation c) async {
    // 私聊弹双选项，群聊/频道保持单一确认
    final String? choice = await showDialog<String>(
      context: context,
      builder: (ctx) => _DeleteConfirmDialog(
        isPrivate: c.type == ImConversationType.private,
        friendName: c.title,
      ),
    );
    if (choice == null || choice == 'cancel' || !mounted) return;
    try {
      await ConversationStore.instance.deleteConversation(
        c.type,
        c.targetId,
        doubleDelete: choice == 'double',
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('删除失败：${ApiClient.errorMessage(e)}')),
      );
    }
  }

  Widget _buildBody(ThemeColors colors) {
    if (_loading && ConversationStore.instance.conversations.isEmpty) {
      return const Center(child: CircularProgressIndicator(color: AppColors.lime));
    }
    if (_error != null) {
      return _ErrorRetry(
        message: _error!,
        colors: colors,
        onRetry: () => _load(refresh: true),
      );
    }
    final list = _filtered;
    if (list.isEmpty) {
      // 搜索态与默认态区分空态文案
      return EmptyState(label: _keyword.trim().isEmpty ? '暂无任何消息' : '没有匹配的会话');
    }
    return RefreshIndicator(
      color: AppColors.lime,
      onRefresh: () => _load(refresh: true),
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.zero, // 去掉 ListView 自动加的 MediaQuery 顶部安全区空白
        itemCount: list.length,
        separatorBuilder: (_, _) =>
            Divider(height: 1, indent: 84, endIndent: 16, color: colors.divider),
        itemBuilder: (context, i) => Slidable(
          key: ValueKey('conv_${list[i].type.value}_${list[i].targetId}'),
          // 仅左侧滑动（微信风格：右滑无操作）
          endActionPane: ActionPane(
            motion: const BehindMotion(),
            extentRatio: 0.24,
            children: [
              SlidableAction(
                onPressed: (ctx) => _deleteConversation(list[i]),
                backgroundColor: const Color(0xFFFA5151),
                foregroundColor: Colors.white,
                icon: Icons.delete_outline,
                label: '删除',
              ),
            ],
          ),
          child: _ConversationTile(
            conversation: list[i],
            onTap: widget.onOpenConversation,
            active: widget.activeConversationKey ==
                '${list[i].type.value}_${list[i].targetId}',
          ),
        ),
      ),
    );
  }
}

/// 删除会话确认弹框（与退出登录弹框同风格）。
/// 删除确认弹框。
/// - 私聊：双选项（仅我的设备 / 为我和好友删除-双向）
/// - 群聊/频道：单选项确认（单向删除）
/// pop 返回：null=取消；'single'=单向；'double'=双向
class _DeleteConfirmDialog extends StatelessWidget {
  final bool isPrivate;
  final String friendName;

  const _DeleteConfirmDialog({
    this.isPrivate = false,
    this.friendName = '',
  });

  Widget _button(
    BuildContext context, {
    required String label,
    required String value,
    bool danger = false,
  }) =>
      SizedBox(
        width: double.infinity,
        height: 46,
        child: ElevatedButton(
          onPressed: () => Navigator.of(context).pop(value),
          style: ElevatedButton.styleFrom(
            backgroundColor: danger ? null : context.colors.bg,
            foregroundColor:
                danger ? const Color(0xFFFA5151) : context.colors.text,
            elevation: 0,
            side: danger ? null : BorderSide(color: context.colors.divider),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(23),
            ),
          ),
          child: Text(
            label,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => Dialog(
        backgroundColor: context.colors.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                isPrivate ? '删除会话' : '提示',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: context.colors.text,
                ),
              ),
              const SizedBox(height: 24),
              Text(
                isPrivate
                    ? '删除后，聊天记录将不可恢复'
                    : '删除后该会话仅从你的消息列表移除，对方不受影响',
                style: TextStyle(fontSize: 16, color: context.colors.muted),
              ),
              const SizedBox(height: 32),
              if (isPrivate) ...[
                // 双向删除（高危红字）：双方会话与聊天记录互不可见
                _button(context,
                    label: '为我和 $friendName 删除',
                    value: 'double',
                    danger: true),
                const SizedBox(height: 12),
                _button(context,
                    label: '仅在我的设备中删除', value: 'single'),
                const SizedBox(height: 12),
                _button(context, label: '取消', value: 'cancel'),
              ] else ...[
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 46,
                        child: ElevatedButton(
                          onPressed: () => Navigator.of(context).pop(),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: context.colors.bg,
                            foregroundColor: context.colors.text,
                            elevation: 0,
                            side: BorderSide(color: context.colors.divider),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(23),
                            ),
                          ),
                          child: const Text(
                            '取消',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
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
                          onPressed: () =>
                              Navigator.of(context).pop('single'),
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
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      );
}

/// 会话条目：头像 + 名称 + 最后一条消息 + 时间 + 未读角标。
class _ConversationTile extends StatelessWidget {
  final ImConversation conversation;

  /// 桌面三栏：点击回调（右栏打开聊天）；null 走移动端整页 push。
  final ValueChanged<ImConversation>? onTap;

  /// 桌面三栏：本条目是否为右栏当前打开的会话（Telegram 风格蓝色选中态）。
  final bool active;

  const _ConversationTile({
    required this.conversation,
    this.onTap,
    this.active = false,
  });

  /// 时间展示：今天 HH:mm；今年 MM-dd；更早 yyyy-MM-dd。
  String _formatTime(DateTime? time) {
    if (time == null) return '';
    final now = DateTime.now();
    final local = time.toLocal();
    if (local.year == now.year && local.month == now.month && local.day == now.day) {
      return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
    }
    if (local.year == now.year) {
      return '${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';
    }
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final unread = conversation.unreadCount;
    // 选中态（右栏正在打开的会话）：Telegram 风格蓝色填充 + 白字
    final activeBg = active;
    final titleColor = activeBg ? Colors.white : colors.text;
    final subColor = activeBg ? Colors.white70 : colors.muted;
    return InkWell(
      onTap: () {
        // 桌面三栏：回调右栏打开；移动端整页 push
        if (onTap != null) {
          onTap!(conversation);
          return;
        }
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => ChatPage(
              type: conversation.type,
              targetId: conversation.targetId,
              title: conversation.title,
              avatar: conversation.avatar,
            ),
          ),
        );
      },
      child: Container(
        color: activeBg ? const Color(0xFF3390F0) : colors.bg,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            _Avatar(conversation: conversation),
            const SizedBox(width: 12),
            // 名称 + 摘要
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      // 置顶标记
                      if (conversation.pinned) ...[
                        Icon(Icons.push_pin,
                            size: 14, color: activeBg ? Colors.white : colors.muted),
                        const SizedBox(width: 4),
                      ],
                      Expanded(
                        child: Text(
                          conversation.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                            color: titleColor,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _formatTime(conversation.lastMessageTime),
                        style: TextStyle(fontSize: 12, color: subColor),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          conversation.lastMessageText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 14, color: subColor),
                        ),
                      ),
                      const SizedBox(width: 8),
                      _UnreadBadge(
                        count: unread,
                        silent: conversation.silent,
                        mutedColor: activeBg ? Colors.white54 : colors.muted,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 头像渲染分流（对应 H5 conversation-item）：
/// - 群聊 → GroupAvatar（自定义头像单图 / 前 9 有效成员九宫格 / 群名首字兜底）
/// - 私聊/频道 → ImAvatar（有图显图，无图名字首字 + hash 色卡）
class _Avatar extends StatelessWidget {
  final ImConversation conversation;

  const _Avatar({required this.conversation});

  @override
  Widget build(BuildContext context) {
    if (conversation.type == ImConversationType.group) {
      return GroupAvatar(
        groupId: conversation.targetId,
        src: conversation.avatar,
        name: conversation.title,
        size: 56,
      );
    }
    return ImAvatar(
      src: conversation.avatar,
      name: conversation.title,
      size: 56,
      borderRadius: BorderRadius.circular(12),
      // 私聊：好友在线绿点 / 离线灰点（频道不显示）
      online: conversation.type == ImConversationType.private
          ? PresenceStore.instance.isOnline(conversation.targetId)
          : null,
    );
  }
}

/// 未读角标（对齐 H5）：免打扰红点模式（不显数字）；普通红底数字；99+ 封顶。
class _UnreadBadge extends StatelessWidget {
  final int count;
  final bool silent;
  final Color mutedColor;

  const _UnreadBadge({
    required this.count,
    required this.silent,
    required this.mutedColor,
  });

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    if (silent) {
      return Container(
        width: 8,
        height: 8,
        decoration: const BoxDecoration(
          color: Color(0xFFFA5151),
          shape: BoxShape.circle,
        ),
      );
    }
    return Container(
      constraints: const BoxConstraints(minWidth: 20),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: const Color(0xFFFA5151),
        borderRadius: BorderRadius.circular(10),
      ),
      alignment: Alignment.center,
      child: Text(
        count > 99 ? '99+' : '$count',
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: Colors.white,
        ),
      ),
    );
  }
}

/// 加载失败重试。
class _ErrorRetry extends StatelessWidget {
  final String message;
  final ThemeColors colors;
  final VoidCallback onRetry;

  const _ErrorRetry({
    required this.message,
    required this.colors,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.wifi_off_outlined, size: 48, color: colors.muted),
            const SizedBox(height: 16),
            Text(message,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, color: colors.muted)),
            const SizedBox(height: 20),
            ElevatedButton(
              onPressed: onRetry,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.lime,
                foregroundColor: Colors.black,
                elevation: 0,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20)),
              ),
              child: const Text('重试'),
            ),
          ],
        ),
      ),
    );
  }
}

/// 过滤 chips：全部 / 特别关注 / 未读 / 群聊 / +。
class FilterChips extends StatelessWidget {
  final int selectedIndex;

  /// 点击切换回调（'+' 传 -1，不参与选中态）。
  final ValueChanged<int> onChanged;

  const FilterChips({super.key, required this.selectedIndex, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final labels = ['全部', '特别关注', '未读', '群聊', '+'];
    return Container(
      color: colors.bg,
      // left=0：左边距已由父级 Padding(left:18) 接管；右 14 与 AppHeader 右侧一致
      padding: const EdgeInsets.fromLTRB(0, 10, 14, 10),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (var i = 0; i < labels.length; i++)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: GestureDetector(
                  onTap: () => onChanged(i == 4 ? -1 : i),
                  child: Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: i == 4 ? 18 : 12,
                      vertical: 6, // 统一高度，避免 + 号高出其他 chip
                    ),
                    decoration: BoxDecoration(
                      color: i == selectedIndex ? AppColors.lime : colors.divider,
                      borderRadius: BorderRadius.circular(30),
                    ),
                    child: Text(
                      labels[i],
                      style: TextStyle(
                        fontSize: i == 4 ? 15 : 13, // + 号字号稍收，与其他 chip 视觉高度一致
                        fontWeight: selectedIndex == i ? FontWeight.w700 : FontWeight.w500,
                        color: i == selectedIndex ? Colors.black : colors.muted,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
