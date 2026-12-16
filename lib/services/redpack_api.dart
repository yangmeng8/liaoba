import '../models/redpack_models.dart';
import 'api_client.dart';

/// 红包/转账接口（由 app_im 项目的 crown/* 迁移而来，前缀改为 pay；
/// 不含 redpack/message/* 发消息系列——IM 消息走 im/message 接口）。
class RedpackApi {
  RedpackApi._();

  // ---------------- 红包 ----------------

  /// 发送单聊红包，返回 redpackId。
  static Future<String> sendSingleRedPack({
    required num totalAmount,
    required int total,
    required String postscript,
    required String password,
    required int receiveUserId,
  }) async {
    final resp = await ApiClient.dio.post(
      '/app-api/pay/redpack/send-single',
      data: {
        'totalAmount': totalAmount,
        'total': total,
        'postscript': postscript,
        'password': password,
        'receiveUserId': receiveUserId,
      },
    );
    final data = ApiClient.unwrap(resp);
    return data?.toString() ?? '';
  }

  /// 发送群聊红包，返回 redpackId。
  static Future<String> sendGroupRedPack({
    required num totalAmount,
    required int total,
    required String postscript,
    required String password,
  }) async {
    final resp = await ApiClient.dio.post(
      '/app-api/pay/redpack/send-group',
      data: {
        'totalAmount': totalAmount,
        'total': total,
        'postscript': postscript,
        'password': password,
      },
    );
    final data = ApiClient.unwrap(resp);
    return data?.toString() ?? '';
  }

  /// 红包详情（金额/个数/领取记录）。
  static Future<RedPackDetail> getRedPackDetail(String redpackId) async {
    final resp = await ApiClient.dio.get(
      '/app-api/pay/redpack/detail',
      queryParameters: {'redpackId': redpackId},
    );
    final data = ApiClient.unwrap(resp);
    if (data is! Map) throw ApiException(-1, '获取红包详情失败');
    return RedPackDetail.fromJson(Map<String, dynamic>.from(data));
  }

  /// 是否可领取红包（true: 可领取；查询失败按不可领取处理）。
  static Future<bool> canGrabRedPack(String redpackId) async {
    try {
      final resp = await ApiClient.dio.get(
        '/app-api/pay/redpack/get',
        queryParameters: {'redpackId': redpackId},
      );
      return ApiClient.unwrap(resp) == true;
    } catch (_) {
      return false;
    }
  }

  /// 拆红包（领取）。
  static Future<UnpackResult> unpackRedPack(String redpackId) async {
    final resp = await ApiClient.dio.get(
      '/app-api/pay/redpack/unpack',
      queryParameters: {'redpackId': redpackId},
    );
    final data = ApiClient.unwrap(resp);
    if (data is Map) return UnpackResult.fromJson(Map<String, dynamic>.from(data));
    throw ApiException(-1, '领取红包失败');
  }

  // ---------------- 转账 ----------------

  /// 发起单聊转账，返回 transferId。
  static Future<String> transSingle({
    required num totalAmount,
    required String postscript,
    required String password,
    required int receiveUserId,
  }) async {
    final resp = await ApiClient.dio.post(
      '/app-api/pay/transfer/trans-single',
      data: {
        'totalAmount': totalAmount,
        'postscript': postscript,
        'password': password,
        'receiveUserId': receiveUserId,
      },
    );
    final data = ApiClient.unwrap(resp);
    return data?.toString() ?? '';
  }

  /// 转账详情。
  static Future<TransferDetail> getTransferDetail(String id) async {
    final resp = await ApiClient.dio.get(
      '/app-api/pay/transfer/detail',
      queryParameters: {'id': id},
    );
    final data = ApiClient.unwrap(resp);
    if (data is! Map) throw ApiException(-1, '获取转账详情失败');
    return TransferDetail.fromJson(Map<String, dynamic>.from(data));
  }

  /// 确认收款。
  static Future<void> receiveTransfer(String id) async {
    final resp = await ApiClient.dio.get(
      '/app-api/pay/transfer/receive',
      queryParameters: {'id': id},
    );
    ApiClient.unwrap(resp);
  }

  // ---------------- 消息状态本地缓存 ----------------

  /// 已领取红包 / 已收款转账 的本地状态缓存（会话内有效，最终状态以后端为准）。
  static final Set<String> _claimedCache = {};

  static void markClaimed(String id) => _claimedCache.add(id);

  static bool isClaimed(String id) => _claimedCache.contains(id);
}
