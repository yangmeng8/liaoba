import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image/image.dart' as img;
import 'package:image_gallery_saver/image_gallery_saver.dart';
import 'package:image_picker/image_picker.dart';
import 'package:just_audio/just_audio.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:photo_view/photo_view.dart';
import 'package:video_compress/video_compress.dart';
import 'package:video_player/video_player.dart';
import 'package:video_thumbnail/video_thumbnail.dart';

import '../../models/chat_message.dart';
import '../../models/im_conversation.dart';
import '../../models/im_face.dart';
import '../../models/im_message.dart';
import '../../models/im_ws_frame.dart';
import '../../models/redpack_models.dart';
import '../../rtc/rtc_controller.dart';
import '../../stores/chat_background_store.dart';
import '../../stores/presence_store.dart';
import '../../services/api_client.dart';
import '../../services/auth_api.dart';
import '../../services/auth_manager.dart';
import '../../services/chat_history_cleaner.dart';
import '../../services/chat_push_service.dart';
import '../../services/im_api.dart';
import '../../services/im_websocket.dart';
import '../../services/desktop_notify_service.dart';
import '../../services/rtc_call_marks.dart';
import '../../shared/app_colors.dart';
import '../../shared/app_theme.dart';
import '../../shared/chat_background.dart';
import '../../shared/desktop_layout.dart';
import '../../shared/image_edit_utils.dart';
import '../../shared/im_avatar.dart';
import '../../shared/json_utils.dart';
import '../../shared/settings_dialog.dart';
import '../../stores/conversation_store.dart';
import 'face_picker_sheet.dart';
import 'group_settings_page.dart';
import 'hold_to_talk_button.dart';
import 'image_preview_with_edit_page.dart';
import '../contacts/user_profile_page.dart';
import 'material_detail_page.dart';
import '../redpack/chat_business_cards.dart';
import '../redpack/red_envelope_page.dart';
import '../redpack/transfer_page.dart';

/// 聊天页（对应 H5 MessagePanel）：
/// - 首屏 maxId=null 拉最新一页；reverse ListView 向上滚动 maxId 游标翻页
/// - 发送：clientMessageId 幂等 + 占位气泡乐观更新（sending→sent/failed 可重试）
/// - 实时：WebSocket 通知匹配当前会话 → 防抖刷新最新页合并（撤回/回执/新消息统一覆盖）
/// - 已读：仅当最新 id 超过已上报位置才调接口（去重标记）
class ChatPage extends StatefulWidget {
  final ImConversationType type;

  /// 私聊对方 userId / 群 groupId / 频道 channelId。
  final int targetId;
  final String title;
  final String avatar;

  /// 桌面三栏布局内嵌模式：嵌入右栏展示时隐藏返回按钮
  /// （无外层路由可 pop），其余行为不变。
  final bool embedded;

  /// 桌面三栏布局：用户资料弹框内「发消息」回调（关闭弹框并切右栏私聊）。
  /// null 时资料页「发消息」走默认整页 push。
  final void Function(int userId, String name, String avatar)?
  onOpenPrivateChat;

  const ChatPage({
    super.key,
    required this.type,
    required this.targetId,
    required this.title,
    this.avatar = '',
    this.embedded = false,
    this.onOpenPrivateChat,
  });

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> with WidgetsBindingObserver {
  static const int _pageSize = 20;
  static const Duration _wsRefreshDebounce = Duration(milliseconds: 300);

  /// 窗口是否前台可见：后台（最小化/失焦）收到的新消息不标已读。
  bool _lifecycleResumed = true;

  /// 媒体文件大小上限（16MB，与 H5 MESSAGE_MEDIA_MAX_BYTES 一致）。
  static const int _mediaMaxBytes = 16 * 1024 * 1024;

  /// 服务器 nginx client_max_body_size 实测约 10MB（9MB 通过 / 10MB 413），
  /// 客户端按 9MB 拦截留余量（multipart 还有少量协议开销）。
  static const int _serverMaxBytes = 9 * 1024 * 1024;

  /// 危险文件扩展名黑名单（对齐 H5 DANGEROUS_FILE_EXTENSIONS）。
  static const Set<String> _dangerousExtensions = {
    'exe',
    'bat',
    'cmd',
    'com',
    'cpl',
    'dll',
    'inf',
    'ins',
    'inx',
    'isu',
    'job',
    'js',
    'jse',
    'jar',
    'lnk',
    'msi',
    'msp',
    'mst',
    'paf',
    'pif',
    'ps1',
    'reg',
    'rgs',
    'scr',
    'sct',
    'shb',
    'shs',
    'sh',
    'vb',
    'vbe',
    'vbs',
    'ws',
    'wsc',
    'wsf',
    'wsh',
    'html',
    'htm',
  };

  /// index 0 = 最新（配合 reverse ListView：index 0 渲染在底部）。
  List<ChatMessage> _messages = [];
  bool _loading = false;
  bool _loadingMore = false;
  bool _noMore = false;
  bool _sending = false;
  String? _error;

  /// 已读上报去重标记：最新 id 只有超过该位置才重复上报。
  int _lastReportedReadId = 0;

  /// 对方已读位置（私聊「已读/未读」小字）。
  int _peerMaxReadId = 0;

  /// 输入模式：false=键盘（文本框），true=语音（按住说话）。
  bool _voiceMode = false;

  /// 回复/引用目标（输入框上方预览；发送时注入 content.quote，发送成功清除）。
  ChatMessage? _replyTarget;

  /// 多选模式：消息行点击切换选中，输入栏替换为批量操作栏。
  bool _selectionMode = false;
  final Set<String> _selectedKeys = {};

  /// 群聊回执消息开关（发送时带 receipt，加号面板可切换）。

  /// 表情面板展开状态（展开在输入栏下方，输入框保持可见）。
  bool _facePanelOpen = false;

  /// 更多（+）面板展开状态：与表情面板、键盘三者互斥。
  bool _morePanelOpen = false;

  /// 语音播放器（会话内单实例，单条播放）。
  final AudioPlayer _audioPlayer = AudioPlayer();
  String? _playingVoiceKey;
  String? _loadingVoiceKey; // 语音下载/加载中的消息（气泡显示转圈）

  /// 语音本地缓存：远程 url → 本地文件路径（.webm 等需下载重命名的场景）。
  /// 语音气泡渲染时后台预热，点击时命中缓存即秒播。
  final Map<String, String> _voiceLocalCache = {};
  final Map<String, Future<String>> _voiceResolving = {}; // 并发下载去重
  HttpClient? _voiceDlClient; // 复用连接池：同域名 TLS 握手只做一次

  /// 文件消息下载进度：消息 key → 0~1（卡片内实时进度条）。
  final Map<String, double> _fileDownloadProgress = {};

  /// 频道消息全量缓存（频道无 list 接口，读 pull 结果内存分页）。
  List<ChatMessage>? _channelAll;

  /// 设置页返回后的标题覆盖（群名/备注可能已被修改）。
  String? _titleOverride;

  /// 本地清空记录时间点（null=未清空）：拉取消息过滤掉该时间点之前的。
  DateTime? _clearedCutoff;
  StreamSubscription? _clearSub;

  /// 好友索引：friendUserId → ImFriend（群聊消息发送者头像/昵称解析用）。
  /// 拉取失败时静默降级为字母色卡兜底。
  final Map<int, ImFriend> _friends = {};

  /// 群成员索引：userId → ImGroupMember（群聊发送者头像/昵称解析，
  /// 优先于好友表，对齐 H5 getSenderAvatar 的降级顺序）。
  final Map<int, ImGroupMember> _groupMembers = {};

  final _scrollCtrl = ScrollController();
  final _inputCtrl = TextEditingController();
  final _inputFocus = FocusNode();
  StreamSubscription? _wsSub;
  Timer? _wsRefreshTimer;

  /// 好友在线状态订阅（私聊顶栏「在线/离线」实时刷新）。
  StreamSubscription? _presenceSub;

  bool get _isPrivate => widget.type == ImConversationType.private;
  bool get _isGroup => widget.type == ImConversationType.group;
  bool get _isChannel => widget.type == ImConversationType.channel;

  /// 手机端（iOS/Android）：回车键=换行、键盘不收起；桌面端回车=发送。
  /// 按物理平台判定（手机横屏宽度可能超桌面断点，不能按布局宽度）。
  static final bool _isMobilePlatform = !Platform.isMacOS && !Platform.isWindows;

  @override
  void initState() {
    super.initState();
    // 生命周期跟踪：窗口最小化/失焦时收到的消息不标已读（保持未读数，
    // 任务栏角标/系统通知依赖它）；回前台再补报已读（对齐 Telegram）
    WidgetsBinding.instance.addObserver(this);
    // 推送抑制：标记当前会话可见，聊天中收到新消息不弹横幅/通知
    ChatPushService.instance.markConversationVisible(
      targetId: widget.targetId.toString(),
    );
    // 恢复用户选中的聊天背景（外观设置-选择背景图；幂等）
    ChatBackgroundStore.instance.load();
    _scrollCtrl.addListener(_onScroll);
    // 点输入框弹键盘时自动收起表情面板和更多面板（否则键盘+面板同屏会溢出）
    _inputFocus.addListener(() {
      if (_inputFocus.hasFocus && (_facePanelOpen || _morePanelOpen)) {
        setState(() {
          _facePanelOpen = false;
          _morePanelOpen = false;
        });
      }
    });
    _wsSub = ImWebSocket.instance.notificationStream.listen((n) {
      if (!_matchesCurrentConversation(n)) return;
      // 阅后即焚销毁（2203）：被销毁消息服务端已删，增量合并只加不删，
      // 需按 payload.messageId 精确从本地列表移除
      if (n.contentType == ChatMsgType.burnDeleted) {
        final burnedId = asInt(n.payload['messageId']);
        final had = _messages.any((m) => m.id == burnedId);
        if (had && mounted) {
          setState(() => _messages.removeWhere((m) => m.id == burnedId));
        }
      }
      // 阅后即焚设置（2204）：服务端可能不落库，本地直接插入居中提示
      if (n.contentType == ChatMsgType.burnSettingChanged) {
        _insertBurnSettingNotice(n.payload);
      }
      // 私聊消息删除（payload.status=3）：单删仅删除者收到、双删双方收到，
      // 服务端已标记删除，按 payload.id 精确移除本地消息
      if (n.conversationType == 1 && asInt(n.payload['status']) == 3) {
        final deletedId = asInt(n.payload['id']);
        final had = _messages.any((m) => m.id == deletedId);
        if (had && mounted) {
          setState(() => _messages.removeWhere((m) => m.id == deletedId));
        }
      }
      // 群消息批量删除（2206）：按 messageIds 精确移除本地消息，
      // 随后防抖刷新补齐剩余变化
      if (n.contentType == ImSystemMessageType.groupMsgDelete) {
        final ids =
            (n.payload['messageIds'] as List?)
                ?.map((e) => asInt(e))
                .where((id) => id > 0)
                .toSet() ??
            const <int>{};
        final had = _messages.any((m) => m.id != null && ids.contains(m.id));
        if (had && mounted) {
          setState(
            () => _messages.removeWhere(
              (m) => m.id != null && ids.contains(m.id),
            ),
          );
        }
      }
      // 防抖合并：短时间多条通知只刷新一次
      _wsRefreshTimer?.cancel();
      _wsRefreshTimer = Timer(_wsRefreshDebounce, _refreshLatest);
    });
    // 私聊：好友在线状态变化 → 顶栏「在线/离线」实时刷新
    if (_isPrivate) {
      _presenceSub = PresenceStore.instance.changes.listen((_) {
        if (mounted) setState(() {});
      });
    }
    // 群聊/频道：拉好友表建发送者头像/昵称索引（私聊直接用会话传入的头像）
    if (!_isPrivate) _loadFriends();
    // 群聊：拉群成员表（头像解析优先于好友表，对齐 H5 降级顺序）
    if (_isGroup) _loadGroupMembers();
    // 自己的头像/昵称（登录用户资料，null=尚未拉取过）
    _loadSelfProfile();
    // 本地清空记录时间点：过滤历史消息 + 群设置页里清空时即时生效
    ChatHistoryCleaner.cutoffOf(widget.type, widget.targetId).then((c) {
      if (mounted && c != null) setState(() => _clearedCutoff = c);
    });
    _clearSub = ChatHistoryCleaner.clearedStream.listen((key) {
      if (key != '${widget.type.value}_${widget.targetId}') return;
      if (!mounted) return;
      setState(() {
        _clearedCutoff = DateTime.now();
        _messages = [];
        _noMore = true; // 清空后不再向上翻页（旧消息已按时间点挡掉）
      });
    });
    _loadFirstPage();
  }

  /// 拉取好友列表建索引（对齐 H5 getSenderAvatar 降级链的「好友表」层）。
  Future<void> _loadFriends() async {
    try {
      final friends = await ImApi.getFriendList();
      if (!mounted) return;
      setState(() {
        for (final f in friends) {
          _friends[f.friendUserId] = f;
        }
      });
    } catch (_) {
      // 静默：降级为字母色卡兜底
    }
  }

  /// 拉取群成员表建索引（降级链的「群成员表」层，优先于好友表）。
  Future<void> _loadGroupMembers() async {
    try {
      final members = await ImApi.getGroupMemberList(groupId: widget.targetId);
      if (!mounted) return;
      setState(() {
        for (final m in members) {
          _groupMembers[m.userId] = m;
        }
      });
    } catch (_) {
      // 静默：降级为好友表 / 字母色卡
    }
  }

  /// 拉取登录用户资料（自己的头像/昵称，来自权限信息接口）。
  Future<void> _loadSelfProfile() async {
    if (AuthManager.instance.avatar != null) return; // 已缓存
    try {
      await AuthApi.loadUserProfile();
      if (mounted) setState(() {}); // 头像从色卡刷新为真实头像
    } catch (_) {
      // 静默：保持色卡兜底
    }
  }

  /// 发送人头像 URL（对齐 H5 senderAvatar 解析链）：
  /// 自己 → 权限信息接口缓存的头像；私聊 → 会话聚合传入的对方头像；
  /// 群聊 → 群成员表 → 好友表 → 空串（色卡兜底）。
  String _avatarUrlFor(ChatMessage m) {
    if (m.isSelf) return AuthManager.instance.avatar ?? '';
    if (_isPrivate) return widget.avatar;
    return _groupMembers[m.senderId]?.avatar ??
        _friends[m.senderId]?.avatar ??
        '';
  }

  /// 发送人名字（色卡取字/配色的稳定 key，用真实昵称而非备注）：
  /// 自己 → 登录用户昵称；私聊 → 会话标题；
  /// 群聊 → 群成员昵称 → 好友昵称 → '用户{senderId}'。
  String _avatarNameFor(ChatMessage m) {
    if (m.isSelf) {
      final n = AuthManager.instance.nickname;
      return (n != null && n.isNotEmpty) ? n : '我';
    }
    if (_isPrivate) return widget.title;
    final gm = _groupMembers[m.senderId];
    if (gm != null && gm.nickname.isNotEmpty) return gm.nickname;
    final f = _friends[m.senderId];
    if (f != null && f.nickname.isNotEmpty) return f.nickname;
    return '用户${m.senderId}';
  }

  /// 系统提示人名解析（对齐 H5 getSenderDisplayName：
  /// 好友备注 > 群昵称 > 自己昵称 > '用户N'；渲染时实时查缓存）。
  String _resolveUserName(int userId) {
    final f = _friends[userId];
    if (f != null && f.shownName.isNotEmpty) return f.shownName;
    final gm = _groupMembers[userId];
    if (gm != null && gm.nickname.isNotEmpty) return gm.nickname;
    if (userId == (AuthManager.instance.userId ?? 0)) {
      final n = AuthManager.instance.nickname;
      if (n != null && n.isNotEmpty) return n;
    }
    // 私聊只有双方：非自己即对端，用会话标题（好友备注优先，同顶栏显示）
    if (_isPrivate && userId == widget.targetId && widget.title.isNotEmpty) {
      return widget.title;
    }
    return '用户$userId';
  }

  /// 打开用户资料页（对齐 H5 handleAvatarClick）：
  /// 头像 / 系统提示 @人名共用；@所有人(-1) 与系统(0)拦截；
  /// 群聊入口带 source=2+群名（好友申请来源上下文），私聊入口 source=1。
  void _openUserProfile(int userId) {
    if (userId <= 0) return; // @所有人 / 频道广播 / 系统消息
    _openProfilePage(
      userId,
      addSource: _isGroup ? 2 : 1,
      sourceExtra: _isGroup ? widget.title : '',
    );
  }

  /// 用户资料打开方式：桌面端居中弹框小窗口，移动端整页 push。
  /// 桌面弹框内点「发消息」→ 关闭弹框并切右栏私聊。
  void _openProfilePage(
    int userId, {
    int addSource = 1,
    String sourceExtra = '',
  }) {
    final openPrivateChat = widget.onOpenPrivateChat;
    final useDialog = isDesktopLayout(context);
    showPanelPage(
      context,
      UserProfilePage(
        userId: userId,
        addSource: addSource,
        sourceExtra: sourceExtra,
        onSendMessage: (useDialog && openPrivateChat != null)
            ? (id, name, avatar) {
                // 弹框挂在根 Navigator 上，pop 即关闭弹框
                Navigator.of(context).pop();
                openPrivateChat(id, name, avatar);
              }
            : null,
      ),
    );
  }

  /// 右上角三个点 → 会话设置（对齐 H5 openSetting）：
  /// 私聊 → 好友资料页（三态复用页）；群聊 → 群设置页；频道无入口。
  /// 返回后同步：群名/备注可能已改（标题刷新 + 成员重拉）、本地记录可能已清空。
  Future<void> _openSettings() async {
    if (_isPrivate) {
      _openProfilePage(widget.targetId);
    } else if (_isGroup) {
      // 群设置：桌面端居中弹框小窗口，移动端整页
      await showPanelPage(context, GroupSettingsPage(groupId: widget.targetId));
    } else {
      return;
    }
    if (!mounted) return;
    if (_isGroup) {
      _loadGroupMembers(); // 角色/昵称可能变化（被降权、改组内昵称等）
      _syncGroupTitle();
    }
  }

  /// 群设置页返回后同步标题（群名/我的群备注可能已被修改）。
  Future<void> _syncGroupTitle() async {
    try {
      final group = await ImApi.getGroup(id: widget.targetId);
      if (!mounted) return;
      final name = group.shownName;
      if (name.isNotEmpty && name != (_titleOverride ?? widget.title)) {
        setState(() => _titleOverride = name);
      }
    } catch (_) {
      // 静默：标题保持原值
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    // 离开聊天页：解除推送抑制（仅当离开的正是当前标记的会话）
    ChatPushService.instance.markConversationHidden(
      targetId: widget.targetId.toString(),
    );
    _wsSub?.cancel();
    _clearSub?.cancel();
    _presenceSub?.cancel();
    _wsRefreshTimer?.cancel();
    _scrollCtrl.dispose();
    _inputCtrl.dispose();
    _inputFocus.dispose();
    _audioPlayer.dispose();
    _voiceDlClient?.close(force: true);
    // 已读上报后让会话列表未读数归零（静默，失败忽略）
    if (_lastReportedReadId > 0) {
      ConversationStore.instance.load().catchError((Object _) {});
    }
    super.dispose();
  }

  /// reverse 列表：offset 0=底部，maxScrollExtent=顶部（最旧）。
  /// 接近顶部触发历史翻页；接近底部触发已读上报（回到底部场景）。
  void _onScroll() {
    if (!_scrollCtrl.hasClients) return;
    final pos = _scrollCtrl.position;
    if (pos.maxScrollExtent - pos.pixels < 200) {
      _loadOlder();
    }
    if (pos.pixels < 80) {
      _maybeMarkRead();
    }
  }

  // ==================== 数据加载 ====================

  Future<void> _loadFirstPage() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await _query(maxId: null);
      if (!mounted) return;
      setState(() => _messages = result.visible);
      if (result.rawCount < _pageSize) _noMore = true;
      _maybeMarkRead();
      if (_isPrivate) _loadPeerRead();
    } catch (e) {
      if (mounted) {
        setState(() => _error = ApiClient.errorMessage(e));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// 按会话类型分流查询（对应 H5 queryMessages）。
  /// 返回过滤 RECALL(2101) 信号后的消息（原消息 status 已改为撤回态，
  /// 由原消息自身渲染「撤回了一条消息」提示）——注意「是否有更多」的
  /// 判定必须用过滤前的原始条数，否则撤回多的会话会误判翻完了。
  /// 另外过滤本地清空时间点之前的消息（对齐 H5 clearConversationMessages）。
  Future<({List<ChatMessage> visible, int rawCount})> _query({
    int? maxId,
  }) async {
    List<ChatMessage> raw;
    if (_isPrivate) {
      raw =
          (await ImApi.getPrivateMessageList(
                receiverId: widget.targetId,
                limit: _pageSize,
                maxId: maxId,
              ))
              .where((m) => !m.isDeleted) // status=3 已删除不展示
              .map(ChatMessage.fromPrivate)
              .toList();
    } else if (_isGroup) {
      raw = (await ImApi.getGroupMessageList(
        groupId: widget.targetId,
        limit: _pageSize,
        maxId: maxId,
      )).map(ChatMessage.fromGroup).toList();
    } else {
      // 频道：无服务端 list 接口，读 pull 全量缓存后内存分页
      final all = await _ensureChannelAll();
      raw =
          (maxId == null ? all : all.where((m) => (m.id ?? 0) < maxId).toList())
              .take(_pageSize)
              .toList();
    }
    final cutoff = _clearedCutoff;
    final visible = raw.where((m) {
      if (m.type == ChatMsgType.recallSignal) return false;
      final t = m.sendTime;
      if (cutoff != null && t != null && !t.isAfter(cutoff)) return false;
      return true;
    }).toList();
    return (visible: visible, rawCount: raw.length);
  }

  /// 频道消息全量缓存：循环 pull 拉全（上限 10 页，测试环境频道消息量少）。
  Future<List<ChatMessage>> _ensureChannelAll() async {
    if (_channelAll != null) return _channelAll!;
    final result = <ChatMessage>[];
    var minId = 0;
    for (var i = 0; i < 10; i++) {
      final page = await ImApi.pullChannelMessages(minId: minId, size: 100);
      if (page.isEmpty) break;
      result.addAll(page.map(ChatMessage.fromChannel));
      if (page.length < 100) break;
      minId = page.map((m) => m.id).reduce((a, b) => a < b ? a : b);
    }
    // id 倒序（最新在前）
    result.sort((a, b) => (b.id ?? 0).compareTo(a.id ?? 0));
    _channelAll = result;
    return result;
  }

  /// 历史翻页：maxId=已加载最早消息 id（不含），结果追加到列表尾部（更旧方向）。
  /// 注意：reverse 列表数组头部=最新、尾部=最旧，游标必须从尾部取——
  /// 否则取到最新消息 id，服务端每次返回同一批重叠数据造成无限重复加载。
  Future<void> _loadOlder() async {
    if (_loadingMore || _noMore || _loading) return;
    int? oldestId;
    for (final m in _messages.reversed) {
      if (m.id != null) {
        oldestId = m.id;
        break;
      }
    }
    if (oldestId == null) return; // 全是本地占位，无服务端游标
    setState(() => _loadingMore = true);
    try {
      final result = await _query(maxId: oldestId);
      if (!mounted) return;
      setState(() {
        // 去重防御：与翻页边界/并发刷新重叠的消息不重复追加
        final existKeys = _messages.map((m) => m.key).toSet();
        _messages.addAll(result.visible.where((m) => existKeys.add(m.key)));
        // 满页判定用过滤信号前的原始条数
        if (result.rawCount < _pageSize) _noMore = true;
      });
    } catch (_) {
      // 翻页失败静默：用户可继续滚动重试
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  /// WebSocket 触发的最新页刷新：拉最新一页与现有列表合并去重
  /// （新消息插入、撤回/回执覆盖更新；本地 sending/failed 占位保留）。
  Future<void> _refreshLatest() async {
    if (_loading) return;
    final nearBottom = !_scrollCtrl.hasClients || _scrollCtrl.offset < 80;
    try {
      final latest = (await _query(maxId: null)).visible;
      if (!mounted) return;
      final map = <String, ChatMessage>{};
      for (final m in _messages) {
        map[m.key] = m;
      }
      for (final m in latest) {
        final exist = map[m.key];
        // 服务端消息覆盖同 id 旧值（撤回/回执变化）；本地占位（c$cmid）不被覆盖
        if (m.id != null || exist == null) {
          map[m.key] = m;
        }
      }
      final merged = map.values.toList()
        ..sort((a, b) {
          // 时间倒序（最新在前）：本地占位（2204 提示等）按各自插入
          // 时刻与历史消息混排，后续新消息会把它顶上去；
          // 服务端消息 sendTime 与本地占位同为本地时区 DateTime，可直接比较
          final ta = a.sendTime ?? DateTime.fromMillisecondsSinceEpoch(1 << 40);
          final tb = b.sendTime ?? DateTime.fromMillisecondsSinceEpoch(1 << 40);
          final c = tb.compareTo(ta);
          if (c != 0) return c;
          // 同一时刻：服务端消息按 id 倒序；本地占位（id=null 视作 0）随后
          final ka = a.id ?? 0;
          final kb = b.id ?? 0;
          return kb.compareTo(ka);
        });
      setState(() => _messages = merged);
      // 窗口最小化/失焦时不标已读：保持未读数，回前台由生命周期回调补报
      if (nearBottom && _lifecycleResumed) {
        _scrollToBottom();
        _maybeMarkRead();
      }
      if (_isPrivate) _loadPeerRead();
    } catch (_) {
      // 刷新失败静默：保持现有列表，等待下次通知或 resync
    }
  }

  /// 窗口回前台：聊天内容重新可见，把展示中的消息补报已读（对齐 Telegram）。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final bool resumed = state == AppLifecycleState.resumed;
    if (resumed == _lifecycleResumed) return;
    _lifecycleResumed = resumed;
    if (resumed && mounted) {
      _maybeMarkRead();
    }
  }

  /// 本地插入 2204 设置提示（服务端可能不落库，收到推送即插居中灰条）。
  /// 时长按 burnDurationLabel 人性化（3600 → 1小时）。
  void _insertBurnSettingNotice(Map<String, dynamic> payload) {
    final duration = asInt(payload['burnDuration']);
    final senderId = asInt(payload['senderId']);
    final now = DateTime.now();
    final msg = ChatMessage(
      clientMessageId: 'c\$burn-${now.millisecondsSinceEpoch}',
      senderId: senderId,
      type: ChatMsgType.burnSettingChanged,
      content: jsonEncode({'burnDuration': duration}),
      sendTime: now,
      status: ChatMessageStatus.sent,
      isSelf: senderId == (AuthManager.instance.userId ?? 0),
    );
    if (!mounted) return;
    setState(() {
      // 覆盖语义：再次设置时移除旧提示，新提示落到最新位置
      _messages.removeWhere((m) => m.type == ChatMsgType.burnSettingChanged);
      _messages.insert(0, msg);
    });
    _scrollToBottom();
  }

  /// 通知是否属于当前会话：类型匹配 + payload 任一目标字段命中 targetId
  /// （对方发消息时 senderId=targetId；我方消息 receiverId=targetId；已读事件含 peerId 等）。
  bool _matchesCurrentConversation(ImWsNotification n) {
    final expected = switch (widget.type) {
      ImConversationType.private => 1,
      ImConversationType.group => 2,
      ImConversationType.channel => 3,
    };
    if (n.conversationType != expected) return false;
    final p = n.payload;
    for (final key in [
      'receiverId',
      'groupId',
      'channelId',
      'senderId',
      'targetId',
      'peerId',
    ]) {
      if (p.containsKey(key) && asInt(p[key]) == widget.targetId) return true;
    }
    // conversationId 兜底匹配（部分通知只有会话 ID 无独立 id 字段）：
    // 私聊 private_{a}_{b}（两端任意序）；群聊 group_…_{groupId}
    final cid = p['conversationId']?.toString() ?? '';
    if (cid.isNotEmpty) {
      final meStr = '${AuthManager.instance.userId ?? 0}';
      final tStr = '${widget.targetId}';
      if (widget.type == ImConversationType.private) {
        final parts = cid.split('_');
        if (parts.length == 3 &&
            parts[0] == 'private' &&
            parts.contains(meStr) &&
            parts.contains(tStr)) {
          return true;
        }
      } else if (widget.type == ImConversationType.group) {
        if (cid.startsWith('group_') && cid.endsWith('_$tStr')) return true;
        if (cid == 'group_$tStr') return true;
      } else if (widget.type == ImConversationType.channel) {
        if (cid.startsWith('channel_') && cid.endsWith('_$tStr')) return true;
        if (cid == 'channel_$tStr') return true;
      }
    }
    return false;
  }

  // ==================== 发送（乐观更新 + 幂等重试） ====================

  Future<void> _send() async {
    final text = _inputCtrl.text.trim();
    if (text.isEmpty || _sending) return;
    _inputCtrl.clear();
    final local = ChatMessage.localText(
      clientMessageId: generateClientMessageId(),
      text: text,
    );
    setState(() {
      _messages.insert(0, local);
      _noMore = _messages.length < _pageSize ? _noMore : _noMore;
    });
    _scrollToBottom();
    await _performSend(local);
  }

  /// 录音完成（HoldToTalkButton 回调）：上传 → 发送 VOICE 消息。
  Future<void> _onVoiceRecorded(
    String filePath,
    int durationSec,
    int sizeBytes,
  ) async {
    // 上传中先插本地占位（转圈）
    final clientMessageId = generateClientMessageId();
    final placeholder = ChatMessage.localVoice(
      clientMessageId: clientMessageId,
      payload: VoicePayload(url: '', duration: durationSec),
    );
    setState(() => _messages.insert(0, placeholder));
    _scrollToBottom();
    String url;
    try {
      url = await ImApi.uploadFile(filePath: filePath, directory: 'im/voice');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        final i = _messages.indexWhere(
          (m) => m.clientMessageId == clientMessageId,
        );
        if (i >= 0) {
          _messages[i] = placeholder.withStatus(ChatMessageStatus.failed);
        }
      });
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(ApiClient.errorMessage(e))));
      return;
    }
    if (!mounted) return;
    // 上传成功：替换为带 url 的消息再走发送
    final local = ChatMessage.localVoice(
      clientMessageId: clientMessageId,
      payload: VoicePayload(url: url, duration: durationSec),
    );
    final i = _messages.indexWhere((m) => m.clientMessageId == clientMessageId);
    if (i >= 0) setState(() => _messages[i] = local);
    await _performSend(local);
  }

