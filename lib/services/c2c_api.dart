import 'package:dio/dio.dart' show Response;

import 'api_client.dart';
import 'pay_api.dart' show asNum, balanceRefreshSignal;

/// 毫秒时间戳宽松解析：兼容 num / 毫秒数字符串 / ISO date-time 字符串。
/// pay 后端部分字段返回 ISO 字符串，部分返回时间戳，这里统一转毫秒 int。
int _asMs(dynamic value) {
  if (value == null) return 0;
  if (value is num) return value.toInt();
  final str = value.toString();
  if (str.isEmpty) return 0;
  final ts = int.tryParse(str);
  if (ts != null) return str.length <= 10 ? ts * 1000 : ts;
  final dt = DateTime.tryParse(str);
  return dt?.millisecondsSinceEpoch ?? 0;
}

int _asInt(dynamic value) => asNum(value).toInt();

/// C2C 交易接口（后端 pay 模块，路径 /app-api/pay/c2c/*、
/// /app-api/pay/trade-password/*，KYC 暂按 /app-api/pay/kyc/* 类推）。
/// 由 one_u 项目迁移；订单聊天与文件上传复用 ImApi。
class C2cApi {
  C2cApi._();

  /// 市场元数据（法币列表 + 标记付款最短等待秒数）。
  static Future<C2cMeta> getMeta() async {
    final resp = await ApiClient.dio.get('/app-api/pay/c2c/ads/meta');
    final data = ApiClient.unwrap(resp);
    if (data is! Map) return const C2cMeta(fiats: [], markPaidMinSeconds: 0);
    return C2cMeta.fromJson(Map<String, dynamic>.from(data));
  }

