import 'dart:convert';

import '../shared/json_utils.dart';

/// 聊天消息里的红包/转账业务负载标识（对齐 app_im 的自定义消息协议：
/// 文本消息 content JSON 内嵌 businessID 字段区分业务）。
class ChatBusinessID {
  static const String redEnvelope = 'red-envelope';
  static const String transfer = 'transfer-accounts';
}

/// 红包消息数据（从消息 content JSON 解析）。
class RedEnvelopeMessageData {
  final String id;
  final num totalAmount;
  final int total;
  final String postscript;
  final int receivedPayment;
  final String type; // C2C / GROUP
  final List<String> records; // 群聊已领取用户

  const RedEnvelopeMessageData({
    required this.id,
    required this.totalAmount,
    required this.total,
    required this.postscript,
    required this.receivedPayment,
    required this.type,
    this.records = const [],
  });

  bool get isGroup => type == 'GROUP';

  factory RedEnvelopeMessageData.fromMap(Map<String, dynamic> map) =>
      RedEnvelopeMessageData(
        id: map['id']?.toString() ?? '',
        totalAmount: _toNum(map['totalAmount']),
        total: asInt(map['total']),
        postscript: map['postscript']?.toString() ?? '恭喜发财，大吉大利',
        receivedPayment: asInt(map['receivedPayment']),
        type: map['type']?.toString() ?? 'C2C',
        records: (map['records'] as List?)?.map((e) => e.toString()).toList() ?? const [],
      );

  /// 构造消息 content JSON（作为文本消息 content 发送）。
  /// content 字段为显示文本（后端要求 content JSON 必含 content），
  /// 其余业务字段并列内嵌，接收端按 businessID 识别。
  static String buildPayload({
    required String id,
    required num totalAmount,
    required int total,
    required String postscript,
    required bool isGroup,
  }) =>
      jsonEncode({
        'content': '[红包] $postscript',
        'businessID': ChatBusinessID.redEnvelope,
        'id': id,
        'totalAmount': totalAmount,
        'total': total,
        'postscript': postscript,
        'receivedPayment': 0,
        'type': isGroup ? 'GROUP' : 'C2C',
      });
}

/// 转账消息数据（从消息 content JSON 解析）。
class TransferMessageData {
  final String id;
  final num totalAmount;
  final String postscript;
  final int receivedPayment;

  /// 指定收款人（群转账限定收款人；后端 detail 未收款时不回传，靠消息携带）。
  final int? receiveUserId;

  const TransferMessageData({
    required this.id,
    required this.totalAmount,
    required this.postscript,
    required this.receivedPayment,
    this.receiveUserId,
  });

  factory TransferMessageData.fromMap(Map<String, dynamic> map) =>
      TransferMessageData(
        id: map['id']?.toString() ?? '',
        totalAmount: _toNum(map['totalAmount']),
        postscript: map['postscript']?.toString() ?? '',
        receivedPayment: asInt(map['receivedPayment']),
        receiveUserId: asInt(map['receiveUserId']) == 0
            ? null
            : asInt(map['receiveUserId']),
      );

  /// 构造消息 content JSON（作为文本消息 content 发送）。
  /// content 字段为显示文本（后端要求 content JSON 必含 content）。
  static String buildPayload({
    required String id,
    required num totalAmount,
    required String postscript,
    int? receiveUserId,
  }) =>
      jsonEncode({
        'content': '[转账] $totalAmount USDT',
        'businessID': ChatBusinessID.transfer,
        'id': id,
        'totalAmount': totalAmount,
        'postscript': postscript,
        'receivedPayment': 0,
        'type': 'C2C',
        'receiveUserId': receiveUserId ?? 0,
      });
}

/// 红包领取记录。
class RedPackRecord {
  final int? userId;
  final String? nickname;
  final String? avatar;
  final num? amount;
  final int? createTime;

  const RedPackRecord({
    this.userId,
    this.nickname,
    this.avatar,
    this.amount,
    this.createTime,
  });

  factory RedPackRecord.fromJson(Map<String, dynamic> json) => RedPackRecord(
        userId: json['userId'] is int
            ? json['userId'] as int
            : int.tryParse('${json['userId']}'),
        nickname: json['nickname']?.toString(),
        avatar: json['avatar']?.toString(),
        amount: _toNum(json['amount']),
        createTime: json['createTime'] is int
            ? json['createTime'] as int
            : int.tryParse('${json['createTime']}'),
      );
}

/// 红包详情。
class RedPackDetail {
  final String? redpackId;
  final num? totalAmount;
  final int? total;
  final int? surplusTotal;
  final int? status; // 2 已抢完
  final String? postscript;
  final String? nickname;
  final String? avatar;
  final List<RedPackRecord> records;

  const RedPackDetail({
    this.redpackId,
    this.totalAmount,
    this.total,
    this.surplusTotal,
    this.status,
    this.postscript,
    this.nickname,
    this.avatar,
    this.records = const [],
  });

  factory RedPackDetail.fromJson(Map<String, dynamic> json) => RedPackDetail(
        redpackId: json['redpackId']?.toString(),
        totalAmount: _toNum(json['totalAmount']),
        total: asInt(json['total']),
        surplusTotal: asInt(json['surplusTotal']),
        status: asInt(json['status']),
        postscript: json['postscript']?.toString(),
        nickname: json['nickname']?.toString(),
        avatar: json['avatar']?.toString(),
        records: (json['records'] as List? ?? [])
            .map((e) => RedPackRecord.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );

  bool get isFinished => status == 2;
}

/// 开红包结果。
class UnpackResult {
  final int? status;
  final num? unpackRedAmount;

  const UnpackResult({this.status, this.unpackRedAmount});

  factory UnpackResult.fromJson(Map<String, dynamic> json) => UnpackResult(
        status: asInt(json['status']),
        unpackRedAmount: _toNum(json['unpackRedAmount']),
      );

  /// 是否手慢了没抢到。
  bool get missed => status == 2 && (unpackRedAmount ?? 0) == 0;
}

/// 转账详情。
class TransferDetail {
  final String? id;
  final num? totalAmount;
  final String? postscript;
  final String? receiveUserId;
  final String? receiveNickname;
  final int? transTime;
  final int? receiveTime;

  const TransferDetail({
    this.id,
    this.totalAmount,
    this.postscript,
    this.receiveUserId,
    this.receiveNickname,
    this.transTime,
    this.receiveTime,
  });

  /// 是否已收款。
  bool get isReceived => receiveUserId != null && receiveUserId!.isNotEmpty;

  factory TransferDetail.fromJson(Map<String, dynamic> json) => TransferDetail(
        id: json['id']?.toString(),
        totalAmount: _toNum(json['totalAmount']),
        postscript: json['postscript']?.toString(),
        receiveUserId: json['receiveUserId']?.toString(),
        receiveNickname: json['receiveNickname']?.toString(),
        transTime: _toTimeInt(json['transTime']),
        receiveTime: _toTimeInt(json['receiveTime']),
      );
}

/// 时间字段宽松解析：兼容秒/毫秒时间戳与 date-time 字符串，统一转毫秒 int。
int? _toTimeInt(dynamic value) {
  if (value == null) return null;
  if (value is num) return value.toInt();
  final str = value.toString();
  final ts = int.tryParse(str);
  if (ts != null && ts > 0) return str.length <= 10 ? ts * 1000 : ts;
  final dt = DateTime.tryParse(str);
  return dt?.millisecondsSinceEpoch;
}

num _toNum(dynamic value) {
  if (value == null) return 0;
  if (value is num) return value;
  return num.tryParse(value.toString()) ?? 0;
}