  /// 发送图片表情（表情面板点击 → 立即发送独立 FACE 消息）。
  Future<void> _sendFace(ImFaceItem item) async {
    final local = ChatMessage.localFace(
      clientMessageId: generateClientMessageId(),
      payload: FacePayload(
        url: item.url,
        name: item.name,
        width: item.width,
        height: item.height,
      ),
    );
    setState(() => _messages.insert(0, local));
    _scrollToBottom();
    await _performSend(local);
  }

  // ==================== 更多（+）面板：图片/视频/文件发送 ====================

  /// 切换更多（+）面板（与表情面板、键盘互斥）。
  void _toggleMorePanel() {
    FocusScope.of(context).unfocus();
    setState(() {
      _facePanelOpen = false;
      _morePanelOpen = !_morePanelOpen;
    });
  }

  /// 照片 / 拍摄：source 区分相册或相机（发送前均可编辑）。
  Future<void> _handleSendImage(ImageSource source) async {
    setState(() => _morePanelOpen = false);
    final picker = ImagePicker();
    try {
      if (source == ImageSource.gallery) {
        // 相册多选 → 预览 + 编辑页 → 确认后逐张发送
        final files = await picker.pickMultiImage(
          maxWidth: 2560,
          maxHeight: 2560,
          imageQuality: 80,
        );
        if (files.isEmpty || !mounted) return;
        final paths = await Navigator.of(context).push<List<String>>(
          MaterialPageRoute(
            builder: (_) => ImagePreviewWithEditPage(
              paths: files.map((f) => f.path).toList(),
            ),
          ),
        );
        if (paths == null || paths.isEmpty) return;
        for (final path in paths) {
          await _sendImageFile(path);
        }
      } else {
        // 拍照 → 直接进编辑器 → 完成后发送
        final file = await picker.pickImage(
          source: source,
          maxWidth: 2560,
          maxHeight: 2560,
          imageQuality: 80,
        );
        if (file == null || !mounted) return;
        final editedBytes = await pushImageEditor(context, file.path);
        if (editedBytes == null) return; // 关闭编辑器不保存
        final path = await saveEditedImage(editedBytes);
        await _sendImageFile(path);
      }
    } catch (e) {
      if (mounted) _showSnack(ApiClient.errorMessage(e));
    }
  }

  /// 发送一张本地图片文件（宽高解析 + 占位 + 上传 + 发送）。
  Future<void> _sendImageFile(String path) async {
    final file = File(path);

    // 校验大小（编辑/压缩后仍超服务器限制才拦截）
    final length = await file.length();
    if (length > _serverMaxBytes) {
      if (mounted) {
        _showSnack('图片过大（服务器限制约 10MB），请换一张试试');
      }
      return;
    }

    // 获取本地图片宽高
    final bytes = await file.readAsBytes();
    final decoded = await decodeImageFromList(bytes);
    final width = decoded.width;
    final height = decoded.height;

    // 占位：url 先放本地路径，气泡直接预览本地图
    final clientMessageId = generateClientMessageId();
    final placeholder = ChatMessage.localImage(
      clientMessageId: clientMessageId,
      payload: ImagePayload(
        url: file.path,
        width: width,
        height: height,
        size: length,
      ),
    );
    setState(() => _messages.insert(0, placeholder));
    _scrollToBottom();

    String url;
    try {
      url = await ImApi.uploadFile(
        filePath: file.path,
        directory: 'im/message',
        onSendProgress: (sent, total) =>
            _updateProgress(clientMessageId, sent / total),
      );
    } catch (e) {
      _markFailed(clientMessageId, e);
      if (mounted) _showSnack(_uploadErrorMessage(e));
      return;
    }
    if (!mounted) return;

    // 上传成功：替换内容为远程 URL，再走发送
    final local = ChatMessage.localImage(
      clientMessageId: clientMessageId,
      payload: ImagePayload(
        url: url,
        width: width,
        height: height,
        size: length,
      ),
    );
    _replaceMessage(local);
    await _performSend(local);
  }

  // ---------------------------------------------------------------------
  // 桌面端截图粘贴发送（⌘V / Ctrl+V）
  // ---------------------------------------------------------------------