  /// 广告市场分页（当前只取第一页，与 one_u 行为一致）。
  static Future<List<C2cAd>> getAds({
    String side = 'sell',
    String fiatCode = 'CNY',
    String? paymentType,
    String sort = 'credit',
    num? minPrice,
    num? maxPrice,
    num? matchAmount,
  }) async {
    final query = <String, dynamic>{
      'pageNo': 1,
      'pageSize': 15,
      'side': side,
      'fiatCode': fiatCode,
      'sort': sort,
      if (paymentType != null) 'paymentType': paymentType,
      if (minPrice != null) 'minPrice': minPrice,
      if (maxPrice != null) 'maxPrice': maxPrice,
      if (matchAmount != null) 'matchAmount': matchAmount,
    };
    final resp = await ApiClient.dio.get(
      '/app-api/pay/c2c/ads',
      queryParameters: query,
    );
    final data = ApiClient.unwrap(resp);
    if (data is! Map || data['list'] is! List) return const [];
    return (data['list'] as List)
        .whereType<Map>()
        .map((e) => C2cAd.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  /// 我的广告列表。
  static Future<List<C2cAd>> getMyAds() async {
    final resp = await ApiClient.dio.get('/app-api/pay/c2c/ads/my');
    final data = ApiClient.unwrap(resp);
    if (data is! List) return const [];
    return data
        .whereType<Map>()
        .map((e) => C2cAd.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  /// 广告详情。
  static Future<C2cAd> getAdDetail(int id) async {
    final resp = await ApiClient.dio.get('/app-api/pay/c2c/ads/$id');
    final data = ApiClient.unwrap(resp);
    if (data is! Map) throw ApiException(-1, '广告信息缺失');
    return C2cAd.fromJson(Map<String, dynamic>.from(data));
  }

  /// 收款方式列表。
  static Future<List<C2cPaymentMethod>> getPaymentMethods() async {
    final resp = await ApiClient.dio.get('/app-api/pay/c2c/payment-methods');
    final data = ApiClient.unwrap(resp);
    if (data is! List) return const [];
    return data
        .whereType<Map>()
        .map((e) => C2cPaymentMethod.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  /// 查询 KYC 申请（后端 pay 模块暂未提供，调用会 404——上层需捕获兜底）。
  static Future<C2cKycApplication?> getKycApplication() async {
    final resp = await ApiClient.dio.get('/app-api/pay/kyc/application');
    final data = ApiClient.unwrap(resp);
    if (data is! Map) return null;
    return C2cKycApplication.fromJson(Map<String, dynamic>.from(data));
  }

  /// 提交 KYC 申请（后端 pay 模块暂未提供，调用会 404——上层需捕获兜底）。
  static Future<C2cKycApplication> submitKyc({
    required String realName,
    String idType = 'id_card',
    required String idNumber,
    required String idFrontUrl,
    required String idBackUrl,
    String holdUrl = '',
  }) async {
    final resp = await ApiClient.dio.post(
      '/app-api/pay/kyc/application',
      data: {
        'realName': realName,
        'idType': idType,
        'idNumber': idNumber,
        'idFrontUrl': idFrontUrl,
        'idBackUrl': idBackUrl,
        'holdUrl': holdUrl,
      },
    );
    final data = ApiClient.unwrap(resp);
    if (data is! Map) throw ApiException(-1, '认证数据缺失');
    return C2cKycApplication.fromJson(Map<String, dynamic>.from(data));
  }

  /// 商户（信用）资料。
  static Future<C2cMerchantProfile> getMerchantProfile() async {
    final resp = await ApiClient.dio.get('/app-api/pay/c2c/merchant/profile');
    final data = ApiClient.unwrap(resp);
    if (data is! Map) throw ApiException(-1, '商户信用数据缺失');
    return C2cMerchantProfile.fromJson(Map<String, dynamic>.from(data));
  }

  /// 更新收款方式。
  static Future<C2cPaymentMethod> savePaymentMethod(
    int id, {
    required String type,
    required String accountName,
    required String accountNo,
    String? bankName,
    String? qrCodeUrl,
  }) async {
    final resp = await ApiClient.dio.put(
      '/app-api/pay/c2c/payment-methods/$id',
      data: {
        'type': type,
        'accountName': accountName,
        'accountNo': accountNo,
        'bankName': bankName ?? '',
        'qrCodeUrl': qrCodeUrl ?? '',
      },
    );
    final data = ApiClient.unwrap(resp);
    if (data is! Map) throw ApiException(-1, '支付方式数据缺失');
    return C2cPaymentMethod.fromJson(Map<String, dynamic>.from(data));
  }

  /// 新增收款方式。
  static Future<C2cPaymentMethod> createPaymentMethod({
    required String type,
    required String accountName,
    required String accountNo,
    String? bankName,
    String? qrCodeUrl,
  }) async {
    final resp = await ApiClient.dio.post(
      '/app-api/pay/c2c/payment-methods',
      data: {
        'type': type,
        'accountName': accountName,
        'accountNo': accountNo,
        'bankName': bankName ?? '',
        'qrCodeUrl': qrCodeUrl ?? '',
      },
    );
    final data = ApiClient.unwrap(resp);
    if (data is! Map) throw ApiException(-1, '支付方式数据缺失');
    return C2cPaymentMethod.fromJson(Map<String, dynamic>.from(data));
  }

  /// 启用/停用收款方式。
  static Future<void> setPaymentMethodEnabled(int id, bool enabled) async {
    final resp = await ApiClient.dio.put(
      '/app-api/pay/c2c/payment-methods/$id/enabled',
      queryParameters: {'enabled': enabled},
    );
    ApiClient.unwrap(resp);
  }

  /// 删除收款方式。
  static Future<void> deletePaymentMethod(int id) async {
    final resp = await ApiClient.dio.delete(
      '/app-api/pay/c2c/payment-methods/$id',
    );
    ApiClient.unwrap(resp);
  }

  /// 是否已设置交易密码。
  static Future<bool> hasTradePassword() async {
    final resp = await ApiClient.dio.get('/app-api/pay/trade-password/status');
    final data = ApiClient.unwrap(resp);
    return data is Map && data['set'] == true;
  }

  /// 设置交易密码（6 位数字；已开启谷歌验证时需附带 totpCode）。
  static Future<void> setTradePassword({
    required String password,
    String? totpCode,
  }) async {
    final resp = await ApiClient.dio.post(
      '/app-api/pay/trade-password/set',
      data: {
        'password': password,
        if (totpCode != null && totpCode.trim().isNotEmpty)
          'totpCode': totpCode.trim(),
      },
    );
    ApiClient.unwrap(resp);
  }

  /// 发布广告（需交易密码）。
  static Future<void> createAd({required Map<String, dynamic> data}) async {
    final resp = await ApiClient.dio.post('/app-api/pay/c2c/ads', data: data);
    ApiClient.unwrap(resp);
    // 卖单发布会冻结 USDT，广播余额刷新
    balanceRefreshSignal.add(null);
  }

  /// 广告下架。
  static Future<void> offlineAd(int id) async {
    final resp =
        await ApiClient.dio.put('/app-api/pay/c2c/ads/$id/offline', data: {});
    ApiClient.unwrap(resp);
    // 下架解冻 USDT，广播余额刷新
    balanceRefreshSignal.add(null);
  }

  /// 创建订单。
  static Future<C2cOrder> createOrder({required Map<String, dynamic> data}) async {
    final resp = await ApiClient.dio.post('/app-api/pay/c2c/orders', data: data);
    final map = ApiClient.unwrap(resp);
    if (map is! Map) throw ApiException(-1, '订单数据缺失');
    // 下单冻结 USDT，广播余额刷新
    balanceRefreshSignal.add(null);
    return C2cOrder.fromJson(Map<String, dynamic>.from(map));
  }

  /// 订单详情。
  static Future<C2cOrder> getOrderDetail(String orderNo) async {
    final resp = await ApiClient.dio.get('/app-api/pay/c2c/orders/$orderNo');
    final map = ApiClient.unwrap(resp);
    if (map is! Map) throw ApiException(-1, '订单数据缺失');
    return C2cOrder.fromJson(Map<String, dynamic>.from(map));
  }

  /// 我的订单分页（当前只取第一页）。
  static Future<C2cOrderPage> getOrders({String? status, int pageSize = 15}) async {
    final query = <String, dynamic>{'pageNo': 1, 'pageSize': pageSize};
    if (status != null) query['status'] = status;
    final resp = await ApiClient.dio.get(
      '/app-api/pay/c2c/orders',
      queryParameters: query,
    );
    final data = ApiClient.unwrap(resp);
    if (data is! Map) return const C2cOrderPage(total: 0, orders: []);
    final list = data['list'];
    return C2cOrderPage(
      total: _asInt(data['total']),
      orders: list is List
          ? list
              .whereType<Map>()
              .map((e) => C2cOrder.fromJson(Map<String, dynamic>.from(e)))
              .toList()
          : const [],
    );
  }

  /// 买家标记已付款（附付款凭证）。
  static Future<C2cOrder> markOrderPaid(
    String orderNo, {
    required List<String> proofUrls,
    String? paymentRemark,
  }) async {
    final resp = await ApiClient.dio.post(
      '/app-api/pay/c2c/orders/$orderNo/paid',
      data: {
        'proofUrls': proofUrls,
        if (paymentRemark != null && paymentRemark.trim().isNotEmpty)
          'paymentRemark': paymentRemark.trim(),
      },
    );
    return _parseOrder(resp);
  }

  /// 发起申诉。
  static Future<C2cOrder> appealOrder(
    String orderNo, {
    String? reason,
    List<String> evidenceUrls = const [],
  }) async {
    final resp = await ApiClient.dio.post(
      '/app-api/pay/c2c/orders/$orderNo/appeal',
      data: {
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
        if (evidenceUrls.isNotEmpty) 'evidenceUrls': evidenceUrls,
      },
    );
    return _parseOrder(resp);
  }

  /// 查询申诉详情。
  static Future<C2cAppeal> getAppeal(String orderNo) async {
    final resp = await ApiClient.dio.get(
      '/app-api/pay/c2c/orders/$orderNo/appeal',
    );
    final map = ApiClient.unwrap(resp);
    if (map is! Map) throw ApiException(-1, '申诉数据缺失');
    return C2cAppeal.fromJson(Map<String, dynamic>.from(map));
  }

  /// 取消订单。
  static Future<C2cOrder> cancelOrder(String orderNo, {String? reason}) async {
    final resp = await ApiClient.dio.post(
      '/app-api/pay/c2c/orders/$orderNo/cancel',
      data: {
        if (reason != null && reason.isNotEmpty) 'reason': reason,
        'clientRequestId': 'cancel-${DateTime.now().microsecondsSinceEpoch}',
      },
    );
    // 取消解冻 USDT，广播余额刷新
    balanceRefreshSignal.add(null);
    return _parseOrder(resp);
  }

  /// 卖家确认放币（需交易密码）。
  static Future<C2cOrder> releaseOrder(
    String orderNo, {
    required String tradePassword,
  }) async {
    final resp = await ApiClient.dio.post(
      '/app-api/pay/c2c/orders/$orderNo/release',
      data: {
        'tradePassword': tradePassword,
        'clientRequestId': 'release-${DateTime.now().microsecondsSinceEpoch}',
      },
    );
    // 放币转出 USDT，广播余额刷新
    balanceRefreshSignal.add(null);
    return _parseOrder(resp);
  }

  /// 订单 IM 沟通上下文（对端用户编号 + 是否可发消息）。
  static Future<C2cOrderImContext> getOrderImContext(String orderNo) async {
    final resp = await ApiClient.dio.get(
      '/app-api/pay/c2c/orders/$orderNo/im-context',
    );
    final map = ApiClient.unwrap(resp);
    if (map is! Map) throw ApiException(-1, '沟通上下文缺失');
    return C2cOrderImContext.fromJson(Map<String, dynamic>.from(map));
  }

  static C2cOrder _parseOrder(Response resp) {
    final map = ApiClient.unwrap(resp);
    if (map is! Map) throw ApiException(-1, '订单数据缺失');
    return C2cOrder.fromJson(Map<String, dynamic>.from(map));
  }
}

class C2cMeta {
  const C2cMeta({required this.fiats, required this.markPaidMinSeconds});

  factory C2cMeta.fromJson(Map<String, dynamic> j) => C2cMeta(
    fiats: (j['fiats'] as List? ?? const []).map((e) => '$e').toList(),
    markPaidMinSeconds: _asInt(j['markPaidMinSeconds']),
  );

  final List<String> fiats;
  final int markPaidMinSeconds;
}

class C2cPaymentMethod {
  const C2cPaymentMethod({
    required this.id,
    required this.type,
    required this.accountName,
    required this.accountNoMasked,
    required this.bankName,
    required this.enabled,
  });

  factory C2cPaymentMethod.fromJson(Map<String, dynamic> j) =>
      C2cPaymentMethod(
        id: _asInt(j['id']),
        type: j['type']?.toString() ?? '',
        accountName: j['accountName']?.toString() ?? '',
        accountNoMasked: j['accountNoMasked']?.toString() ?? '',
        bankName: j['bankName']?.toString() ?? '',
        enabled: j['enabled'] == true,
      );

  final int id;
  final String type, accountName, accountNoMasked, bankName;
  final bool enabled;
}

class C2cKycApplication {
  const C2cKycApplication({
    required this.realName,
    required this.status,
    this.id = 0,
    this.idType = 'id_card',
    this.idNumber = '',
    this.idNumberMasked = '',
    this.idFrontUrl = '',
    this.idBackUrl = '',
    this.holdUrl = '',
    this.rejectReason,
    this.auditTime = 0,
    this.createTime = 0,
  });

  factory C2cKycApplication.fromJson(Map<String, dynamic> j) =>
      C2cKycApplication(
        realName: j['realName']?.toString() ?? '',
        status: j['status']?.toString() ?? '',
        id: _asInt(j['id']),
        idType: j['idType']?.toString() ?? 'id_card',
        idNumber: j['idNumber']?.toString() ?? '',
        idNumberMasked: j['idNumberMasked']?.toString() ?? '',
        idFrontUrl: j['idFrontUrl']?.toString() ?? '',
        idBackUrl: j['idBackUrl']?.toString() ?? '',
        holdUrl: j['holdUrl']?.toString() ?? '',
        rejectReason: j['rejectReason']?.toString(),
        auditTime: _asMs(j['auditTime']),
        createTime: _asMs(j['createTime']),
      );

  final int id;
  final String realName;
  final String status;
  final String idType, idNumber, idNumberMasked;
  final String idFrontUrl, idBackUrl, holdUrl;
  final String? rejectReason;
  final int auditTime, createTime;
}

class C2cMerchantProfile {
  const C2cMerchantProfile({
    required this.creditScore,
    required this.merchantLevel,
    required this.completedCount,
    required this.completionRate30d,
    required this.avgReleaseSeconds,
    required this.appealRate,
    required this.appealLostRate,
    required this.buyerCancelRate,
    required this.certifiedTag,
    required this.statsUpdatedAt,
  });

  factory C2cMerchantProfile.fromJson(Map<String, dynamic> j) =>
      C2cMerchantProfile(
        creditScore: _asInt(j['creditScore']),
        merchantLevel: j['merchantLevel']?.toString() ?? 'L1',
        completedCount: _asInt(j['completedCount']),
        completionRate30d: asNum(j['completionRate30d']),
        avgReleaseSeconds: _asInt(j['avgReleaseSeconds']),
        appealRate: asNum(j['appealRate']),
        appealLostRate: asNum(j['appealLostRate']),
        buyerCancelRate: asNum(j['buyerCancelRate']),
        certifiedTag: j['certifiedTag'] == true,
        statsUpdatedAt: _asMs(j['statsUpdatedAt']),
      );

  final int creditScore;
  final String merchantLevel;
  final int completedCount;
  final num completionRate30d;
  final int avgReleaseSeconds;
  final num appealRate, appealLostRate, buyerCancelRate;
  final bool certifiedTag;
  final int statsUpdatedAt;
}

class C2cOrder {
  const C2cOrder({
    required this.orderNo,
    required this.adId,
    required this.price,
    required this.usdtAmount,
    required this.fiatAmount,
    required this.fee,
    required this.status,
    required this.cancelReason,
    required this.payExpireAt,
    this.releaseExpireAt = 0,
    required this.sellerSnapshot,
    this.fiatCode = 'CNY',
    this.createTime = 0,
    this.myRole = '',
  });

  factory C2cOrder.fromJson(Map<String, dynamic> j) => C2cOrder(
    orderNo: j['orderNo']?.toString() ?? '',
    adId: _asInt(j['adId']),
    price: asNum(j['price']).toDouble(),
    usdtAmount: asNum(j['usdtAmount']).toDouble(),
    fiatAmount: asNum(j['fiatAmount']).toDouble(),
    fee: asNum(j['fee']).toDouble(),
    status: j['status']?.toString() ?? '',
    cancelReason: j['cancelReason']?.toString(),
    payExpireAt: _asMs(j['payExpireAt']),
    releaseExpireAt: _asMs(j['releaseExpireAt']),
    fiatCode: j['fiatCode']?.toString() ?? 'CNY',
    createTime: _asMs(j['createTime']),
    myRole: j['myRole']?.toString() ?? '',
    sellerSnapshot: j['sellerPaymentSnapshot'] is Map
        ? Map<String, dynamic>.from(j['sellerPaymentSnapshot'] as Map)
        : const {},
  );

  final String orderNo, status;
  final String? cancelReason;
  final String fiatCode, myRole;
  final int adId, payExpireAt, releaseExpireAt;
  final int createTime;
  final double price, usdtAmount, fiatAmount, fee;
  final Map<String, dynamic> sellerSnapshot;

  /// 当前登录用户是否卖方（订单 myRole）。
  bool get isSellerRole => myRole == 'seller';
}

class C2cOrderPage {
  const C2cOrderPage({required this.total, required this.orders});
  final int total;
  final List<C2cOrder> orders;
}

class C2cAppeal {
  const C2cAppeal({
    required this.status,
    required this.reason,
    required this.evidenceUrls,
  });

  factory C2cAppeal.fromJson(Map<String, dynamic> j) => C2cAppeal(
    status: j['status']?.toString() ?? '',
    reason: j['reason']?.toString() ?? '',
    evidenceUrls: (j['evidenceUrls'] as List? ?? const [])
        .map((e) => '$e')
        .toList(),
  );

  final String status;
  final String reason;
  final List<String> evidenceUrls;
}

class C2cAd {
  const C2cAd({
    required this.id,
    required this.userNickname,
    required this.side,
    required this.fiatCode,
    required this.status,
    required this.rejectReason,
    required this.remark,
    required this.createTime,
    required this.merchantLevelSnapshot,
    this.merchantLevel = '',
    required this.totalAmount,
    required this.paymentMethodIds,
    required this.paymentMethods,
    required this.price,
    required this.remainingAmount,
    required this.minSingle,
    required this.maxSingle,
    required this.creditScore,
    required this.completedCount,
    required this.completionRate30d,
    required this.paymentTypes,
  });

  factory C2cAd.fromJson(Map<String, dynamic> j) => C2cAd(
    id: _asInt(j['id']),
    userNickname: j['userNickname']?.toString() ?? '',
    side: j['side']?.toString() ?? 'sell',
    fiatCode: j['fiatCode']?.toString() ?? 'CNY',
    status: j['status']?.toString() ?? '',
    rejectReason: j['rejectReason']?.toString(),
    remark: j['remark']?.toString() ?? '',
    createTime: _asMs(j['createTime']),
    merchantLevelSnapshot: j['merchantLevelSnapshot']?.toString() ?? '普通',
    merchantLevel: j['merchantLevel']?.toString() ?? '',
    totalAmount: asNum(j['totalAmount']).toDouble(),
    paymentMethodIds: (j['paymentMethodIds'] as List? ?? const [])
        .map(asNum)
        .map((e) => e.toInt())
        .toList(),
    paymentMethods: (j['paymentMethods'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => C2cPaymentMethod.fromJson(Map<String, dynamic>.from(e)))
        .toList(),
    price: asNum(j['price']).toDouble(),
    remainingAmount: asNum(j['remainingAmount']).toDouble(),
    minSingle: asNum(j['minSingle']).toDouble(),
    maxSingle: asNum(j['maxSingle']).toDouble(),
    creditScore: _asInt(j['creditScore']),
    completedCount: _asInt(j['completedCount']),
    completionRate30d: asNum(j['completionRate30d']).toDouble(),
    paymentTypes: (j['paymentMethods'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => e['type']?.toString() ?? '')
        .toList(),
  );

  final String side, fiatCode, status;
  final String merchantLevelSnapshot;
  final String merchantLevel;
  final int id;
  final String userNickname;
  final int createTime;
  final String? rejectReason;
  final String remark;
  final double totalAmount;
  final List<int> paymentMethodIds;
  final List<C2cPaymentMethod> paymentMethods;
  final double price, remainingAmount, minSingle, maxSingle, completionRate30d;
  final int creditScore, completedCount;
  final List<String> paymentTypes;
}

class C2cOrderImContext {
  const C2cOrderImContext({
    required this.orderNo,
    required this.peerUserId,
    required this.canSendMessage,
  });

  factory C2cOrderImContext.fromJson(Map<String, dynamic> j) =>
      C2cOrderImContext(
        orderNo: j['orderNo']?.toString() ?? '',
        peerUserId: _asInt(j['peerUserId']),
        canSendMessage: j['canSendMessage'] == true,
      );

  final String orderNo;
  final int peerUserId;
  final bool canSendMessage;
}