  /// 键盘拦截：桌面布局下捕获 ⌘V / Ctrl+V，交给 [_handleDesktopPaste]
  /// 统一分流（截图发送 / 文本插入），阻止 Flutter 默认粘贴行为。
  KeyEventResult _onDesktopPasteKey(FocusNode node, KeyEvent event) {
    if (!isDesktopLayout(context)) return KeyEventResult.ignored;
    // 只响应首次按下（抬起与按住重复 KeyRepeatEvent 均忽略）
    if (event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    final hk = HardwareKeyboard.instance;
    final isPaste =
        event.logicalKey == LogicalKeyboardKey.keyV &&
        (hk.isMetaPressed || hk.isControlPressed);
    if (!isPaste) return KeyEventResult.ignored;
    unawaited(_handleDesktopPaste());
    return KeyEventResult.handled;
  }

  /// 粘贴分流：剪贴板有截图 → 写临时文件复用 [_sendImageFile] 发送；
  /// 无图片 → 手动读取剪贴板文本插入输入框光标处（事件已被 handled，
  /// 系统默认文本粘贴不会执行，需自行兜底）。
  Future<void> _handleDesktopPaste() async {
    final Uint8List? raw = await DesktopNotifyService.getClipboardImage();
    if (raw == null || raw.isEmpty) {
      // 无图片：文本粘贴兜底
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final clip = data?.text;
      if (clip == null || clip.isEmpty || !mounted) return;
      final sel = _inputCtrl.selection;
      final text = _inputCtrl.text;
      if (sel.base.offset >= 0 && sel.extent.offset >= 0) {
        // 光标/选区处插入
        _inputCtrl.text = text.replaceRange(sel.start, sel.end, clip);
        _inputCtrl.selection = TextSelection.collapsed(
          offset: sel.start + clip.length,
        );
      } else {
        _inputCtrl.text = text + clip;
        _inputCtrl.selection = TextSelection.collapsed(
          offset: _inputCtrl.text.length,
        );
      }
      return;
    }

    // 有图片：
    // - macOS：原生侧已转 PNG 字节，直接写 .png；
    // - Windows：原生侧返回 CF_DIB（无文件头 DIB），补 BMP 头转码 JPG
    Uint8List imageBytes;
    String ext;
    if (Platform.isWindows) {
      final jpg = _dibToJpg(raw);
      if (jpg == null) {
        if (mounted) _showSnack('粘贴的图片格式无法识别');
        return;
      }
      imageBytes = jpg;
      ext = 'jpg';
    } else {
      imageBytes = raw;
      ext = 'png';
    }

    try {
      // 写临时文件复用图片发送链路（校验/占位/上传/发消息）
      final dir = await getTemporaryDirectory();
      if (!await dir.exists()) await dir.create(recursive: true);
      final file = File(
        '${dir.path}/paste_${DateTime.now().millisecondsSinceEpoch}.$ext',
      );
      await file.writeAsBytes(imageBytes);
      await _sendImageFile(file.path);
    } catch (e) {
      debugPrint('[Chat] 粘贴图片发送失败: $e');
      if (mounted) _showSnack('粘贴图片发送失败，请重试');
    }
  }

  /// Windows CF_DIB 原始字节 → JPG：DIB 是无文件头的 BITMAPINFOHEADER，
  /// 补 14 字节 BITMAPFILEHEADER（含调色板偏移计算）后用 image 包解码，
  /// 再重编码为 JPG（quality 90）。
  Uint8List? _dibToJpg(Uint8List dib) {
    if (dib.length < 40) return null;
    int readLE32(int off) =>
        dib[off] |
        (dib[off + 1] << 8) |
        (dib[off + 2] << 16) |
        (dib[off + 3] << 24);

    final biSize = readLE32(0); // 信息头大小（40/108/124）
    final bitCount = dib[14] | (dib[15] << 8); // 位数
    final clrUsed = readLE32(32); // 调色板条目数（0=按位数推）
    final compression = readLE32(16); // BI_RGB=0 / BI_BITFIELDS=3
    int paletteEntries = 0;
    if (bitCount > 0 && bitCount <= 8) {
      paletteEntries = clrUsed > 0 ? clrUsed : (1 << bitCount);
    }
    // BI_BITFIELDS 的颜色掩码占 3 个调色板条目位
    if (compression == 3) paletteEntries += 3;
    final pixelOffset = 14 + biSize + paletteEntries * 4;

    // 补 BMP 文件头：'BM' + 文件总大小 + 保留 + 像素数据偏移
    final header = ByteData(14);
    header.setUint8(0, 0x42); // 'B'
    header.setUint8(1, 0x4D); // 'M'
    header.setUint32(2, 14 + dib.length, Endian.little);
    header.setUint32(10, pixelOffset, Endian.little);
    final bmp = BytesBuilder();
    bmp.add(header.buffer.asUint8List());
    bmp.add(dib);

    final decoded = img.decodeBmp(bmp.toBytes());
    if (decoded == null) return null;
    return img.encodeJpg(decoded, quality: 90);
  }

  /// 视频：相册+相机，强制压缩；双文件上传（视频 90% + 封面 10%）。
  Future<void> _handleSendVideo() async {
    setState(() => _morePanelOpen = false);
    final picker = ImagePicker();
    final XFile? file;
    try {
      file = await picker.pickVideo(
        source: ImageSource.gallery,
        maxDuration: const Duration(minutes: 5),
      );
    } catch (e) {
      if (mounted) _showSnack(ApiClient.errorMessage(e));
      return;
    }
    if (file == null) return;

    final length = await file.length();
    if (length > _mediaMaxBytes) {
      if (mounted) _showSnack('视频大小不能超过 16MB');
      return;
    }

    // 压缩视频再上传（对齐 H5 uni.chooseVideo compressed: true）：
    // 原始相机视频可达数十 MB，超过服务器 nginx ~10MB 限制会 413。
    // 压缩失败/取消则回退原文件。
    String videoPath = file.path;
    var size = length;
    if (mounted) _showSnack('视频处理中…');
    try {
      final info = await VideoCompress.compressVideo(
        file.path,
        quality: VideoQuality.MediumQuality,
        deleteOrigin: false,
      );
      final compressedPath = info?.path;
      final compressedSize = info?.filesize;
      if (compressedPath != null &&
          compressedSize != null &&
          compressedSize > 0 &&
          compressedSize < size) {
        videoPath = compressedPath;
        size = compressedSize;
      }
    } catch (_) {
      // 压缩失败：用原文件继续（下面的大小校验兜底）
    }
    if (size > _serverMaxBytes) {
      if (mounted) {
        _showSnack('视频过大（压缩后 ${_formatFileSize(size)}），请选择较短的视频');
      }
      return;
    }

    // 读取视频元信息（时长/宽高）并提取封面图（用压缩后的文件）
    int duration = 0;
    int width = 0;
    int height = 0;
    String? coverPath;
    try {
      final controller = VideoPlayerController.file(File(videoPath));
      await controller.initialize();
      duration = controller.value.duration.inSeconds;
      width = controller.value.size.width.toInt();
      height = controller.value.size.height.toInt();
      await controller.dispose();
      coverPath = await VideoThumbnail.thumbnailFile(
        video: videoPath,
        imageFormat: ImageFormat.JPEG,
        maxWidth: 320,
        quality: 75,
      );
    } catch (_) {
      // 元信息/封面提取失败不阻断发送
    }

    final clientMessageId = generateClientMessageId();
    final placeholder = ChatMessage.localVideo(
      clientMessageId: clientMessageId,
      payload: VideoPayload(
        url: videoPath,
        coverUrl: coverPath ?? '',
        duration: duration,
        width: width,
        height: height,
        size: size,
      ),
    );
    setState(() => _messages.insert(0, placeholder));
    _scrollToBottom();

    // 上传视频（占 90% 进度）
    String url;
    try {
      url = await ImApi.uploadFile(
        filePath: videoPath,
        directory: 'im/video',
        onSendProgress: (sent, total) =>
            _updateProgress(clientMessageId, (sent / total) * 0.9),
      );
    } catch (e) {
      _markFailed(clientMessageId, e);
      if (mounted) _showSnack(_uploadErrorMessage(e));
      return;
    }
    if (!mounted) return;

    // 上传封面（占 10% 进度）；封面失败不阻断
    String coverUrl = '';
    if (coverPath != null) {
      try {
        coverUrl = await ImApi.uploadFile(
          filePath: coverPath,
          directory: 'im/video-cover',
          onSendProgress: (sent, total) =>
              _updateProgress(clientMessageId, 0.9 + (sent / total) * 0.1),
        );
      } catch (_) {
        // 封面上传失败降级：coverUrl 为空，接收端显示首帧
      }
    }
    if (!mounted) return;

    final local = ChatMessage.localVideo(
      clientMessageId: clientMessageId,
      payload: VideoPayload(
        url: url,
        coverUrl: coverUrl,
        duration: duration,
        width: width,
        height: height,
        size: size,
      ),
    );
    _replaceMessage(local);
    await _performSend(local);
  }

  /// 文件：扩展名黑名单校验 + 16MB 上限。
  Future<void> _handleSendFile() async {
    setState(() => _morePanelOpen = false);
    FilePickerResult? result;
    try {
      result = await FilePicker.platform.pickFiles();
    } catch (e) {
      if (mounted) _showSnack(ApiClient.errorMessage(e));
      return;
    }
    if (result == null || result.files.isEmpty) return;
    final f = result.files.first;
    final path = f.path;
    if (path == null) return;

    // 危险扩展名黑名单
    final ext = (f.extension ?? '').toLowerCase();
    if (_dangerousExtensions.contains(ext)) {
      if (mounted) _showSnack('该类型文件不支持发送');
      return;
    }

    final size = f.size;
    // 文件不压缩，直接按服务器实际上限拦截（nginx ~10MB，留余量取 9MB）
    if (size > _serverMaxBytes) {
      if (mounted) _showSnack('文件过大：服务器限制约 10MB');
      return;
    }

    final clientMessageId = generateClientMessageId();
    final placeholder = ChatMessage.localFile(
      clientMessageId: clientMessageId,
      payload: FilePayload(url: path, name: f.name, size: size, type: ext),
    );
    setState(() => _messages.insert(0, placeholder));
    _scrollToBottom();

    String url;
    try {
      url = await ImApi.uploadFile(
        filePath: path,
        directory: 'im/file',
        fileName: f.name,
        onSendProgress: (sent, total) =>
            _updateProgress(clientMessageId, sent / total),
      );
    } catch (e) {
      _markFailed(clientMessageId, e);
      if (mounted) _showSnack(_uploadErrorMessage(e));
      return;
    }
    if (!mounted) return;

    final local = ChatMessage.localFile(
      clientMessageId: clientMessageId,
      payload: FilePayload(url: url, name: f.name, size: size, type: ext),
    );
    _replaceMessage(local);
    await _performSend(local);
  }

  /// 更新指定消息的上传进度。
  void _updateProgress(String clientMessageId, double progress) {
    if (!mounted) return;
    final p = progress.clamp(0.0, 1.0);
    setState(() {
      final i = _messages.indexWhere(
        (m) => m.clientMessageId == clientMessageId,
      );
      if (i >= 0) {
        _messages[i] = _messages[i].withProgress(p);
      }
    });
  }

  /// 将占位消息替换为上传后的正式消息（保留位置）。
  void _replaceMessage(ChatMessage local) {
    if (!mounted) return;
    setState(() {
      final i = _messages.indexWhere(
        (m) => m.clientMessageId == local.clientMessageId,
      );
      if (i >= 0) _messages[i] = local.withProgress(null);
    });
  }

  /// 上传失败：标记为 failed + 提示。
  void _markFailed(String clientMessageId, Object e) {
    if (!mounted) return;
    setState(() {
      final i = _messages.indexWhere(
        (m) => m.clientMessageId == clientMessageId,
      );
      if (i >= 0) {
        _messages[i] = _messages[i]
            .withStatus(ChatMessageStatus.failed)
            .withProgress(null);
      }
    });
    _showSnack(ApiClient.errorMessage(e));
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  /// ==================== 音视频通话入口（对应 H5 openCallMenu） ====================

  /// 通话菜单：语音通话 / 视频通话。
  /// 群聊无可邀请成员（除自己外无成员）时拦截提示。
  void _openCallMenu() {
    final myUserId = AuthManager.instance.userId ?? 0;
    final invitable = _groupMembers.values
        .where((m) => m.userId != myUserId)
        .toList();
    if (_isGroup && invitable.isEmpty) {
      _showSnack('暂无可邀请的群成员');
      return;
    }
    final colors = context.colors;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: colors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            _callMenuItem(
              sheetCtx,
              icon: Icons.phone_outlined,
              label: '语音通话',
              onTap: () => _handleCallAction(sheetCtx, 1),
            ),
            _callMenuItem(
              sheetCtx,
              icon: Icons.videocam_outlined,
              label: '视频通话',
              onTap: () => _handleCallAction(sheetCtx, 2),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  /// 菜单项行（图标 + 文案，点击关闭弹层后执行动作）。
  Widget _callMenuItem(
    BuildContext sheetCtx, {
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return ListTile(
      leading: Icon(icon, size: 26, color: AppColors.lime),
      title: Text(label, style: const TextStyle(fontSize: 16)),
      onTap: () {
        Navigator.pop(sheetCtx);
        onTap();
      },
    );
  }

  /// 发起通话分流（对应 H5 handleCallAction）：
  /// 私聊 → 直接发起；群聊 → 先选成员再发起。
  Future<void> _handleCallAction(BuildContext sheetCtx, int mediaType) async {
    if (_isPrivate) {
      await RtcController.instance.start(
        conversationType: 1,
        mediaType: mediaType,
        inviteeIds: [widget.targetId],
      );
      return;
    }
    // 群聊：选择被邀请成员（桌面端居中弹框，移动端底部弹层）
    final myUserId = AuthManager.instance.userId ?? 0;
    final members = _groupMembers.values
        .where((m) => m.userId != myUserId)
        .toList();
    if (members.isEmpty) {
      _showSnack('暂无可邀请的群成员');
      return;
    }
    final List<int>? selected;
    if (isDesktopLayout(context)) {
      selected = await showSettingsDialog<List<int>>(
        context,
        page: _CallMemberSheet(members: members),
      );
    } else {
      selected = await showModalBottomSheet<List<int>>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => _CallMemberSheet(members: members),
      );
    }
    if (selected == null || selected.isEmpty) return;
    await RtcController.instance.start(
      conversationType: 2,
      mediaType: mediaType,
      groupId: widget.targetId,
      inviteeIds: selected,
    );
  }

  /// 上传失败的错误文案：413（nginx 体积超限）给出明确指引。
  String _uploadErrorMessage(Object e) {
    if (e is DioException) {
      final code = e.response?.statusCode;
      if (code == 413) return '上传失败：文件超过服务器限制（约 10MB）';
    }
    return ApiClient.errorMessage(e);
  }

  /// 点击通话记录气泡重拨（对齐 H5 onRtcRedial）：按这通记录原来的媒体类型
  /// （语音/视频）再呼叫一次对方。
  Future<void> _redialCallRecord(RtcCallPayload rtc) async {
    if (!_isPrivate) return;
    // 已在通话中：RtcController.start 会静默忽略，这里给一句提示，避免「点了没反应」
    if (RtcController.instance.isActive) {
      _showSnack('正在通话中，请先结束当前通话');
      return;
    }
    await RtcController.instance.start(
      conversationType: ImConversationType.private.value,
      mediaType: rtc.isVideo ? ImRtcMediaType.video : ImRtcMediaType.voice,
      inviteeIds: <int>[widget.targetId],
    );
  }

  /// 表情面板选中的 emoji：插入输入框光标处（随文本消息一起发送）。
  void _insertEmoji(String emoji) {
    final sel = _inputCtrl.selection;
    final text = _inputCtrl.text;
    if (text.length + emoji.length > 1000) return; // 与 H5 上限一致
    if (sel.isValid && !sel.isCollapsed) {
      // 有选区：替换选区
      final newText = text.replaceRange(sel.start, sel.end, emoji);
      _inputCtrl.text = newText;
      _inputCtrl.selection = TextSelection.collapsed(
        offset: sel.start + emoji.length,
      );
    } else if (sel.isValid) {
      final newText = text.replaceRange(sel.baseOffset, sel.baseOffset, emoji);
      _inputCtrl.text = newText;
      _inputCtrl.selection = TextSelection.collapsed(
        offset: sel.baseOffset + emoji.length,
      );
    } else {
      _inputCtrl.text = text + emoji;
    }
    setState(() {}); // 刷新输入栏状态（输入框在面板上方，插入内容直接可见）
  }

  /// 播放/停止语音（单实例播放器：再点同一条或切换均先停）。
  Future<void> _togglePlayVoice(ChatMessage message, String url) async {
    final key = message.key;
    if (_playingVoiceKey == key) {
      await _audioPlayer.stop();
      if (mounted) setState(() => _playingVoiceKey = null);
      return;
    }
    if (_loadingVoiceKey == key) return; // 下载/加载中，忽略重复点击
    try {
      if (mounted) setState(() => _loadingVoiceKey = key);
      await _audioPlayer.stop();
      // iOS AVPlayer 按 URL 扩展名识别格式：H5 上传的语音扩展名可能为 .webm
      // 但内容实为 MP4/AAC，直接 setUrl 会被拒 → 下载嗅探魔数重命名后再播
      final playUrl = await _resolvePlayableUrl(url);
      if (playUrl.startsWith('http')) {
        await _audioPlayer.setUrl(playUrl);
      } else {
        await _audioPlayer.setFilePath(playUrl);
      }
      _audioPlayer.playerStateStream.listen((state) {
        if ((state.processingState == ProcessingState.completed) && mounted) {
          setState(() => _playingVoiceKey = null);
        }
      });
      if (mounted) {
        setState(() {
          _loadingVoiceKey = null;
          _playingVoiceKey = key;
        });
      }
      await _audioPlayer.play();
    } catch (_) {
      if (mounted) {
        setState(() {
          _loadingVoiceKey = null;
          _playingVoiceKey = null;
        });
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(const SnackBar(content: Text('语音播放失败')));
      }
    }
  }

  /// 预热语音缓存：语音气泡渲染时后台调用（去重），用户点击时即取即用。
  void _prefetchVoice(String url) {
    _resolvePlayableUrl(url).then((_) {}, onError: (_) {});
  }

  /// 全屏预览图片（对齐 H5 uni.previewImage：缩放/双击）。
  /// 左右滑动切换本会话其他图片；下滑收起（见 _ImageViewerPage）。
  void _previewImage(String url) {
    final full = _staticUrl(url);
    if (full.isEmpty) return;
    // 收集会话内已完成上传的图片消息（旧→新），当前图定位初始页
    final urls = <String>[];
    var initial = -1;
    for (final m in _messages.reversed) {
      if (m.type != ChatMsgType.image || m.imagePayload == null) continue;
      if (m.progress != null) continue; // 上传中不可预览
      final u = _staticUrl(m.imagePayload!.url);
      if (u.isEmpty || _isLocalPath(u)) continue;
      if (u == full) initial = urls.length;
      urls.add(u);
    }
    if (initial < 0) {
      // 当前图不在图片消息列表（如图片类型的文件消息）：追加为末页
      urls.add(full);
      initial = urls.length - 1;
    }
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        opaque: false, // 下滑时背景渐透明，透出聊天页（微信同款）
        transitionDuration: const Duration(milliseconds: 180),
        pageBuilder: (_, __, ___) =>
            _ImageViewerPage(urls: urls, initialIndex: initial),
        transitionsBuilder: (_, anim, __, child) =>
            FadeTransition(opacity: anim, child: child),
      ),
    );
  }

  /// 全屏播放视频（对齐 H5 <video> controls 体验）。
  void _playVideo(String url, String coverUrl) {
    final full = _staticUrl(url);
    if (full.isEmpty || _isLocalPath(full)) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => _VideoPlayerPage(url: full, coverUrl: coverUrl),
      ),
    );
  }

  /// 打开文件消息（对齐 H5 openAttachment）：
  /// - URL 为图片扩展名 → 全屏预览（与图片消息同体验）
  /// - 其他 → 下载到临时目录（卡片内进度条）→ 系统查看器打开
  Future<void> _openFileMessage(ChatMessage message) async {
    final payload = message.filePayload;
    if (payload == null) return;
    final url = _staticUrl(payload.url);
    if (url.isEmpty || _isLocalPath(url)) return;

    if (_isImageFileUrl(url)) {
      _previewImage(url);
      return;
    }

    final key = message.key;
    if (_fileDownloadProgress.containsKey(key)) return; // 下载中，忽略重复点击
    setState(() => _fileDownloadProgress[key] = 0.0);
    try {
      // 文件名按消息 key 存放，避免不同消息同名文件互相覆盖
      final safeName = payload.name.replaceAll(RegExp(r'[/\\:*?"<>|]'), '_');
      final dir = '${(await getTemporaryDirectory()).path}/files/$key';
      await Directory(dir).create(recursive: true);
      final savePath = '$dir/$safeName';
      await ApiClient.dio.download(
        url,
        savePath,
        options: Options(
          // 覆盖全局 15s 接收超时（大文件慢网）
          receiveTimeout: const Duration(minutes: 5),
          responseType: ResponseType.bytes,
        ),
        onReceiveProgress: (received, total) {
          if (total > 0 && mounted) {
            setState(() => _fileDownloadProgress[key] = received / total);
          }
        },
      );
      if (mounted) setState(() => _fileDownloadProgress.remove(key));
      final result = await OpenFilex.open(savePath);
      if (result.type != ResultType.done && mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('附件打开失败')));
      }
    } catch (_) {
      if (mounted) {
        setState(() => _fileDownloadProgress.remove(key));
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('附件下载失败')));
      }
    }
  }

  /// 解析出可直接交给播放器的地址（带缓存/去重）：
  /// - 已知可播扩展（m4a/aac/mp3/wav/mp4/flac）→ 原样返回（流式播放）
  /// - 可疑扩展（H5 上传的 .webm 等，内容实为 MP4/AAC）→ 下载到本地，
  ///   嗅探 ftyp 魔数后重命名为 .m4a 再播（iOS AVPlayer 按 URL 扩展名识别格式，
  ///   不认 .webm）。
  /// 命中 [_voiceLocalCache] 直接返回；并发请求同一 URL 共享同一个 Future；
  /// 共享 HttpClient 连接池，同域名后续下载免 TLS 握手。
  Future<String> _resolvePlayableUrl(String url) {
    final cached = _voiceLocalCache[url];
    if (cached != null) return Future.value(cached);
    // 整体超时：OSS 偶发挂起时不让用户无限等待（超时走播放失败提示）
    return _voiceResolving[url] ??= _downloadVoiceToLocal(
      url,
    ).timeout(const Duration(seconds: 15));
  }

  Future<String> _downloadVoiceToLocal(String url) async {
    try {
      final pathOnly = url.toLowerCase().split('#').first.split('?').first;
      const supportedExts = ['.m4a', '.aac', '.mp3', '.wav', '.mp4', '.flac'];
      if (supportedExts.any(pathOnly.endsWith)) return url;

      final client = _voiceDlClient ??= HttpClient()
        ..connectionTimeout = const Duration(seconds: 10);
      final req = await client.getUrl(Uri.parse(url));
      final resp = await req.close();
      final builder = BytesBuilder(copy: false);
      await for (final chunk in resp) {
        builder.add(chunk);
      }
      final bytes = builder.toBytes();

      // ftyp box（偏移 4~7 = 'f','t','y','p'）→ ISO-BMFF 容器，重命名为 .m4a
      final isMp4 =
          bytes.length >= 8 &&
          bytes[4] == 0x66 &&
          bytes[5] == 0x74 &&
          bytes[6] == 0x79 &&
          bytes[7] == 0x70;
      final ext = isMp4 ? '.m4a' : '.webm';

      final tmpDir = await getTemporaryDirectory();
      // macOS 沙盒下临时目录可能尚未创建，先确保存在（幂等）
      await tmpDir.create(recursive: true);
      final cacheName = url.replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
      final file = File('${tmpDir.path}/voiceplay_$cacheName$ext');
      if (!await file.exists()) {
        await file.writeAsBytes(bytes);
      }
      _voiceLocalCache[url] = file.path;
      return file.path;
    } finally {
      _voiceResolving.remove(url); // 失败允许下次重试
    }
  }

  /// 执行发送：成功用服务端消息替换占位；失败置 failed（点击气泡可重试，
  /// 复用同一 clientMessageId，服务端幂等保证不重复）。
  Future<void> _performSend(ChatMessage msg) async {
    // 统一注入引用（含媒体最终 content；重试幂等：重复注入同目标无害）
    final local = _applyReply(msg);
    setState(() => _sending = true);
    try {
      ChatMessage? server;
      if (_isPrivate) {
        final m = await ImApi.sendPrivateMessage(
          clientMessageId: local.clientMessageId,
          receiverId: widget.targetId,
          type: local.type,
          content: local.content,
        );
        server = m != null ? ChatMessage.fromPrivate(m) : null;
      } else if (_isGroup) {
        final m = await ImApi.sendGroupMessage(
          clientMessageId: local.clientMessageId,
          groupId: widget.targetId,
          type: local.type,
          content: local.content,
          // 回执开关已移除（改为群转账入口）：群消息不再请求已读回执
          receipt: false,
        );
        server = m != null ? ChatMessage.fromGroup(m) : null;
      }
      if (!mounted) return;
      setState(() {
        final i = _messages.indexWhere(
          (m) =>
              m.key == local.key || m.clientMessageId == local.clientMessageId,
        );
        if (i >= 0) {
          _messages[i] = server ?? local.withStatus(ChatMessageStatus.sent);
        }
        // 发送成功：消费掉引用目标（H5 consumeReply 语义）
        _replyTarget = null;
      });
      _maybeMarkRead();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        final i = _messages.indexWhere(
          (m) => m.clientMessageId == local.clientMessageId,
        );
        if (i >= 0) _messages[i] = local.withStatus(ChatMessageStatus.failed);
      });
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(ApiClient.errorMessage(e))));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// 重试失败消息：媒体消息若上传失败（url 仍为本地路径），提示重新选择；
  /// 其余情况（上传成功但发送失败）直接重走发送接口。
  void _retryMessage(ChatMessage message) {
    if (message.status != ChatMessageStatus.failed) return;
    final isMedia =
        message.type == ChatMsgType.image ||
        message.type == ChatMsgType.video ||
        message.type == ChatMsgType.file;
    if (isMedia) {
      final url = message.contentMap['url']?.toString() ?? '';
      final isLocal =
          url.startsWith('/') ||
          url.startsWith('file://') ||
          !url.startsWith('http');
      if (isLocal) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(const SnackBar(content: Text('文件已失效，请重新选择发送')));
        return;
      }
    }
    _performSend(message);
  }

  // ==================== 红包/转账（更多面板入口） ====================

  /// 发红包：红包页 pop 回结果后构造红包消息发送
  /// （type=text + content 内嵌红包业务负载，复用文本消息链路）。
  /// 桌面端居中弹框显示（与用户资料等页面同款）。
  Future<void> _handleSendRedEnvelope() async {
    setState(() => _morePanelOpen = false);
    final page = RedEnvelopePage(
      targetUserId: _isGroup ? 0 : widget.targetId,
      groupMemberCount: 0,
    );
    final result = isDesktopLayout(context)
        ? await showSettingsDialog<RedEnvelopeSendResult>(context, page: page)
        : await Navigator.of(context).push<RedEnvelopeSendResult>(
            MaterialPageRoute(builder: (_) => page));
    if (result == null || !mounted) return;
    final content = RedEnvelopeMessageData.buildPayload(
      id: result.redpackId,
      totalAmount: result.totalAmount,
      total: result.total,
      postscript: result.postscript,
      isGroup: _isGroup,
    );
    _sendBusinessMessage(content);
  }

  /// 群转账：弹成员选择（单选，样式同群通话邀请）→ 对选中成员转账，
  /// 转账卡片消息发到当前群聊。
  Future<ImGroupMember?> _pickGroupMemberForTransfer() async {
    final myUserId = AuthManager.instance.userId ?? 0;
    final members =
        _groupMembers.values.where((m) => m.userId != myUserId).toList();
    if (members.isEmpty) {
      _showSnack('暂无可转账的群成员');
      return null;
    }
    final List<int>? selected;
    if (isDesktopLayout(context)) {
      selected = await showSettingsDialog<List<int>>(
        context,
        page: _CallMemberSheet(
          members: members,
          singlePick: true,
          actionLabel: '转账',
        ),
      );
    } else {
      selected = await showModalBottomSheet<List<int>>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => _CallMemberSheet(
          members: members,
          singlePick: true,
          actionLabel: '转账',
        ),
      );
    }
    if (selected == null || selected.isEmpty) return null;
    for (final m in members) {
      if (m.userId == selected.first) return m;
    }
    return null;
  }

  /// 转账：私聊直接对当前会话；群聊先选成员再转。
  /// 转账页 pop 回结果后构造转账消息发送。
  /// 桌面端居中弹框显示（与用户资料等页面同款）。
  Future<void> _handleSendTransfer() async {
    setState(() => _morePanelOpen = false);
    var recipientId = widget.targetId;
    var recipientNickname = widget.title;
    var recipientAvatar = widget.avatar;
    if (_isGroup) {
      final member = await _pickGroupMemberForTransfer();
      if (member == null) return;
      recipientId = member.userId;
      recipientNickname =
          member.nickname.isEmpty ? '用户${member.userId}' : member.nickname;
      recipientAvatar = member.avatar;
    }
    final page = TransferPage(
      recipientId: recipientId,
      recipientNickname: recipientNickname,
      recipientAvatar: recipientAvatar,
    );
    final result = isDesktopLayout(context)
        ? await showSettingsDialog<TransferSendResult>(context, page: page)
        : await Navigator.of(context).push<TransferSendResult>(
            MaterialPageRoute(builder: (_) => page));
    if (result == null || !mounted) return;
    final content = TransferMessageData.buildPayload(
      id: result.transferId,
      totalAmount: result.totalAmount,
      postscript: '转账备注',
      // 收款人写入消息：卡片/详情据此限定只有指定人可收
      receiveUserId: recipientId,
    );
    _sendBusinessMessage(content);
  }

  /// 业务消息统一发送（乐观占位 → 服务端确认替换，复用文本消息链路）。
  void _sendBusinessMessage(String content) {
    final msg = ChatMessage(
      clientMessageId: generateClientMessageId(),
      senderId: AuthManager.instance.userId ?? 0,
      type: ChatMsgType.text,
      content: content,
      sendTime: DateTime.now(),
      status: ChatMessageStatus.sending,
      isSelf: true,
    );
    unawaited(_performSend(msg));
  }

  // ==================== 已读 ====================

  /// 已读上报（去重）：最新服务端消息 id 超过上次上报位置才调接口。
  void _maybeMarkRead() {
    int? latestId;
    for (final m in _messages) {
      // 跳过撤回消息（status=2）：服务端可能拒绝撤回消息 id 作读位，
      // 改用它前面最近一条有效消息的 id 上报，保证读位可推进。
      if (m.id != null && !m.recalled) {
        latestId = m.id;
        break;
      }
    }
    if (latestId == null || latestId <= _lastReportedReadId) return;
    _lastReportedReadId = latestId;
    final targetId = widget.targetId;
    final type = _isPrivate
        ? ImConversationType.private
        : _isGroup
        ? ImConversationType.group
        : ImConversationType.channel;
    Future<void> req;
    if (_isPrivate) {
      req = ImApi.markPrivateRead(receiverId: targetId, messageId: latestId);
    } else if (_isGroup) {
      req = ImApi.markGroupRead(groupId: targetId, messageId: latestId);
    } else {
      req = ImApi.markChannelRead(channelId: targetId, messageId: latestId);
    }
    req
        .then((_) {
          // 上报成功：本地即时清零会话未读（不等下次全量拉取）
          ConversationStore.instance.markReadLocally(type, targetId, latestId!);
        })
        .catchError((Object _) {}); // 上报失败静默，下次触发会重试
  }

  /// 拉取对方已读位置（私聊「已读/未读」小字）。
  Future<void> _loadPeerRead() async {
    if (!_isPrivate) return;
    try {
      final v = await ImApi.getPrivateMaxReadMessageId(peerId: widget.targetId);
      if (mounted && v != _peerMaxReadId) {
        setState(() => _peerMaxReadId = v);
      }
    } catch (_) {
      // 静默：已读小字非关键功能
    }
  }

  // ==================== 撤回 ====================

  Future<void> _recall(ChatMessage m) async {
    final id = m.id;
    if (id == null) return;
    try {
      if (_isGroup) {
        await ImApi.recallGroupMessage(id: id);
      } else {
        await ImApi.recallPrivateMessage(id: id);
      }
      // 服务端会向会话推 RECALL 通知 → _refreshLatest 会把该消息
      // 更新为撤回信号消息；这里先本地立即刷新一次，体验更即时
      await _refreshLatest();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(ApiClient.errorMessage(e))));
      }
    }
  }

  // ==================== 长按菜单动作 ====================

  /// 引用注入：把当前回复目标的 quote 固化进消息 content（幂等）。
  ChatMessage _applyReply(ChatMessage local) {
    final t = _replyTarget;
    if (t == null || t.id == null) return local;
    final map = Map<String, dynamic>.from(local.contentMap);
    map['quote'] = t.buildQuote();
    return local.withContent(jsonEncode(map));
  }

  /// 引用回复：设回复目标 → 输入框上方预览，发送时注入 quote。
  void _quoteMessage(ChatMessage m) {
    FocusScope.of(context).unfocus();
    setState(() {
      _facePanelOpen = false;
      _morePanelOpen = false;
      _replyTarget = m;
    });
  }

  /// 删除消息：私聊走服务端删除（双删/单删弹框选择），
  /// 群聊/频道为本地删除（只影响本设备）。
  /// 删光当前列表时补拉更早一页（对齐 H5 loadOlderMessagesAfterClear）。
  Future<void> _deleteLocalMessage(ChatMessage m) async {
    final minId = m.id;
    // 私聊：走服务端删除（弹框选择 双删/仅自己删），成功后本地移除，
    // 对端/自己另经 WS（status=3）同步移除；群聊/频道/本地占位保持本地删除
    if (_isPrivate && minId != null) {
      final both = await _showPrivateDeleteConfirm();
      if (both == null) return;
      try {
        await ImApi.deletePrivateMessage(messageId: minId, bothSides: both);
      } catch (e) {
        if (mounted) _showSnack(ApiClient.errorMessage(e));
        return;
      }
      if (!mounted) return;
      setState(() => _messages.removeWhere((e) => e.key == m.key));
      if (_messages.isEmpty && !_noMore) {
        await _loadOlderAfterClear(minId);
      }
      return;
    }
    setState(() => _messages.removeWhere((e) => e.key == m.key));
    if (_messages.isEmpty && !_noMore && minId != null) {
      await _loadOlderAfterClear(minId);
    }
  }

  /// 私聊删除确认弹框（微信风格双选项）。
  /// 返回 true=为我和对方删除（双删）、false=仅为自己删除（单删）、null=取消。
  Future<bool?> _showPrivateDeleteConfirm() {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('是否删除该条消息？'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('为我和「${widget.title}」删除'),
              onTap: () => Navigator.pop(ctx, true),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('仅为我删除'),
              onTap: () => Navigator.pop(ctx, false),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
        ],
      ),
    );
  }

  /// 删光列表后补拉（以被删消息编号为游标拉取更早一页）。
  Future<void> _loadOlderAfterClear(int maxId) async {
    try {
      final result = await _query(maxId: maxId);
      if (!mounted) return;
      setState(() {
        _messages = result.visible;
        _noMore = result.rawCount < _pageSize;
      });
    } catch (_) {
      // 静默：补拉失败保持空列表
    }
  }

  /// 添加到表情（图片/表情消息 → 个人收藏表情）。
  Future<void> _addFaceFromMessage(ChatMessage m) async {
    final img = m.imagePayload;
    final face = m.facePayload;
    final url = img?.url ?? face?.url ?? '';
    if (url.isEmpty) return;
    final width = img?.width ?? face?.width ?? 150;
    final height = img?.height ?? face?.height ?? 150;
    try {
      await ImApi.createFaceUserItem(
        url: url,
        name: m.type == ChatMsgType.face ? (face?.name ?? '') : '',
        width: width,
        height: height,
      );
      _showSnack('已添加到表情');
    } catch (e) {
      _showSnack(ApiClient.errorMessage(e));
    }
  }

  /// 转发（单条入口）：打开转发选择器。
  void _forwardMessage(ChatMessage m) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ForwardSheet(
        messages: [m],
        onDone: (ok, fail) => _showSnack(ok ? '已转发' : '$fail 个目标转发失败'),
      ),
    );
  }

  /// 多选模式：进入（清空旧选择）。
  void _enterMultiSelect(ChatMessage m) {
    setState(() {
      _selectionMode = true;
      _selectedKeys.clear();
      _selectedKeys.add(m.key);
    });
  }

  /// 多选模式：切换选中（仅正常消息）。
  void _toggleSelected(ChatMessage m) {
    if (!m.operable) return;
    setState(() {
      if (!_selectedKeys.add(m.key)) {
        _selectedKeys.remove(m.key);
      }
    });
  }

  /// 退出多选模式。
  void _exitMultiSelect() {
    setState(() {
      _selectionMode = false;
      _selectedKeys.clear();
    });
  }

  /// 多选批量转发。
  void _forwardSelected() {
    final selected =
        _messages.where((m) => _selectedKeys.contains(m.key)).toList()
          ..sort((a, b) => (b.id ?? 0).compareTo(a.id ?? 0));
    if (selected.isEmpty) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ForwardSheet(
        messages: selected,
        onDone: (ok, fail) => _showSnack(ok ? '已转发' : '$fail 个目标转发失败'),
      ),
    );
  }

  /// 多选批量删除（纯本地）。
  Future<void> _deleteSelected() async {
    if (_selectedKeys.isEmpty) return;
    final keys = Set<String>.from(_selectedKeys);
    var minId = _messages
        .where((m) => keys.contains(m.key))
        .fold<int?>(null, (a, m) => a == null || (m.id ?? 0) < a ? m.id : a);
    setState(() => _messages.removeWhere((m) => keys.contains(m.key)));
    _exitMultiSelect();
    if (_messages.isEmpty && !_noMore && minId != null) {
      await _loadOlderAfterClear(minId);
    }
  }

  /// 打开群消息回执详情（已读/未读差集）。
  void _openReadReceipt(ChatMessage m) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ReadReceiptSheet(
        message: m,
        groupId: widget.targetId,
        members: _groupMembers,
        // 回写 readCount/receiptStatus（下次打开不重复判定"全部已读"）
        onReceipt: (readCount, receiptStatus) {
          setState(() {
            final i = _messages.indexWhere((e) => e.key == m.key);
            if (i >= 0) {
              _messages[i] = _messages[i].withReceipt(
                status: receiptStatus,
                count: readCount,
              );
            }
          });
        },
      ),
    );
  }

  // ==================== UI ====================

  void _scrollToBottom() {
    if (!_scrollCtrl.hasClients) return;
    _scrollCtrl.animateTo(
      0,
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Focus(
      // 桌面端：⌘V / Ctrl+V 粘贴截图发送（事件冒泡自输入框等子节点）
      onKeyEvent: _onDesktopPasteKey,
      child: GestureDetector(
        // 点击空白收起键盘与表情面板
        behavior: HitTestBehavior.translucent,
        onTap: () {
          FocusScope.of(context).unfocus();
          if (_facePanelOpen || _morePanelOpen) {
            setState(() {
              _facePanelOpen = false;
              _morePanelOpen = false;
            });
          }
        },
        child: Scaffold(
          backgroundColor: colors.bg,
          // 关闭 Scaffold 自动缩放，改用手动 viewInsets padding：
          // 键盘与表情面板严格互斥（面板打开时 padding 恒为 0），
          // 避免键盘收起动画与面板展开叠加导致 Column 溢出
          resizeToAvoidBottomInset: false,
          // 浅色模式用外观设置选中的聊天背景（渐变+点阵）；深色模式保持纯色
          body: Stack(
            children: [
              if (Theme.of(context).brightness == Brightness.light)
                Positioned.fill(
                  // ListenableBuilder：外观设置切换背景后聊天室实时生效
                  child: ListenableBuilder(
                    listenable: ChatBackgroundStore.instance,
                    builder: (_, _) => ChatBackgroundLayer(
                      bg: ChatBackgroundStore.instance.bg,
                    ),
                  ),
                ),
              Column(
                children: [
                  _buildHeader(colors),
                  Expanded(child: _buildMessageList(colors)),
                  // 输入栏保持在表情面板头顶（微信布局）；键盘弹出时悬于键盘上方
                  Padding(
                    padding: EdgeInsets.only(
                      bottom: (_facePanelOpen || _morePanelOpen)
                          ? 0
                          : MediaQuery.of(context).viewInsets.bottom,
                    ),
                    // 多选模式：输入栏替换为批量操作栏
                    child: _selectionMode
                        ? _buildMultiSelectBar(colors)
                        : _buildInputBar(colors),
                  ),
                  // 内嵌表情面板：展开时显示在输入栏下方
                  if (_facePanelOpen)
                    FacePickerSheet(
                      onEmojiSelected: (emoji) => _insertEmoji(emoji),
                      onFaceSelected: (item) {
                        _sendFace(item);
                        setState(() => _facePanelOpen = false);
                      },
                      // 右下角叉号：删输入框末尾表情/字符（按字素逐个退格，
                      // emoji 可能是多 code unit，用 characters 处理）
                      onBackspace: () {
                        final text = _inputCtrl.text;
                        if (text.isEmpty) return;
                        _inputCtrl.text = text.characters
                            .skipLast(1)
                            .toString();
                        _inputCtrl.selection = TextSelection.collapsed(
                          offset: _inputCtrl.text.length,
                        );
                      },
                      // 右下角发送：发送输入框内容（emoji 随文本发出）
                      onSend: () => _send(),
                    ),
                  // 内嵌更多（+）面板：与表情面板互斥
                  if (_morePanelOpen) _buildMorePanel(colors),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 自定义头部：返回 + 居中标题 + 更多（占位）。surface 底色对齐项目导航。
  Widget _buildHeader(ThemeColors colors) {
    return Container(
      color: colors.surface,
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: 48,
          child: Row(
            children: [
              // 内嵌模式无路由可返回：占位保持标题居中
              widget.embedded
                  ? const SizedBox(width: 48)
                  : IconButton(
                      icon: const Icon(Icons.arrow_back_ios_new, size: 20),
                      color: colors.surfaceText,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _titleOverride ?? widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: _isPrivate ? 16 : 17,
                        fontWeight: FontWeight.w600,
                        color: colors.surfaceText,
                      ),
                    ),
                    // 私聊：昵称下方显示好友在线状态（在线绿 / 离线灰）
                    if (_isPrivate)
                      Text(
                        PresenceStore.instance.isOnline(widget.targetId)
                            ? '在线'
                            : '离线',
                        style: TextStyle(
                          fontSize: 10,
                          height: 1.2,
                          color:
                              PresenceStore.instance.isOnline(widget.targetId)
                              ? const Color(0xFF07C160)
                              : colors.muted,
                        ),
                      ),
                  ],
                ),
              ),
              // 通话入口：私聊/群聊可发起语音、视频通话（频道不支持）
              if (_isPrivate || _isGroup)
                IconButton(
                  icon: const Icon(Icons.phone_outlined, size: 22),
                  color: colors.surfaceText,
                  onPressed: _openCallMenu,
                ),
              // 更多入口：私聊→好友资料页，群聊→群设置页（频道无此按钮，
              // 对齐 H5 v-if="!isChannel"）
              if (!_isChannel)
                IconButton(
                  icon: const Icon(Icons.more_horiz, size: 24),
                  color: colors.surfaceText,
                  onPressed: _openSettings,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMessageList(ThemeColors colors) {
    if (_loading && _messages.isEmpty) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.lime),
      );
    }
    if (_error != null && _messages.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(_error!, style: TextStyle(fontSize: 14, color: colors.muted)),
            const SizedBox(height: 12),
            TextButton(
              onPressed: _loadFirstPage,
              child: const Text(
                '点击重试',
                style: TextStyle(color: AppColors.lime),
              ),
            ),
          ],
        ),
      );
    }
    if (_messages.isEmpty) {
      return Center(
        child: Text(
          '暂无消息，发送第一条吧',
          style: TextStyle(fontSize: 14, color: colors.muted),
        ),
      );
    }
    return ListView.builder(
      controller: _scrollCtrl,
      reverse: true, // index 0 渲染在底部：新消息 insert(0) 即"滚到底"
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      itemCount: _messages.length + (_loadingMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == _messages.length) {
          // reverse 列表尾部（顶部）的加载指示
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Center(
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppColors.lime,
                ),
              ),
            ),
          );
        }
        final message = _messages[index];
        // 更旧方向的下一条（reverse：index+1 是更早消息），用于时间分隔判断
        final older = index + 1 < _messages.length
            ? _messages[index + 1]
            : null;
        return _MessageItem(
          message: message,
          older: older,
          conversationType: widget.type.value,
          showReadState: _isPrivate,
          showGroupReadStatus: _isGroup,
          peerMaxReadId: _peerMaxReadId,
          avatarUrl: _avatarUrlFor(message),
          avatarName: _avatarNameFor(message),
          selectionMode: _selectionMode,
          selected: _selectionMode && _selectedKeys.contains(message.key),
          onToggleSelect: _toggleSelected,
          onQuote: _quoteMessage,
          onForward: _forwardMessage,
          onDeleteLocal: _deleteLocalMessage,
          onAddFace: _addFaceFromMessage,
          onEnterMultiSelect: _enterMultiSelect,
          onOpenReadReceipt: _openReadReceipt,
          playingVoiceKey: _playingVoiceKey,
          loadingVoiceKey: _loadingVoiceKey,
          onPlayVoice: (m) {
            final url = m.voicePayload?.url;
            if (url != null && url.isNotEmpty) {
              _togglePlayVoice(m, normalizeFaceUrl(url));
            }
          },
          onPrefetchVoice: _prefetchVoice,
          fileDownloadProgress: _fileDownloadProgress,
          onPreviewImage: _previewImage,
          onPlayVideo: _playVideo,
          onOpenFile: _openFileMessage,
          onRetry: () => _retryMessage(message),
          onRecall: () => _recall(message),
          nameResolver: _resolveUserName,
          onOpenProfile: _openUserProfile,
          onRtcRedial: _redialCallRecord,
        );
      },
    );
  }

  /// 引用回复预览条（输入框上方，可取消）：
  /// 图片/表情引用显示缩略图，其余类型显示文本摘要。
  Widget? _buildReplyPreview(ThemeColors colors) {
    final t = _replyTarget;
    if (t == null) return null;
    final mediaUrl = t.imagePayload?.url ?? t.facePayload?.url ?? '';
    final summary = t.displayText;
    final isLight = Theme.of(context).brightness == Brightness.light;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: isLight ? const Color(0xFFE4E0D8) : colors.card,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(Icons.format_quote, size: 14, color: colors.muted),
          const SizedBox(width: 6),
          if (mediaUrl.isNotEmpty) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: Image.network(
                normalizeFaceUrl(mediaUrl),
                width: 36,
                height: 36,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => SizedBox(
                  width: 36,
                  height: 36,
                  child: Icon(
                    Icons.broken_image_outlined,
                    size: 20,
                    color: colors.muted,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: Text(
              summary,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: colors.muted),
            ),
          ),
          GestureDetector(
            onTap: () => setState(() => _replyTarget = null),
            child: Icon(Icons.close, size: 16, color: colors.muted),
          ),
        ],
      ),
    );
  }

  /// 多选模式批量操作栏（替代输入栏）：已选数量 + 转发/删除/取消。
  Widget _buildMultiSelectBar(ThemeColors colors) {
    return SafeArea(
      top: false,
      child: Container(
        color: colors.surface,
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '已选 ${_selectedKeys.length} 条',
                style: TextStyle(fontSize: 14, color: colors.text),
              ),
            ),
            TextButton(
              onPressed: _selectedKeys.isEmpty ? null : _forwardSelected,
              child: const Text('转发', style: TextStyle(fontSize: 14)),
            ),
            TextButton(
              onPressed: _selectedKeys.isEmpty ? null : _deleteSelected,
              child: const Text(
                '删除',
                style: TextStyle(fontSize: 14, color: Color(0xFFFA5151)),
              ),
            ),
            TextButton(
              onPressed: _exitMultiSelect,
              child: const Text('取消', style: TextStyle(fontSize: 14)),
            ),
          ],
        ),
      ),
    );
  }

  /// 底部输入区：频道为广播订阅，只读不显示输入框。
  Widget _buildInputBar(ThemeColors colors) {
    if (_isChannel) {
      return SafeArea(
        top: false,
        child: Container(
          color: colors.surface,
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 12),
          alignment: Alignment.center,
          child: Text(
            '频道消息仅推送，不支持回复',
            style: TextStyle(fontSize: 13, color: colors.muted),
          ),
        ),
      );
    }
    final isLight = Theme.of(context).brightness == Brightness.light;
    return SafeArea(
      top: false,
      // 面板展开时输入栏紧贴面板（去掉安全区空隙），底部安全区由面板自身处理
      bottom: !_facePanelOpen && !_morePanelOpen,
      child: ListenableBuilder(
        // 背景切换后底端色同步（与背景层同源同刷）
        listenable: ChatBackgroundStore.instance,
        builder: (_, _) => Container(
          // 与聊天背景渐变底端色一致（无缝融入）；深色模式回纯色
          color: isLight
              ? ChatBackgroundStore.instance.bg.gradient.colors.last
              : colors.bg,
          // 底部 10 + SafeArea：保证 home indicator 区域不贴边
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // 引用回复预览条（设了回复目标时显示）
              ?_buildReplyPreview(colors),
              Row(
                children: [
                  // 语音/键盘模式切换（紧凑按钮 + 小间距，输入框尽量宽）
                  _buildModeToggle(colors),
                  const SizedBox(width: 2),
                  Expanded(
                    child: _voiceMode
                        ? HoldToTalkButton(onDone: _onVoiceRecorded)
                        : TextField(
                            controller: _inputCtrl,
                            focusNode: _inputFocus,
                            // 多行自适应增高：1 行起步最多 5 行，
                            // 超出后内部滚动（输入栏不被无限撑高）
                            maxLines: 5,
                            minLines: 1,
                            // 手机端：回车=换行（键盘不收起、发送无闪动，
                            // 发送靠右侧按钮，微信同款）；桌面端：Enter=发送
                            keyboardType: _isMobilePlatform
                                ? TextInputType.multiline
                                : null,
                            textInputAction: _isMobilePlatform
                                ? TextInputAction.newline
                                : TextInputAction.send,
                            onSubmitted: _isMobilePlatform
                                ? null
                                : (_) => unawaited(_send()),
                            // 输入内容变化：刷新发送按钮显隐（有文字→+变发送）
                            onChanged: (_) => setState(() {}),
                            style: TextStyle(fontSize: 15, color: colors.text),
                            decoration: InputDecoration(
                              isDense: true,
                              hintText: '输入消息...',
                              hintStyle: TextStyle(
                                fontSize: 15,
                                color: colors.muted,
                              ),
                              filled: true,
                              // 比输入栏底色略深的灰米色，形成胶囊区分
                              fillColor: isLight
                                  ? const Color(0xFFE4E0D8)
                                  : colors.card,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 10,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(22),
                                borderSide: BorderSide.none,
                              ),
                            ),
                          ),
                  ),
                  const SizedBox(width: 6),
                  // 表情按钮：切换表情面板（emoji 插入输入框 / 图片表情直接发送）
                  IconButton(
                    onPressed: _toggleFacePanel,
                    icon: Icon(
                      Icons.emoji_emotions_outlined,
                      size: 28,
                      color: _facePanelOpen ? AppColors.lime : colors.text,
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
                  const SizedBox(width: 2),
                  // 有文字：+号位变「发送」（微信同款）；无文字：更多（+）入口
                  if (_inputCtrl.text.trim().isNotEmpty && !_voiceMode)
                    _buildSendButton(colors)
                  else
                    // 更多（+）：图片/视频/文件等扩展入口
                    IconButton(
                      onPressed: _toggleMorePanel,
                      icon: Icon(
                        Icons.add_circle_outline,
                        size: 28,
                        color: _morePanelOpen ? AppColors.lime : colors.text,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 发送按钮（输入文字非空时替换 + 号位，微信同款）。
  Widget _buildSendButton(ThemeColors colors) {
    final disabled = _sending;
    return SizedBox(
      height: 36,
      child: TextButton(
        onPressed: disabled ? null : () => unawaited(_send()),
        style: TextButton.styleFrom(
          backgroundColor: disabled ? colors.muted : AppColors.lime,
          foregroundColor: Colors.black87,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          minimumSize: const Size(0, 36),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        ),
        child: Text(
          '发送',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: disabled ? Colors.white : Colors.black87,
          ),
        ),
      ),
    );
  }

  /// 语音/键盘切换按钮（紧凑：去默认点击区冗余，压缩占用宽度）。
  Widget _buildModeToggle(ThemeColors colors) {
    return IconButton(
      onPressed: () {
        FocusScope.of(context).unfocus();
        setState(() => _voiceMode = !_voiceMode);
      },
      icon: Icon(
        _voiceMode ? Icons.keyboard_outlined : Icons.mic_none,
        size: 22,
        color: colors.muted,
      ),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
      visualDensity: VisualDensity.compact,
    );
  }

  /// 切换表情面板展开/收起（展开时收起键盘，输入框保持在面板上方）。
  void _toggleFacePanel() {
    FocusScope.of(context).unfocus();
    setState(() {
      _morePanelOpen = false;
      _facePanelOpen = !_facePanelOpen;
    });
  }

  /// 更多（+）面板：照片/拍摄/视频/文件/红包/转账 网格。
  /// 转账：私聊直接对当前会话；群聊点击后先选成员再转账。
  /// 桌面端宽窗口用 6 列（单聊/群聊均 6 项，恰好一行），
  /// 手机端保持 4 列（两行）。
  Widget _buildMorePanel(ThemeColors colors) {
    final isLight = Theme.of(context).brightness == Brightness.light;
    final panelColor = isLight
        ? ChatBackgroundStore.instance.bg.gradient.colors.last
        : colors.bg;
    final height = MediaQuery.of(context).size.height * 0.32;
    final crossCount = isDesktopLayout(context) ? 6 : 4;
    return Container(
      height: height,
      color: panelColor,
      child: SafeArea(
        top: false,
        child: GridView.count(
          crossAxisCount: crossCount,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
          mainAxisSpacing: 16,
          crossAxisSpacing: 16,
          childAspectRatio: 0.85,
          physics: const NeverScrollableScrollPhysics(),
          children: [
            _buildMoreItem(
              icon: Icons.photo_library_outlined,
              label: '照片',
              color: const Color(0xFFFF7A45),
              onTap: () => _handleSendImage(ImageSource.gallery),
            ),
            _buildMoreItem(
              icon: Icons.photo_camera_outlined,
              label: '拍摄',
              color: const Color(0xFF34C759),
              onTap: () => _handleSendImage(ImageSource.camera),
            ),
            _buildMoreItem(
              icon: Icons.videocam_outlined,
              label: '视频',
              color: const Color(0xFF5AC8FA),
              onTap: _handleSendVideo,
            ),
            _buildMoreItem(
              icon: Icons.insert_drive_file_outlined,
              label: '文件',
              color: const Color(0xFFAF52DE),
              onTap: _handleSendFile,
            ),
            // 红包（私聊/群聊均可发）
            _buildMoreItem(
              icon: Icons.card_giftcard,
              label: '红包',
              color: const Color(0xFFE94B3C),
              onTap: _handleSendRedEnvelope,
            ),
            // 转账（私聊直接转给对方；群聊先选成员再转）
            _buildMoreItem(
              icon: Icons.currency_exchange,
              label: '转账',
              color: const Color(0xFFFF9D2E),
              onTap: _handleSendTransfer,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMoreItem({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(icon, size: 28, color: color),
          ),
          const SizedBox(height: 8),
          Text(
            label,
            style: TextStyle(fontSize: 12, color: context.colors.text),
          ),
        ],
      ),
    );
  }
}

/// 单条消息渲染：时间分隔 + 气泡（含状态角标/已读小字/长按菜单）。
class _MessageItem extends StatelessWidget {
  final ChatMessage message;
  final ChatMessage? older;

  /// 会话类型（ImConversationType.value；频道素材消息的居中/无头像样式用）。
  final int conversationType;

  /// 发送人头像地址（空串时 ImAvatar 走字母色卡兜底）。
  final String avatarUrl;

  /// 发送人名字（色卡取字/配色的稳定 key）。
  final String avatarName;

  /// 是否显示已读小字（私聊）。
  final bool showReadState;

  /// 是否显示群回执小字（群聊自己消息，「N 人已读」点击开详情）。
  final bool showGroupReadStatus;
  final int peerMaxReadId;

  /// 多选模式：整条消息点击切换选中，头像位置显示勾选框。
  final bool selectionMode;

  /// 多选模式：本条是否已选中。
  final bool selected;

  /// 多选模式：点击消息切换选中。
  final ValueChanged<ChatMessage> onToggleSelect;

  /// 引用回复（设回复目标）。
  final ValueChanged<ChatMessage> onQuote;

  /// 转发（打开转发选择器）。
  final ValueChanged<ChatMessage> onForward;

  /// 本地删除（纯本设备）。
  final ValueChanged<ChatMessage> onDeleteLocal;

  /// 添加到表情（图片/表情消息 → 个人收藏）。
  final ValueChanged<ChatMessage> onAddFace;

  /// 进入多选模式。
  final ValueChanged<ChatMessage> onEnterMultiSelect;

  /// 打开群消息回执详情。
  final ValueChanged<ChatMessage> onOpenReadReceipt;

  /// 当前正在播放的语音消息 key（null=无播放）。
  final String? playingVoiceKey;

  /// 正在下载/加载中的语音消息 key（气泡显示转圈）。
  final String? loadingVoiceKey;

  /// 点击语音气泡（播放/停止）。
  final ValueChanged<ChatMessage> onPlayVoice;

  /// 预热语音缓存（气泡渲染时后台调用，内部去重）。
  final ValueChanged<String> onPrefetchVoice;

  /// 文件消息下载进度：消息 key → 0~1（卡片内进度条）。
  final Map<String, double> fileDownloadProgress;

  /// 点击图片气泡（全屏预览原图）。
  final ValueChanged<String> onPreviewImage;

  /// 点击视频气泡（全屏播放）。
  final void Function(String url, String coverUrl) onPlayVideo;

  /// 点击文件气泡（图片扩展名走预览，否则下载打开）。
  final ValueChanged<ChatMessage> onOpenFile;
  final VoidCallback onRetry;
  final VoidCallback onRecall;

  /// 系统提示人名解析（群广播事件 mention 渲染用）。
  final String Function(int userId) nameResolver;

  /// 点击头像 / 系统提示 @人名 → 跳用户资料页。
  final ValueChanged<int> onOpenProfile;

  /// 点击私聊通话记录气泡 → 按原通话的媒体类型重拨。
  final ValueChanged<RtcCallPayload> onRtcRedial;

  const _MessageItem({
    required this.message,
    required this.older,
    required this.conversationType,
    required this.avatarUrl,
    required this.avatarName,
    required this.showReadState,
    required this.showGroupReadStatus,
    required this.peerMaxReadId,
    required this.selectionMode,
    required this.selected,
    required this.onToggleSelect,
    required this.onQuote,
    required this.onForward,
    required this.onDeleteLocal,
    required this.onAddFace,
    required this.onEnterMultiSelect,
    required this.onOpenReadReceipt,
    required this.playingVoiceKey,
    required this.loadingVoiceKey,
    required this.onPlayVoice,
    required this.onPrefetchVoice,
    required this.fileDownloadProgress,
    required this.onPreviewImage,
    required this.onPlayVideo,
    required this.onOpenFile,
    required this.onRetry,
    required this.onRecall,
    required this.nameResolver,
    required this.onOpenProfile,
    required this.onRtcRedial,
  });

  /// 与更旧一条间隔超过 5 分钟才显示时间分隔。
  bool get _showTimeDivider {
    final a = message.sendTime;
    final b = older?.sendTime;
    if (a == null || b == null) return true;
    return a.difference(b).inMinutes.abs() > 5;
  }

  /// 时间戳文案（微信风格）：今天 14:30 / 昨天 14:30 / 星期二 14:30 /
  /// 3月5日 14:30 / 2024年3月5日 14:30。
  String _formatTime(DateTime t) {
    final hhmm =
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(t.year, t.month, t.day);
    final daysDiff = today.difference(day).inDays;
    if (daysDiff <= 0) return hhmm; // 今天（含未来时间容错）
    if (daysDiff == 1) return '昨天 $hhmm';
    if (daysDiff < 7) {
      // 本周内按星期（周一为一周起点，与微信一致）
      const weeks = ['星期一', '星期二', '星期三', '星期四', '星期五', '星期六', '星期日'];
      final idx = (t.weekday - 1) % 7;
      return '${weeks[idx]} $hhmm';
    }
    if (t.year == now.year) return '${t.month}月${t.day}日 $hhmm';
    return '${t.year}年${t.month}月${t.day}日 $hhmm';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final children = <Widget>[
      if (_showTimeDivider && message.sendTime != null)
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 6),
          child: Center(
            child: Text(
              _formatTime(message.sendTime!.toLocal()),
              style: TextStyle(fontSize: 11, color: colors.muted),
            ),
          ),
        ),
      if (message.isCenteredNotice)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Center(
            child: _SystemTipText(
              message: message,
              nameResolver: nameResolver,
              colors: colors,
              dark: Theme.of(context).brightness == Brightness.dark,
              onMentionTap: onOpenProfile,
            ),
          ),
        )
      else
        _buildBubble(context, colors),
    ];
    return Column(children: children);
  }

  Widget _buildBubble(BuildContext context, ThemeColors colors) {
    final isSelf = message.isSelf;
    final sending = message.status == ChatMessageStatus.sending;
    final failed = message.status == ChatMessageStatus.failed;

    // 已读小字（仅私聊自己的已确认消息）
    Widget? readState;
    if (showReadState && isSelf && message.id != null) {
      final read = message.id! <= peerMaxReadId;
      readState = Padding(
        padding: const EdgeInsets.only(top: 2, right: 4),
        child: Text(
          read ? '已读' : '未读',
          style: TextStyle(fontSize: 10, color: colors.muted),
        ),
      );
    }

    // 气泡内容按消息类型分发：红包/转账卡片 / 私聊通话记录 / 语音条 / 表情大图 /
    // 图片 / 视频 / 文件 / 名片 / 频道素材 / 文本
    Widget content;
    final redEnvelope = message.redEnvelopePayload;
    final transferMsg = message.transferPayload;
    if (redEnvelope != null) {
      // 红包卡片（文本消息 content 内嵌红包业务负载）
      content = RedEnvelopeCard(data: redEnvelope, isFromSelf: isSelf);
    } else if (transferMsg != null) {
      content = TransferCard(data: transferMsg, isFromSelf: isSelf);
    } else if (message.isPrivateRtcCallEnd) {
      // 私聊通话结束：电话气泡（phone 图标 + 视角文案），点击重拨
      //（多选模式点击切换选中，不重拨——对齐 H5 onRtcRedial 的 selectMode 判断）
      final rtc = message.rtcCallPayload!;
      content = GestureDetector(
        onTap: selectionMode ? null : () => onRtcRedial(rtc),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              rtc.isVideo ? Icons.videocam_outlined : Icons.call,
              size: 17,
              color: isSelf ? Colors.black : colors.muted,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                // 本端被动收尾的通话（其他设备接听）：显示归属文案
                // 而非服务端统一下发的「通话时长 xx:xx」
                RtcCallMarks.isOtherDeviceAccepted(rtc.room)
                    ? '已在其他设备接听'
                    : rtc.privateBubbleText(
                        AuthManager.instance.userId ?? 0),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                // 与普通文本气泡同口径：自己绿底黑字，对方跟主题正文色
                style: TextStyle(
                  fontSize: 13,
                  color: isSelf ? Colors.black : colors.text,
                ),
              ),
            ),
          ],
        ),
      );
    } else if (message.type == ChatMsgType.voice &&
        message.voicePayload != null) {
      // 渲染即后台预热缓存（内部去重），点击时命中即秒播
      final vUrl = normalizeFaceUrl(message.voicePayload!.url);
      if (vUrl.isNotEmpty) onPrefetchVoice(vUrl);
      content = _VoiceBubbleBody(
        payload: message.voicePayload!,
        playing: playingVoiceKey == message.key,
        loading: loadingVoiceKey == message.key,
        selfColor: isSelf,
        onTap: () => onPlayVoice(message),
      );
    } else if (message.type == ChatMsgType.face &&
        message.facePayload != null) {
      content = _FaceBubbleBody(
        payload: message.facePayload!,
        loading: sending,
      );
    } else if (message.type == ChatMsgType.image &&
        message.imagePayload != null) {
      // 上传中（progress != null）禁止预览；failed 时让外层气泡的
      // 重试逻辑接手（内层手势会赢得竞争，必须置 null）
      final imgPayload = message.imagePayload!;
      content = GestureDetector(
        onTap: (message.progress == null && !failed)
            ? () => onPreviewImage(imgPayload.url)
            : null,
        child: _ImageBubbleBody(
          payload: imgPayload,
          progress: message.progress,
        ),
      );
    } else if (message.type == ChatMsgType.video &&
        message.videoPayload != null) {
      final videoPayload = message.videoPayload!;
      content = GestureDetector(
        onTap: (message.progress == null && !failed)
            ? () => onPlayVideo(videoPayload.url, videoPayload.coverUrl)
            : null,
        child: _VideoBubbleBody(
          payload: videoPayload,
          progress: message.progress,
        ),
      );
    } else if (message.type == ChatMsgType.file &&
        message.filePayload != null) {
      // 上传中禁止点击；下载中由 _openFileMessage 内部去重
      content = GestureDetector(
        onTap: (message.progress == null && !failed)
            ? () => onOpenFile(message)
            : null,
        child: _FileBubbleBody(
          payload: message.filePayload!,
          progress: message.progress,
          downloadProgress: fileDownloadProgress[message.key],
        ),
      );
    } else if (message.type == ChatMsgType.card &&
        message.cardPayload != null) {
      final card = message.cardPayload!;
      // 名片气泡：点击群名片→群设置页（只读兜底），个人名片→用户资料页
      content = GestureDetector(
        onTap: card.isGroupCard
            ? () => showPanelPage(
                context,
                GroupSettingsPage(groupId: card.targetId),
              )
            : () => onOpenProfile(card.targetId),
        child: _CardBubbleBody(payload: card),
      );
    } else if (message.type == ChatMsgType.material &&
        message.materialPayload != null) {
      // 频道素材气泡：点击 url 优先（复制外链），否则按 materialId 进素材详情
      //（对齐 H5 handleMaterialClick）
      final m = message.materialPayload!;
      content = GestureDetector(
        onTap: selectionMode
            ? null
            : () {
                if (m.url.isNotEmpty) {
                  Clipboard.setData(ClipboardData(text: m.url));
                  ScaffoldMessenger.of(context)
                    ..hideCurrentSnackBar()
                    ..showSnackBar(
                      const SnackBar(content: Text('链接已复制，请在浏览器打开')),
                    );
                  return;
                }
                if (m.materialId > 0) {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => MaterialDetailPage(id: m.materialId),
                    ),
                  );
                }
              },
        child: _MaterialBubbleBody(payload: m),
      );
    } else {
      content = Text(
        message.displayText,
        style: TextStyle(
          fontSize: 15,
          height: 1.35,
          color: isSelf ? Colors.black : colors.text,
        ),
      );
    }

    final isVoice = message.type == ChatMsgType.voice;
    // 表情/图片/视频/频道素材/红包转账卡片为 plain 气泡（对齐 H5）：
    // 不加背景色，直接透出会话背景（红包卡片自带橙底）
    final isPlainMedia =
        redEnvelope != null ||
        transferMsg != null ||
        message.type == ChatMsgType.face ||
        message.type == ChatMsgType.image ||
        message.type == ChatMsgType.video ||
        message.type == ChatMsgType.material;

    // 引用块：被引用消息摘要显示在气泡内容上方（纯媒体大图除外）
    final quote = message.quotePayload;
    if (quote != null && !isPlainMedia) {
      content = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _QuoteBlock(quote: quote),
          const SizedBox(height: 4),
          content,
        ],
      );
    }

    final bubble = GestureDetector(
      // 多选模式整条点击切换选中；失败点击重试；语音整条点击播放
      onTap: failed
          ? onRetry
          : (selectionMode
                ? () => onToggleSelect(message)
                : (isVoice ? () => onPlayVoice(message) : null)),
      // 长按菜单仅移动端；桌面端统一用右键（见 onSecondaryTapUp）
      onLongPress:
          message.operable && !selectionMode && !isDesktopLayout(context)
          ? () => _showActions(context)
          : null,
      // 桌面端鼠标右键：菜单出现在光标处（对齐微信 PC 右键消息）
      onSecondaryTapUp: message.operable && !selectionMode
          ? (d) => _showActions(context, menuPosition: d.globalPosition)
          : null,
      // 语音条整条气泡（含内边距空白）都要可点；其余类型保持默认，
      // 避免吞掉页面级点击（点空白收键盘）
      behavior: isVoice ? HitTestBehavior.opaque : HitTestBehavior.deferToChild,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 260),
        padding:
            (redEnvelope != null ||
                transferMsg != null ||
                message.type == ChatMsgType.face ||
                message.type == ChatMsgType.image ||
                message.type == ChatMsgType.video ||
                message.type == ChatMsgType.material)
            ? EdgeInsets
                  .zero // 红包转账卡片/表情/图片/视频/频道素材大图不加内边距
            : const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: isPlainMedia ? null : (isSelf ? AppColors.lime : colors.card),
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(12),
            topRight: const Radius.circular(12),
            bottomLeft: Radius.circular(isSelf ? 12 : 4),
            bottomRight: Radius.circular(isSelf ? 4 : 12),
          ),
        ),
        child: content,
      ),
    );

    // 群回执小字（自己发的回执消息：全部已读 / N 人已读 / 未读，点击开详情）
    Widget? groupReceipt;
    if (showGroupReadStatus &&
        isSelf &&
        message.id != null &&
        message.receiptStatus != 0) {
      final label = message.receiptStatus == 2
          ? '全部已读'
          : (message.readCount > 0 ? '${message.readCount} 人已读' : '未读');
      groupReceipt = GestureDetector(
        onTap: () => onOpenReadReceipt(message),
        child: Padding(
          padding: const EdgeInsets.only(top: 2, right: 4),
          child: Text(
            label,
            style: TextStyle(fontSize: 10, color: colors.muted),
          ),
        ),
      );
    }

    // 头像贴行两侧（微信风格：自己头像在右、对方在左，与气泡顶部对齐）。
    // 多选模式：头像位置换成勾选框（对齐 H5「头像变勾选框」）。
    final avatar = selectionMode
        ? GestureDetector(
            onTap: () => onToggleSelect(message),
            child: Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: selected ? AppColors.lime : null,
                border: Border.all(
                  color: selected ? AppColors.lime : colors.muted,
                ),
              ),
              child: selected
                  ? const Icon(Icons.check, size: 24, color: Colors.black)
                  : null,
            ),
          )
        : GestureDetector(
            onTap: () => onOpenProfile(message.senderId),
            child: ImAvatar(src: avatarUrl, name: avatarName, size: 40),
          );

    // 频道素材消息（对齐 H5 isChannelMaterial）：无头像、居中展示、无状态角标
    final isChannelMaterial =
        conversationType == ImConversationType.channel.value &&
        message.type == ChatMsgType.material;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: isChannelMaterial
            ? MainAxisAlignment.center
            : (isSelf ? MainAxisAlignment.end : MainAxisAlignment.start),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!isSelf && !isChannelMaterial) avatar,
          if (isSelf && !isChannelMaterial)
            ..._buildStateIcon(colors, sending, failed),
          Flexible(
            child: Padding(
              // 头像与气泡的间距（两侧对称 8）
              padding: isChannelMaterial
                  ? EdgeInsets.zero
                  : EdgeInsets.only(
                      left: isSelf ? 0 : 8,
                      right: isSelf ? 8 : 0,
                    ),
              child: Column(
                crossAxisAlignment: isSelf
                    ? CrossAxisAlignment.end
                    : CrossAxisAlignment.start,
                children: [bubble, ?readState, ?groupReceipt],
              ),
            ),
          ),
          if (isSelf && !isChannelMaterial) avatar,
          if (!isSelf && !isChannelMaterial)
            ..._buildStateIcon(colors, sending, failed),
        ],
      ),
    );
  }

  /// 状态角标：sending 转圈；failed 红色感叹号（可点击重试）。
  List<Widget> _buildStateIcon(ThemeColors colors, bool sending, bool failed) {
    if (sending) {
      return const [
        Padding(
          padding: EdgeInsets.only(right: 6),
          child: SizedBox(
            width: 12,
            height: 12,
            child: CircularProgressIndicator(strokeWidth: 1.5),
          ),
        ),
      ];
    }
    if (failed) {
      return [
        Padding(
          padding: const EdgeInsets.only(right: 6),
          child: GestureDetector(
            onTap: onRetry,
            child: Icon(
              Icons.error_outline,
              size: 16,
              color: Colors.red.shade600,
            ),
          ),
        ),
      ];
    }
    return const [];
  }

  /// 长按菜单（对齐 H5 message-action-sheet：菜单项逐条动态计算，
  /// 纯函数判断——引用/复制/转发/撤回/复制文件链接/加表情/多选/删除）。
  void _showActions(BuildContext context, {Offset? menuPosition}) {
    HapticFeedback.lightImpact();

    final recallable = message.canRecall();
    final forwardable = message.operable; // 有 id + 正常类型 + 已确认
    final isFile = message.type == ChatMsgType.file;
    final isImage = message.type == ChatMsgType.image;
    final isMediaFace =
        message.type == ChatMsgType.image || message.type == ChatMsgType.face;

    // 删除仅对「不可撤回」的消息显示（对齐 H5：自己发的过期消息 / 别人发的）
    final deletable = !recallable;

    // 菜单项（文本色/点击回调）
    final items = <(IconData, String, Color?, VoidCallback)>[
      if (isImage)
        (Icons.save_outlined, '保存图片', null, () => _saveImage(context)),
      if (forwardable) (Icons.format_quote, '引用', null, () => onQuote(message)),
      if (message.type == ChatMsgType.text)
        (
          Icons.content_copy,
          '复制',
          null,
          () => Clipboard.setData(ClipboardData(text: message.displayText)),
        ),
      if (forwardable)
        (Icons.shortcut_outlined, '转发', null, () => onForward(message)),
      if (recallable) (Icons.undo, '撤回', null, () => onRecall()),
      if (isFile)
        (
          Icons.link,
          '复制文件链接',
          null,
          () {
            final url = message.filePayload?.url ?? '';
            if (url.isEmpty) return;
            Clipboard.setData(ClipboardData(text: normalizeFaceUrl(url)));
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(const SnackBar(content: Text('链接已复制')));
          },
        ),
      if (isMediaFace)
        (
          Icons.emoji_emotions_outlined,
          '添加到表情',
          null,
          () => onAddFace(message),
        ),
      if (forwardable)
        (Icons.checklist, '多选', null, () => onEnterMultiSelect(message)),
      if (deletable)
        (Icons.delete_outline, '删除', Colors.red, () => onDeleteLocal(message)),
    ];

    if (items.isEmpty) return;

    // 桌面端右键：菜单出现在鼠标处（showMenu 原生上下文菜单）；
    // 移动端长按 / 桌面长按：保持底部弹层
    if (isDesktopLayout(context) && menuPosition != null) {
      final overlay =
          Overlay.of(context).context.findRenderObject() as RenderBox;
      final relative = RelativeRect.fromRect(
        Rect.fromPoints(
          overlay.globalToLocal(menuPosition),
          overlay.globalToLocal(menuPosition),
        ),
        Offset.zero & overlay.size,
      );
      showMenu<void>(
        context: context,
        position: relative,
        color: context.colors.card,
        menuPadding: EdgeInsets.zero,
        popUpAnimationStyle: const AnimationStyle(duration: Duration.zero),
        items: [
          for (final (icon, label, color, action) in items)
            PopupMenuItem<void>(
              height: 44,
              onTap: action,
              child: Row(
                children: [
                  Icon(icon, size: 20, color: color ?? context.colors.muted),
                  const SizedBox(width: 10),
                  Text(label, style: TextStyle(fontSize: 14, color: color)),
                ],
              ),
            ),
        ],
      );
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.colors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (icon, label, color, action) in items)
              ListTile(
                leading: Icon(
                  icon,
                  size: 22,
                  color: color ?? context.colors.text,
                ),
                title: Text(
                  label,
                  style: TextStyle(fontSize: 15, color: color),
                ),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  action();
                },
              ),
          ],
        ),
      ),
    );
  }

  /// 保存图片消息（复用顶层 [_saveImageToGalleryOrDisk]）。
  Future<void> _saveImage(BuildContext context) => _saveImageToGalleryOrDisk(
    context,
    normalizeFaceUrl(message.imagePayload?.url ?? ''),
  );
}

/// 保存图片到本地：
/// - 移动端：下载后存入系统相册（image_gallery_saver）；
/// - 桌面端：存到「文稿/IM 图片」目录并 toast 提示完整路径。
/// 供气泡菜单与全屏预览页共用。
Future<void> _saveImageToGalleryOrDisk(BuildContext context, String url) async {
  if (url.isEmpty) return;
  final messenger = ScaffoldMessenger.of(context);
  void toast(String text) => messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
  // 桌面/移动分流需在 await 前取（避免 async gap 后用 context）
  final desktop = isDesktopLayout(context);
  try {
    final res = await Dio().get<List<int>>(
      url,
      options: Options(responseType: ResponseType.bytes),
    );
    final bytes = Uint8List.fromList(res.data ?? const []);
    if (bytes.isEmpty) throw '图片下载失败';
    final name = 'IM_${DateTime.now().millisecondsSinceEpoch}.jpg';
    if (desktop) {
      // 桌面端：原生「另存为」对话框，用户自选保存位置；
      // file_picker 8.3.7 的 macOS saveFile 只返回路径不写文件，需自己落盘
      final path = await FilePicker.platform.saveFile(
        fileName: name,
        type: FileType.image,
      );
      if (path == null) return; // 用户取消
      await File(path).writeAsBytes(bytes);
      toast('图片已保存到 $path');
    } else {
      final result = await ImageGallerySaver.saveImage(
        bytes,
        quality: 100,
        name: name,
      );
      final ok = result is Map && result['isSuccess'] == true;
      toast(
        ok
            ? '已保存到相册'
            : '保存失败：${result is Map ? (result['errorMessage'] ?? '') : ''}',
      );
    }
  } catch (e) {
    toast('保存失败：$e');
  }
}

/// 语音气泡体：宽度按时长线性映射（80 + duration×10，封顶 220），
/// 喇叭图标 + 时长文本；点击播放/停止（对应 H5 message-bubble 语音条）。
/// [loading]：语音下载/加载中，图标位显示转圈。
class _VoiceBubbleBody extends StatelessWidget {
  final VoicePayload payload;
  final bool playing;
  final bool loading;
  final bool selfColor;
  final VoidCallback onTap;

  const _VoiceBubbleBody({
    required this.payload,
    required this.playing,
    required this.loading,
    required this.selfColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final width = (80 + payload.duration * 10).clamp(80, 220).toDouble();
    final fg = selfColor ? Colors.black : context.colors.text;
    // 图标位：加载中转圈 > 播放中波形 > 默认播放三角
    Widget iconOf(Color color) => loading
        ? SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2, color: color),
          )
        : Icon(playing ? Icons.graphic_eq : Icons.play_arrow, color: color);
    return GestureDetector(
      onTap: onTap,
      // 整条语音条（图标/文字/之间空白）均可点，而非只有图标处响应
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: width,
        height: 26,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            // 左侧图标（对方消息）/右侧图标（自己消息，保持喇叭朝向聊天方）
            if (!selfColor) iconOf(context.colors.muted),
            Text(
              '${payload.duration}"',
              style: TextStyle(fontSize: 14, color: fg),
            ),
            if (selfColor) iconOf(Colors.black),
          ],
        ),
      ),
    );
  }
}

/// 表情气泡体：大图等比显示（约 120px），加载失败降级显示 [表情名] 文本。
class _FaceBubbleBody extends StatelessWidget {
  final FacePayload payload;
  final bool loading;

  const _FaceBubbleBody({required this.payload, required this.loading});

  @override
  Widget build(BuildContext context) {
    // 等比：限制最大边 120
    var w = payload.width.toDouble();
    var h = payload.height.toDouble();
    if (w <= 0 || h <= 0) {
      w = 120;
      h = 120;
    } else if (w > h) {
      h = h * 120 / w;
      w = 120;
    } else {
      w = w * 120 / h;
      h = 120;
    }
    final url = normalizeFaceUrl(payload.url);
    return SizedBox(
      width: w,
      height: h,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.network(
              url,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => Container(
                alignment: Alignment.center,
                color: context.colors.divider,
                child: Text(
                  payload.name.isNotEmpty ? '[${payload.name}]' : '[表情]',
                  style: TextStyle(fontSize: 12, color: context.colors.muted),
                ),
              ),
            ),
          ),
          if (loading)
            Container(
              color: Colors.black26,
              child: const Center(
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 判断是否为本地文件路径（上传期间 url 为本地路径，用 Image.file 预览）。
bool _isLocalPath(String url) =>
    url.startsWith('/') || url.startsWith('file://') || !url.startsWith('http');

/// 图片扩展名（对齐 H5 IMAGE_FILE_EXTENSIONS）：文件消息 URL 命中则走全屏预览而非下载打开。
const List<String> _imageFileExtensions = [
  'bmp',
  'gif',
  'jpeg',
  'jpg',
  'png',
  'webp',
];

/// URL 是否指向图片（按路径后缀判断，忽略 query/fragment）。
bool _isImageFileUrl(String url) {
  final path = url.toLowerCase().split('#').first.split('?').first;
  return _imageFileExtensions.any(path.endsWith);
}

/// 相对路径拼接 CDN 域名（对齐 H5 staticUrl；完整 URL 原样返回）。
String _staticUrl(String url) {
  var u = normalizeFaceUrl(url);
  if (u.isEmpty || u.startsWith('http')) return u;
  return '${ApiClient.baseUrl}${u.startsWith('/') ? '' : '/'}$u';
}

/// 文件大小格式化（对齐 H5 formatFileSize：/1024 进制 + 两位小数）。
String _formatFileSize(int size) {
  if (size <= 0) return '';
  const units = ['B', 'KB', 'MB', 'GB'];
  var s = size.toDouble();
  var i = 0;
  while (s >= 1024 && i < units.length - 1) {
    s /= 1024;
    i++;
  }
  return i == 0 ? '${size}B' : '${s.toStringAsFixed(2)}${units[i]}';
}

/// 图片气泡体：等比显示（最大边 ~200），本地路径用 Image.file，远程用 Image.network；
/// 上传中覆盖进度条。列表取图顺序 thumbnailUrl || url（缩略图优先省流量）。
class _ImageBubbleBody extends StatelessWidget {
  final ImagePayload payload;
  final double? progress;

  const _ImageBubbleBody({required this.payload, required this.progress});

  @override
  Widget build(BuildContext context) {
    var w = payload.width.toDouble();
    var h = payload.height.toDouble();
    if (w <= 0 || h <= 0) {
      w = 200;
      h = 200;
    } else if (w > h) {
      h = h * 200 / w;
      w = 200;
    } else {
      w = w * 200 / h;
      h = 200;
    }
    // 缩略图优先（对齐 H5 getImageUrl：thumbnailUrl || url）
    final url = normalizeFaceUrl(
      payload.thumbnailUrl.isNotEmpty ? payload.thumbnailUrl : payload.url,
    );
    final img = _isLocalPath(url)
        ? Image.file(File(url), fit: BoxFit.cover)
        : Image.network(
            url,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) {
              return Container(
                color: context.colors.divider,
                alignment: Alignment.center,
                child: Text(
                  '[图片]',
                  style: TextStyle(fontSize: 12, color: context.colors.muted),
                ),
              );
            },
          );
    return SizedBox(
      width: w,
      height: h,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ClipRRect(borderRadius: BorderRadius.circular(12), child: img),
          if (progress != null) _buildProgressOverlay(progress!),
        ],
      ),
    );
  }
}

/// 视频气泡体：显示封面图（本地/远程）+ 播放按钮 + 时长；上传中覆盖进度条。
class _VideoBubbleBody extends StatelessWidget {
  final VideoPayload payload;
  final double? progress;

  const _VideoBubbleBody({required this.payload, required this.progress});

  @override
  Widget build(BuildContext context) {
    var w = payload.width.toDouble();
    var h = payload.height.toDouble();
    if (w <= 0 || h <= 0) {
      w = 200;
      h = 150;
    } else if (w > h) {
      h = h * 200 / w;
      w = 200;
    } else {
      w = w * 150 / h;
      h = 150;
    }
    final cover = payload.coverUrl;
    Widget coverImg;
    if (cover.isEmpty) {
      coverImg = Container(
        color: Colors.black87,
        alignment: Alignment.center,
        child: const Icon(
          Icons.play_circle_fill,
          size: 48,
          color: Colors.white70,
        ),
      );
    } else if (_isLocalPath(cover)) {
      coverImg = Image.file(File(cover), fit: BoxFit.cover);
    } else {
      coverImg = Image.network(
        normalizeFaceUrl(cover),
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) {
          return Container(
            color: Colors.black87,
            alignment: Alignment.center,
            child: const Icon(
              Icons.play_circle_fill,
              size: 48,
              color: Colors.white70,
            ),
          );
        },
      );
    }
    final dur = payload.duration;
    final durText = dur > 0
        ? '${dur ~/ 60}:${(dur % 60).toString().padLeft(2, '0')}'
        : '';
    return SizedBox(
      width: w,
      height: h,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ClipRRect(borderRadius: BorderRadius.circular(12), child: coverImg),
          const Center(
            child: Icon(Icons.play_circle_fill, size: 44, color: Colors.white),
          ),
          if (durText.isNotEmpty)
            Positioned(
              right: 8,
              bottom: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  durText,
                  style: const TextStyle(color: Colors.white, fontSize: 11),
                ),
              ),
            ),
          if (progress != null) _buildProgressOverlay(progress!),
        ],
      ),
    );
  }
}

/// 名片气泡（对齐 H5 card-message）：头像 + 名称 + 「群名片/个人名片」标签；
/// 群名片附成员数。宽度与文件卡片一致。
class _CardBubbleBody extends StatelessWidget {
  final CardPayload payload;

  const _CardBubbleBody({required this.payload});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final subtitle = payload.isGroupCard
        ? '群名片：${payload.memberCount}人'
        : '个人名片';
    return SizedBox(
      width: 220,
      child: Row(
        children: [
          ImAvatar(src: payload.avatar, name: payload.name, size: 42),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  payload.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: colors.text,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: colors.muted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 频道素材气泡体（对齐 H5 material-bubble 频道分支）：
/// 封面大图（宽满/高110）+ 标题；plain 透出背景，点击进详情/复制外链。
class _MaterialBubbleBody extends StatelessWidget {
  final MaterialPayload payload;

  const _MaterialBubbleBody({required this.payload});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final cover = normalizeFaceUrl(payload.coverUrl);
    return SizedBox(
      width: 230,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (cover.isNotEmpty)
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: Image.network(
                cover,
                width: double.infinity,
                height: 110,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const SizedBox(height: 110),
              ),
            ),
          if (cover.isNotEmpty) const SizedBox(height: 6),
          Text(
            payload.title.isEmpty ? '频道消息' : payload.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 15,
              height: 1.35,
              fontWeight: FontWeight.w600,
              color: colors.text,
            ),
          ),
        ],
      ),
    );
  }
}

/// 文件气泡体：文件图标 + 文件名 + 大小 + 底部状态行（点击查看文件 /
/// 上传中 xx% / 下载中 xx%，对齐 H5 文件卡片）；进度条上传/下载复用。
class _FileBubbleBody extends StatelessWidget {
  final FilePayload payload;

  /// 上传进度（null=非上传中）。
  final double? progress;

  /// 下载进度（null=非下载中）。
  final double? downloadProgress;

  const _FileBubbleBody({
    required this.payload,
    required this.progress,
    required this.downloadProgress,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final uploading = progress != null;
    final downloading = downloadProgress != null;
    // 底部状态文案（对齐 H5：点击查看文件 / 上传中 xx%）
    final String statusText;
    if (uploading) {
      statusText = '上传中 ${(progress! * 100).round()}%';
    } else if (downloading) {
      statusText = '下载中 ${(downloadProgress! * 100).round()}%';
    } else {
      statusText = '点击查看文件';
    }
    final barValue = uploading
        ? progress!.clamp(0.0, 1.0)
        : downloading
        ? downloadProgress!.clamp(0.0, 1.0)
        : null;
    return SizedBox(
      width: 240,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: const Color(0xFFAF52DE).withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.insert_drive_file,
                  size: 24,
                  color: Color(0xFFAF52DE),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      payload.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        color: colors.text,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _formatFileSize(payload.size),
                      style: TextStyle(fontSize: 11, color: colors.muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // 底部状态行：分隔线 + 文案（+进度条）
          Container(
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(color: colors.divider, width: 0.5),
              ),
            ),
            padding: const EdgeInsets.only(top: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  statusText,
                  style: TextStyle(fontSize: 11, color: colors.muted),
                ),
                if (barValue != null) ...[
                  const SizedBox(height: 4),
                  LinearProgressIndicator(
                    value: barValue,
                    minHeight: 3,
                    backgroundColor: colors.divider,
                    valueColor: const AlwaysStoppedAnimation<Color>(
                      AppColors.lime,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 上传进度遮罩（图片/视频气泡覆盖在底部的进度条）。
Widget _buildProgressOverlay(double progress) {
  return Positioned(
    left: 0,
    right: 0,
    bottom: 0,
    child: LinearProgressIndicator(
      value: progress.clamp(0.0, 1.0),
      minHeight: 3,
      backgroundColor: Colors.black26,
      valueColor: const AlwaysStoppedAnimation<Color>(AppColors.lime),
    ),
  );
}

/// 图片全屏预览页（对齐微信图片查看手势）：
/// - 左右滑动切换本会话其他图片（PageView + PhotoView 共存）
/// - 下滑收起：未放大或已到边界时，垂直拖动图片跟手位移、背景渐透明，
///   松手超过位移/速度阈值即关闭，否则弹回（PhotoViewGestureDetectorScope
///   让 photo_view 在图片到达边界时让出垂直手势）
/// - 双击放大/双指缩放（PhotoView 内置）
class _ImageViewerPage extends StatefulWidget {
  final List<String> urls;
  final int initialIndex;

  const _ImageViewerPage({required this.urls, this.initialIndex = 0});

  @override
  State<_ImageViewerPage> createState() => _ImageViewerPageState();
}

class _ImageViewerPageState extends State<_ImageViewerPage> {
  late final PageController _pageCtrl;
  late int _index;

  /// 下滑位移（跟手）：> 0 向下拖动中
  double _dragDy = 0;

  /// 滚轮切页去抖时间点（触摸板惯性滚动合并为一次切页）。
  DateTime? _lastWheelAt;

  /// 每页缩放状态控制器缓存（桌面端双击放大/复位用；翻页时旧页复位）。
  final Map<int, PhotoViewScaleStateController> _scaleCtrls = {};

  /// 桌面端：当前页是否处于放大状态。未放大时禁用 photo_view 手势，
  /// 鼠标拖拽整个屏幕区域直接切页/收起（避免手势竞技场难以触发）；
  /// 放大后恢复 photo_view 手势（平移看局部，拖到边界让出收起）。
  bool _zoomed = false;

  PhotoViewScaleStateController _scaleCtrlOf(int i) =>
      _scaleCtrls.putIfAbsent(i, () => PhotoViewScaleStateController());

  /// 桌面端双击：未放大 → 放大；已放大 → 复位（photo_view 手势禁用时
  /// 内置双击不可用，此处经 scaleStateController 直接切换）。
  void _onDesktopDoubleTap() {
    final ctrl = _scaleCtrls[_index];
    if (ctrl == null) return;
    ctrl.scaleState = _zoomed
        ? PhotoViewScaleState.initial
        : PhotoViewScaleState.zoomedIn;
  }

  /// 切页（键盘/滚轮共用）：范围钳制 + 平滑动画。
  void _goToPage(int i) {
    final target = i.clamp(0, widget.urls.length - 1);
    if (target == _index) return;
    _pageCtrl.animateToPage(
      target,
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
    );
  }

  /// 桌面端键盘：←/→ 切上一张/下一张，ESC 关闭（微信 PC 同款）。
  KeyEventResult _onDesktopKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || event is KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      _goToPage(_index - 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _goToPage(_index + 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      Navigator.of(context).pop();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// 桌面端滚轮：上滚上一张/下滚下一张（触摸板惯性 120ms 去抖）。
  void _onWheel(PointerScrollEvent e) {
    final now = DateTime.now();
    final last = _lastWheelAt;
    if (last != null && now.difference(last).inMilliseconds < 120) return;
    _lastWheelAt = now;
    _goToPage(e.delta.dy > 0 ? _index + 1 : _index - 1);
  }

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex.clamp(0, widget.urls.length - 1);
    _pageCtrl = PageController(initialPage: _index);
  }

  @override
  void dispose() {
    _pageCtrl.dispose();
    super.dispose();
  }

  void _onVerticalDragUpdate(DragUpdateDetails d) {
    final dy = _dragDy + d.delta.dy;
    // 只跟手向下（向上拖交给图片 pan/边界逻辑）
    setState(() => _dragDy = dy < 0 ? 0 : dy);
  }

  void _onVerticalDragEnd(DragEndDetails d) {
    // 位移或下滑速度超阈值 → 收起；否则弹回
    if (_dragDy > 120 || (d.primaryVelocity ?? 0) > 700) {
      Navigator.of(context).pop();
      return;
    }
    if (_dragDy != 0) setState(() => _dragDy = 0);
  }

  @override
  Widget build(BuildContext context) {
    // 下滑时背景渐透明（路由 opaque:false 透出聊天页）
    final bgAlpha = (1 - _dragDy / 480).clamp(0.1, 1.0);
    final desktop = isDesktopLayout(context);
    Widget pages = GestureDetector(
      // 整屏命中：图片周围黑边区域也可拖拽切页/收起
      behavior: HitTestBehavior.opaque,
      onDoubleTap: desktop ? _onDesktopDoubleTap : null,
      onVerticalDragUpdate: _onVerticalDragUpdate,
      onVerticalDragEnd: _onVerticalDragEnd,
      child: Transform.translate(
        offset: Offset(0, _dragDy),
        child: ScrollConfiguration(
          // 桌面端允许鼠标按住拖拽切页/收起（默认 ScrollBehavior 不含 mouse）
          behavior: ScrollConfiguration.of(context).copyWith(
            dragDevices: PointerDeviceKind.values.toSet(),
          ),
          child: PageView.builder(
            controller: _pageCtrl,
            itemCount: widget.urls.length,
            onPageChanged: (i) {
              // 切页：旧页缩放复位，新页视为未放大
              _scaleCtrls[_index]?.scaleState = PhotoViewScaleState.initial;
              setState(() {
                _index = i;
                _zoomed = false;
              });
            },
            itemBuilder: (_, i) => PhotoViewGestureDetectorScope(
              axis: Axis.vertical,
              child: PhotoView(
                imageProvider: NetworkImage(widget.urls[i]),
                scaleStateController: _scaleCtrlOf(i),
                // 桌面端未放大时 photo_view 手势整体禁用：鼠标拖拽
                // 不再与其竞技场博弈，整屏自由切页/收起；放大后恢复
                disableGestures: desktop && !_zoomed,
                scaleStateChangedCallback: (state) {
                  if (!desktop || i != _index) return;
                  final zoomed = state != PhotoViewScaleState.initial &&
                      state != PhotoViewScaleState.zoomedOut;
                  if (zoomed != _zoomed) setState(() => _zoomed = zoomed);
                },
                backgroundDecoration:
                    const BoxDecoration(color: Colors.transparent),
                minScale: PhotoViewComputedScale.contained,
                maxScale: PhotoViewComputedScale.covered * 4,
                loadingBuilder: (_, _) => const Center(
                  child: CircularProgressIndicator(color: AppColors.lime),
                ),
                errorBuilder: (_, _, _) => const Center(
                  child: Text('图片加载失败',
                      style: TextStyle(color: Colors.white70)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    // 桌面端附加：滚轮切页 + ←/→ 键切页/ESC 关闭
    if (desktop) {
      pages = Listener(
        onPointerSignal: (e) {
          if (e is PointerScrollEvent) _onWheel(e);
        },
        child: Focus(
          autofocus: true,
          onKeyEvent: _onDesktopKey,
          child: pages,
        ),
      );
    }
    return Scaffold(
      backgroundColor: Colors.black.withOpacity(bgAlpha),
      body: Stack(
        children: [
          Positioned.fill(child: pages),
          // 顶部操作按钮：保存当前页 + 关闭（状态栏安全区）
          Positioned(
            top: 0,
            right: 0,
            child: SafeArea(
              child: Row(
                children: [
                  IconButton(
                    tooltip: '保存图片',
                    icon: const Icon(
                      Icons.save_outlined,
                      color: Colors.white,
                      size: 24,
                    ),
                    onPressed: () =>
                        _saveImageToGalleryOrDisk(context, widget.urls[_index]),
                  ),
                  IconButton(
                    icon: const Icon(
                      Icons.close,
                      color: Colors.white,
                      size: 26,
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 视频全屏播放页（对齐 H5 <video controls> 体验：播放/暂停/进度条/时长）。
/// 点击画面切换控制层显隐；播放完成显示重播。
class _VideoPlayerPage extends StatefulWidget {
  final String url;
  final String coverUrl;

  const _VideoPlayerPage({required this.url, this.coverUrl = ''});

  @override
  State<_VideoPlayerPage> createState() => _VideoPlayerPageState();
}

class _VideoPlayerPageState extends State<_VideoPlayerPage> {
  VideoPlayerController? _ctrl;
  bool _initialized = false;
  bool _error = false;
  bool _controlsVisible = true;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final ctrl = VideoPlayerController.networkUrl(Uri.parse(widget.url));
    _ctrl = ctrl;
    try {
      await ctrl.initialize();
      if (!mounted) return;
      setState(() => _initialized = true);
      ctrl.addListener(_onUpdate);
      // 等首帧布局完成后再播放：AVPlayer 层若以初始 0 尺寸布局，
      // 视频会先渲染在左上角一小块，直到下一次布局才恢复
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ctrl.play();
      });
      _scheduleHide();
    } catch (_) {
      if (mounted) setState(() => _error = true);
    }
  }

  void _onUpdate() {
    if (_ctrl == null || !mounted) return;
    setState(() {}); // 进度/播放状态变化刷新
    if (_ctrl!.value.position >= _ctrl!.value.duration) {
      _cancelHide();
    }
  }

  void _scheduleHide() {
    _cancelHide();
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _controlsVisible = false);
    });
  }

  void _cancelHide() {
    _hideTimer?.cancel();
    _hideTimer = null;
  }

  void _togglePlay() {
    final ctrl = _ctrl;
    if (ctrl == null || !_initialized) return;
    if (ctrl.value.isPlaying) {
      ctrl.pause();
      _cancelHide();
    } else {
      // 播放结束后再点播放 → 从头重播
      if (ctrl.value.position >= ctrl.value.duration) {
        ctrl.seekTo(Duration.zero);
      }
      ctrl.play();
      _scheduleHide();
    }
    setState(() => _controlsVisible = true);
  }

  void _toggleControls() {
    setState(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible) {
      _scheduleHide();
    } else {
      _cancelHide();
    }
  }

  String _fmt(Duration d) {
    final s = d.inSeconds;
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  @override
  void dispose() {
    _cancelHide();
    _ctrl?.removeListener(_onUpdate);
    _ctrl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = _ctrl;
    final value = ctrl?.value;
    final isPlaying = value?.isPlaying ?? false;
    final pos = value?.position ?? Duration.zero;
    final dur = value?.duration ?? Duration.zero;

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // 画面：初始化前显示封面/加载中，完成后等比居中显示。
          // 视频本体只保留 Center→AspectRatio→VideoPlayer 标准结构，
          // 不包裹 GestureDetector/ClipRect（iOS 平台视图与裁剪/代理层
          // 组合会导致视频渲染在左上角小块）
          _initialized && ctrl != null
              ? Center(
                  child: AspectRatio(
                    aspectRatio: ctrl.value.aspectRatio,
                    child: VideoPlayer(ctrl),
                  ),
                )
              : _buildCoverOrLoading(),
          // 透明点击层：独立覆盖层切换控制层显隐
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _toggleControls,
          ),
          if (!_error) ...[
            // 中央播放/暂停大按钮
            if (_controlsVisible)
              Center(
                child: GestureDetector(
                  onTap: _togglePlay,
                  child: Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      color: Colors.black45,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      isPlaying ? Icons.pause : Icons.play_arrow,
                      size: 40,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            // 顶部关闭
            Positioned(
              top: 0,
              left: 0,
              child: SafeArea(
                child: IconButton(
                  icon: const Icon(Icons.close, color: Colors.white, size: 26),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
            ),
            // 底部进度条 + 时间
            if (_controlsVisible && _initialized)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: _buildBottomBar(pos, dur),
              ),
          ],
          if (_error)
            const Center(
              child: Text('视频加载失败', style: TextStyle(color: Colors.white70)),
            ),
        ],
      ),
    );
  }

  /// 初始化前的封面/加载态。
  Widget _buildCoverOrLoading() {
    if (widget.coverUrl.isNotEmpty) {
      return Center(
        child: Image.network(
          normalizeFaceUrl(widget.coverUrl),
          fit: BoxFit.contain,
          // 封面加载失败时显示加载圈（视频本身仍在初始化）
          errorBuilder: (_, _, _) =>
              const CircularProgressIndicator(color: AppColors.lime),
        ),
      );
    }
    return const Center(
      child: CircularProgressIndicator(color: AppColors.lime),
    );
  }

  Widget _buildBottomBar(Duration pos, Duration dur) {
    final ctrl = _ctrl!;
    // 不用 Row+Slider（M3 Slider 有最小宽度约束会溢出），
    // 改用 video_player 自带进度条：自带拖动 seek（allowScrubbing）
    return SafeArea(
      top: false,
      child: Container(
        color: Colors.black45,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            VideoProgressIndicator(
              ctrl,
              allowScrubbing: true,
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
              colors: const VideoProgressColors(
                playedColor: AppColors.lime,
                bufferedColor: Colors.white24,
                backgroundColor: Colors.white12,
              ),
            ),
            Text(
              '${_fmt(pos)} / ${_fmt(dur)}',
              style: const TextStyle(color: Colors.white, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}

/// 引用块（气泡内上方）：左竖线 + 被引用消息摘要（对齐 H5 quote 渲染）；
/// 图片/表情引用显示缩略图，其余类型显示文本摘要。
class _QuoteBlock extends StatelessWidget {
  final QuotePayload quote;

  const _QuoteBlock({required this.quote});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final mediaUrl = quote.mediaUrl;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: colors.muted.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
        border: Border(left: BorderSide(color: colors.muted, width: 2)),
      ),
      child: mediaUrl != null
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: Image.network(
                    normalizeFaceUrl(mediaUrl),
                    width: 48,
                    height: 48,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => Text(
                      quote.summary,
                      style: TextStyle(fontSize: 12, color: colors.muted),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    quote.summary,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: colors.muted),
                  ),
                ),
              ],
            )
          : Text(
              quote.summary,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: colors.muted, height: 1.3),
            ),
    );
  }
}

/// 转发选择器（对应 H5 message-forward-dialog + forward-picker）：
/// 好友/群聊两个页签，支持多选目标 + 选填留言；逐条转发复用发送接口，
/// 去掉原引用（stripQuote）避免嵌套引用；完成后回调成功/失败数。
class _ForwardSheet extends StatefulWidget {
  final List<ChatMessage> messages;

  /// 转发完成回调（是否全部成功 / 失败目标数）。
  final void Function(bool allOk, int failCount) onDone;

  const _ForwardSheet({required this.messages, required this.onDone});

  @override
  State<_ForwardSheet> createState() => _ForwardSheetState();
}

class _ForwardSheetState extends State<_ForwardSheet> {
  /// 转发目标（好友或群）。
  bool _tabGroup = false; // false=好友 true=群聊
  final List<ImFriend> _friends = [];
  final List<ImGroup> _groups = [];
  final Set<int> _selected = {}; // 目标编号（好友 userId / 群 groupId）
  final _leaveCtrl = TextEditingController();
  bool _loading = true;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _loadTargets();
  }

  @override
  void dispose() {
    _leaveCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadTargets() async {
    try {
      final results = await Future.wait([
        ImApi.getFriendList(),
        ImApi.getGroupList(),
      ]);
      if (!mounted) return;
      setState(() {
        _friends
          ..clear()
          ..addAll(results[0] as List<ImFriend>);
        _groups
          ..clear()
          ..addAll(
            (results[1] as List<ImGroup>).where((g) => g.joinStatus == 0),
          ); // joinStatus 0=在群 1=已退群（退群不可转发）
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _toggle(int id) {
    setState(() {
      if (!_selected.add(id)) {
        _selected.remove(id);
      }
    });
  }

  /// 逐条转发到单个目标（复用发送接口；失败抛异常由外层统计）。
  Future<void> _forwardToTarget({
    required bool isGroup,
    required int targetId,
  }) async {
    for (final m in widget.messages) {
      if (isGroup) {
        await ImApi.sendGroupMessage(
          clientMessageId: generateClientMessageId(),
          groupId: targetId,
          type: m.type,
          content: stripQuote(m.content),
        );
      } else {
        await ImApi.sendPrivateMessage(
          clientMessageId: generateClientMessageId(),
          receiverId: targetId,
          type: m.type,
          content: stripQuote(m.content),
        );
      }
    }
    // 转发完成后再发一条文本留言（对齐 H5：留言独立成一条 TEXT 消息）
    final leave = _leaveCtrl.text.trim();
    if (leave.isNotEmpty) {
      final content = jsonEncode({'content': leave});
      if (isGroup) {
        await ImApi.sendGroupMessage(
          clientMessageId: generateClientMessageId(),
          groupId: targetId,
          type: ChatMsgType.text,
          content: content,
        );
      } else {
        await ImApi.sendPrivateMessage(
          clientMessageId: generateClientMessageId(),
          receiverId: targetId,
          type: ChatMsgType.text,
          content: content,
        );
      }
    }
  }

  Future<void> _confirm() async {
    if (_selected.isEmpty || _sending) return;
    setState(() => _sending = true);
    var failCount = 0;
    for (final id in _selected) {
      try {
        await _forwardToTarget(isGroup: _tabGroup, targetId: id);
      } catch (_) {
        failCount++;
      }
    }
    if (!mounted) return;
    Navigator.of(context).pop();
    widget.onDone(failCount == 0, failCount);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final height = MediaQuery.of(context).size.height * 0.7;
    final preview = widget.messages.length == 1
        ? widget.messages.first.displayText
        : '共 ${widget.messages.length} 条消息';
    return Container(
      height: height,
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            // 标题栏
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '转发给',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: colors.text,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.close, color: colors.muted),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            // 待转发内容预览
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Text(
                '待转发：$preview',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: colors.muted),
              ),
            ),
            // 好友/群聊页签
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      onTap: () => setState(() {
                        _tabGroup = false;
                        _selected.clear();
                      }),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        decoration: BoxDecoration(
                          color: !_tabGroup
                              ? AppColors.lime
                              : colors.muted.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          '好友',
                          style: TextStyle(
                            fontSize: 14,
                            color: !_tabGroup ? Colors.black : colors.muted,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: GestureDetector(
                      onTap: () => setState(() {
                        _tabGroup = true;
                        _selected.clear();
                      }),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        decoration: BoxDecoration(
                          color: _tabGroup
                              ? AppColors.lime
                              : colors.muted.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          '群聊',
                          style: TextStyle(
                            fontSize: 14,
                            color: _tabGroup ? Colors.black : colors.muted,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // 目标列表
            Expanded(
              child: _loading
                  ? const Center(
                      child: CircularProgressIndicator(color: AppColors.lime),
                    )
                  : ListView.builder(
                      itemCount: _tabGroup ? _groups.length : _friends.length,
                      itemBuilder: (context, index) {
                        final (id, name, avatar) = _tabGroup
                            ? (
                                _groups[index].id,
                                _groups[index].name,
                                _groups[index].avatar,
                              )
                            : (
                                _friends[index].friendUserId,
                                _friends[index].shownName,
                                _friends[index].avatar,
                              );
                        final checked = _selected.contains(id);
                        return ListTile(
                          leading: ImAvatar(src: avatar, name: name, size: 40),
                          title: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 15, color: colors.text),
                          ),
                          trailing: Icon(
                            checked
                                ? Icons.check_circle
                                : Icons.radio_button_unchecked,
                            color: checked ? AppColors.lime : colors.muted,
                          ),
                          onTap: () => _toggle(id),
                        );
                      },
                    ),
            ),
            // 留言 + 转发按钮
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: _leaveCtrl,
                    maxLength: 100,
                    style: TextStyle(fontSize: 14, color: colors.text),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: '给朋友留言（选填）',
                      hintStyle: TextStyle(fontSize: 13, color: colors.muted),
                      counterText: '',
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      filled: true,
                      fillColor: colors.muted.withValues(alpha: 0.08),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.lime,
                        foregroundColor: Colors.black,
                        disabledBackgroundColor: colors.muted.withValues(
                          alpha: 0.3,
                        ),
                      ),
                      onPressed: (_selected.isEmpty || _sending)
                          ? null
                          : _confirm,
                      child: _sending
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.black,
                              ),
                            )
                          : Text(
                              _selected.isEmpty
                                  ? '请选择${_tabGroup ? '群聊' : '好友'}'
                                  : '转发（${_selected.length}）',
                              style: const TextStyle(fontSize: 15),
                            ),
                    ),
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

/// 群消息回执详情弹层（对应 H5 message-read-status）：
/// 单接口拉已读 userId 数组 + 本地群成员表做差集，一次得到
/// 「已读/未读」两个页签；回写 readCount/receiptStatus 供气泡小字复用。
class _ReadReceiptSheet extends StatefulWidget {
  final ChatMessage message;
  final int groupId;

  /// 群成员索引：userId → ImGroupMember。
  final Map<int, ImGroupMember> members;

  /// 回执回写（已读人数 / 状态：2=全部已读）。
  final void Function(int readCount, int receiptStatus) onReceipt;

  const _ReadReceiptSheet({
    required this.message,
    required this.groupId,
    required this.members,
    required this.onReceipt,
  });

  @override
  State<_ReadReceiptSheet> createState() => _ReadReceiptSheetState();
}

class _ReadReceiptSheetState extends State<_ReadReceiptSheet> {
  bool _tabUnread = false; // false=已读 true=未读
  bool _loading = true;
  List<int> _readUserIds = const [];
  bool _receiptEmitted = false;

  @override
  void initState() {
    super.initState();
    _loadReadUsers();
  }

  Future<void> _loadReadUsers() async {
    final id = widget.message.id;
    if (id == null) return;
    try {
      final ids = await ImApi.getGroupMessageReadUserIds(
        groupId: widget.groupId,
        messageId: id,
      );
      if (!mounted) return;
      setState(() {
        _readUserIds = ids;
        _loading = false;
      });
      // 回写回执（对齐 H5：全部已读的判定落在客户端）
      if (!_receiptEmitted) {
        _receiptEmitted = true;
        final readCount = ids.length;
        final allRead = readCount > 0 && readCount >= visibleMembers.length;
        widget.onReceipt(readCount, allRead ? 2 : 1);
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// 应读范围：群成员 − 发送者本人（对齐 H5 visibleMembers 口径；
  /// 定向消息过滤依赖 receiverUserIds，Flutter 端暂未支持定向发送）。
  List<ImGroupMember> get visibleMembers => widget.members.values
      .where((m) => m.userId != widget.message.senderId)
      .toList();

  List<ImGroupMember> get _readMembers =>
      visibleMembers.where((m) => _readUserIds.contains(m.userId)).toList();

  List<ImGroupMember> get _unreadMembers =>
      visibleMembers.where((m) => !_readUserIds.contains(m.userId)).toList();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final height = MediaQuery.of(context).size.height * 0.6;
    final readCount = _readMembers.length;
    final unreadCount = _unreadMembers.length;
    final list = _tabUnread ? _unreadMembers : _readMembers;
    return Container(
      height: height,
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            // 标题栏
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '消息已读情况',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: colors.text,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(
                      '关闭',
                      style: TextStyle(fontSize: 14, color: colors.muted),
                    ),
                  ),
                ],
              ),
            ),
            // 已读/未读页签（标题带数量）
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      onTap: () => setState(() => _tabUnread = false),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        decoration: BoxDecoration(
                          color: !_tabUnread
                              ? AppColors.lime
                              : colors.muted.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          '已读 $readCount',
                          style: TextStyle(
                            fontSize: 14,
                            color: !_tabUnread ? Colors.black : colors.muted,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: GestureDetector(
                      onTap: () => setState(() => _tabUnread = true),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        decoration: BoxDecoration(
                          color: _tabUnread
                              ? AppColors.lime
                              : colors.muted.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          '未读 $unreadCount',
                          style: TextStyle(
                            fontSize: 14,
                            color: _tabUnread ? Colors.black : colors.muted,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // 成员列表
            Expanded(
              child: _loading
                  ? const Center(
                      child: CircularProgressIndicator(color: AppColors.lime),
                    )
                  : list.isEmpty
                  ? Center(
                      child: Text(
                        _tabUnread ? '全部已读' : '暂无已读成员',
                        style: TextStyle(fontSize: 13, color: colors.muted),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      itemCount: list.length,
                      itemBuilder: (context, index) {
                        final m = list[index];
                        return Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 8,
                          ),
                          child: Row(
                            children: [
                              ImAvatar(
                                src: m.avatar,
                                name: m.nickname,
                                size: 38,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  m.nickname,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 14,
                                    color: colors.text,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 居中系统提示（对齐 H5 MessageTipSegments）：
/// 撤回提示 / 群广播事件 / 好友关系事件 / 群通话 tip。
/// 人名片段高亮显示（mention），点击跳用户资料页（对齐 H5 mention-click）。
class _SystemTipText extends StatelessWidget {
  final ChatMessage message;
  final String Function(int userId) nameResolver;
  final ThemeColors colors;
  final bool dark;

  /// 点击人名回调（跳用户资料页）。
  final ValueChanged<int> onMentionTap;

  const _SystemTipText({
    required this.message,
    required this.nameResolver,
    required this.colors,
    required this.dark,
    required this.onMentionTap,
  });

  /// 分段文案（对齐 H5 各 resolve*Segments 函数）。
  List<TipSegment> _buildSegments() {
    // 撤回的原消息：自己「你撤回了一条消息」，他人「xx 撤回了一条消息」
    if (message.recalled) {
      if (message.isSelf) return [TipSegment.text('你撤回了一条消息')];
      return [
        TipSegment.mention(message.senderId, nameResolver(message.senderId)),
        TipSegment.text(' 撤回了一条消息'),
      ];
    }
    // 群广播事件：22 种结构化文案（名字运行时解析）
    if (isGroupNotificationType(message.type)) {
      final segments = resolveGroupNotificationSegments(
        message.type,
        parseGroupNotificationPayload(message.content),
        nameResolver,
      );
      if (segments.isNotEmpty) return segments;
      return [TipSegment.text('[群通知]')];
    }
    // 好友关系事件
    if (message.type == ChatMsgType.friendAdded ||
        message.type == ChatMsgType.friendDeleted) {
      final segments = resolveFriendNotificationSegments(message.type);
      if (segments.isNotEmpty) return segments;
    }
    // 其余（群 RTC tip / 撤回信号兜底等）：纯文本
    return [TipSegment.text(message.displayText)];
  }

  @override
  Widget build(BuildContext context) {
    final segments = _buildSegments();
    // 人名高亮蓝（微信链接色；深色主题用亮一档）
    final mentionColor = dark
        ? const Color(0xFF7D90B0)
        : const Color(0xFF576B95);
    return Text.rich(
      TextSpan(
        style: TextStyle(fontSize: 12, color: colors.muted, height: 1.4),
        children: [
          for (final s in segments)
            TextSpan(
              text: s.text,
              style: s.isMention ? TextStyle(color: mentionColor) : null,
              recognizer: s.isMention && s.userId != null
                  ? (TapGestureRecognizer()
                      ..onTap = () => onMentionTap(s.userId!))
                  : null,
            ),
        ],
      ),
      textAlign: TextAlign.center,
    );
  }
}

/// 群通话成员选择弹层（对应 H5 GroupMemberPicker）：
/// 网格多选（头像 + 昵称 + 勾选标记），确认后返回选中 userId 列表。
/// [singlePick] 单选模式（群转账选收款人）：点击成员立即返回该成员。
class _CallMemberSheet extends StatefulWidget {
  /// 可邀请成员（调用方已排除自己）。
  final List<ImGroupMember> members;

  /// 单选模式：点击成员直接返回（弹层关闭），无需确认按钮。
  final bool singlePick;

  /// 确认按钮文案（多选模式显示「邀请(N)」）。
  final String actionLabel;

  const _CallMemberSheet({
    required this.members,
    this.singlePick = false,
    this.actionLabel = '邀请',
  });

  @override
  State<_CallMemberSheet> createState() => _CallMemberSheetState();
}

class _CallMemberSheetState extends State<_CallMemberSheet> {
  final Set<int> _selected = {};

  /// 点击成员：单选立即返回；多选加入勾选集合。
  void _toggleMember(int userId) {
    if (widget.singlePick) {
      Navigator.of(context).pop(<int>[userId]);
      return;
    }
    setState(() {
      if (!_selected.add(userId)) {
        _selected.remove(userId);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    // 移动端：屏高 60% 的底部弹层；桌面端：弹框窗口内固定高度
    final height = isDesktopLayout(context)
        ? 420.0
        : MediaQuery.of(context).size.height * 0.6;
    return Container(
      height: height,
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            // 标题栏 + 确认按钮
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 0),
              child: Row(
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(
                      '取消',
                      style: TextStyle(fontSize: 14, color: colors.muted),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      '选择成员',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: colors.text,
                      ),
                    ),
                  ),
                  TextButton(
                    // 单选模式：无确认按钮（点成员即返回）
                    onPressed: (widget.singlePick || _selected.isEmpty)
                        ? null
                        : () => Navigator.of(context).pop(_selected.toList()),
                    child: Text(
                      _selected.isEmpty
                          ? widget.actionLabel
                          : '${widget.actionLabel}(${_selected.length})',
                      style: const TextStyle(
                        fontSize: 14,
                        color: AppColors.lime,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // 成员网格
            Expanded(
              child: GridView.builder(
                padding: const EdgeInsets.all(12),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 4,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 8,
                  childAspectRatio: 0.78,
                ),
                itemCount: widget.members.length,
                itemBuilder: (context, index) {
                  final m = widget.members[index];
                  final selected = _selected.contains(m.userId);
                  return GestureDetector(
                    onTap: () => _toggleMember(m.userId),
                    child: Column(
                      children: [
                        Stack(
                          clipBehavior: Clip.none,
                          children: [
                            ImAvatar(
                              src: m.avatar,
                              name: m.nickname,
                              size: 52,
                              borderRadius: BorderRadius.circular(26),
                            ),
                            if (selected)
                              Positioned(
                                right: -2,
                                bottom: -2,
                                child: Container(
                                  padding: const EdgeInsets.all(3),
                                  decoration: const BoxDecoration(
                                    color: AppColors.lime,
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.check,
                                    size: 12,
                                    color: Colors.black,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          m.nickname.isEmpty ? '用户${m.userId}' : m.nickname,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: selected ? colors.text : colors.muted,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
