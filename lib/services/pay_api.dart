import 'dart:async';

import 'api_client.dart';

/// 钱包余额刷新信号（broadcast）：充值/提现/C2C 交易完成后、
/// 从设置类页面返回「我的」、或切换到「我的」tab 时广播；
/// 余额胶囊（me_page）订阅后重新拉取余额。
final balanceRefreshSignal = StreamController<void>.broadcast();

/// 宽松数值解析：兼容 num / 数字字符串 / null。
num asNum(dynamic value) {
  if (value is num) return value;
  return num.tryParse(value?.toString() ?? '') ?? 0;
}

/// 宽松时间解析：兼容时间戳（num / 数字字符串）与 date-time 字符串。
DateTime? _parseDateTime(dynamic value) {
  if (value == null) return null;
  if (value is num) return DateTime.fromMillisecondsSinceEpoch(value.toInt());
  final str = value.toString();
  if (str.isEmpty) return null;
  final dt = DateTime.tryParse(str);
  if (dt != null) return dt;
  final ts = int.tryParse(str);
  if (ts != null && ts > 0) {
    return DateTime.fromMillisecondsSinceEpoch(
        str.length <= 10 ? ts * 1000 : ts);
  }
  return null;
}

/// 宽松 int 解析：兼容 num / 数字字符串 / null。
int _asInt(dynamic value) => asNum(value).toInt();

/// Pay 钱包接口（后端 pay 模块，路径 /app-api/pay/wallet/*，
/// 由 one_u 项目的 oneu/wallet 迁移而来；IM 端只保留余额/充值/提现，
/// 不含转账系列）。
class PayApi {
  /// 查询钱包余额（USDT）。
  static Future<WalletBalance> getBalance() async {
    final resp = await ApiClient.dio.get('/app-api/pay/wallet/balance');
    final data = ApiClient.unwrap(resp);
    if (data is! Map) return const WalletBalance(balance: 0, frozen: 0, commissionBalance: 0);
    return WalletBalance.fromJson(Map<String, dynamic>.from(data));
  }

  /// 创建充值订单：返回充值地址/链/应付金额/有效期等。
  static Future<DepositOrder> createDepositOrder({
    required num amount,
    required String chain,
  }) async {
    final resp = await ApiClient.dio.post(
      '/app-api/pay/wallet/deposit-orders',
      data: {'amount': amount, 'chain': chain},
    );
    final data = ApiClient.unwrap(resp);
    if (data is! Map) throw ApiException(-1, '订单信息缺失');
    return DepositOrder.fromJson(Map<String, dynamic>.from(data));
  }

  /// 查询单个充值订单（轮询支付状态用）。
  static Future<DepositOrder> getDepositOrder(String orderNo) async {
    final resp = await ApiClient.dio.get(
      '/app-api/pay/wallet/deposit-orders/$orderNo',
    );
    final data = ApiClient.unwrap(resp);
    if (data is! Map) throw ApiException(-1, '订单信息缺失');
    return DepositOrder.fromJson(Map<String, dynamic>.from(data));
  }

  /// 分页查询充值订单。
  static Future<DepositOrderPage> getDepositOrders({
    required int pageNo,
    required int pageSize,
  }) async {
    final resp = await ApiClient.dio.get(
      '/app-api/pay/wallet/deposit-orders',
      queryParameters: {'pageNo': pageNo, 'pageSize': pageSize},
    );
    final data = ApiClient.unwrap(resp);
    if (data is! Map) return const DepositOrderPage(total: 0, list: []);
    return DepositOrderPage.fromJson(Map<String, dynamic>.from(data));
  }

  /// 分页查询提现记录。
  static Future<WalletWithdrawalPage> getWithdrawals({
    required int pageNo,
    required int pageSize,
  }) async {
    final resp = await ApiClient.dio.get(
      '/app-api/pay/wallet/withdrawals',
      queryParameters: {'pageNo': pageNo, 'pageSize': pageSize},
    );
    final data = ApiClient.unwrap(resp);
    if (data is! Map) return const WalletWithdrawalPage(total: 0, list: []);
    return WalletWithdrawalPage.fromJson(Map<String, dynamic>.from(data));
  }

  /// 提现（USDT 到链上地址，需交易密码）。
  static Future<void> withdraw({
    required num amount,
    required String toAddress,
    required String tradePassword,
  }) async {
    final resp = await ApiClient.dio.post(
      '/app-api/pay/wallet/withdraw',
      data: {
        'amount': amount,
        'toAddress': toAddress,
        'accountType': 1,
        'tradePassword': tradePassword,
      },
    );
    ApiClient.unwrap(resp);
  }

  /// 提现配置（最低提现金额 + 手续费比例）。
  static Future<WithdrawConfig> getWithdrawConfig() async {
    final resp = await ApiClient.dio.get('/app-api/pay/wallet/withdraw-config');
    final data = ApiClient.unwrap(resp);
    if (data is! Map) throw ApiException(-1, '获取提现配置失败');
    return WithdrawConfig.fromJson(Map<String, dynamic>.from(data));
  }

  /// 取消充值订单。
  static Future<void> cancelDepositOrder(String orderNo) async {
    final resp = await ApiClient.dio.post(
      '/app-api/pay/wallet/deposit-orders/$orderNo/cancel',
      data: const {},
    );
    ApiClient.unwrap(resp);
  }
}

/// 提现配置（最低提现金额 + 手续费比例）。
class WithdrawConfig {
  const WithdrawConfig({required this.withdrawMin, required this.feeRate});

  factory WithdrawConfig.fromJson(Map<String, dynamic> json) => WithdrawConfig(
        withdrawMin: asNum(json['withdrawMin']).toDouble(),
        feeRate: asNum(json['feeRate']).toDouble(),
      );

  /// 最低提现金额（USDT）。
  final double withdrawMin;

  /// 手续费比例（如 0.05 = 5%）。
  final double feeRate;
}

/// 钱包余额。
class WalletBalance {  const WalletBalance({
    required this.balance,
    required this.frozen,
    required this.commissionBalance,
  });

  factory WalletBalance.fromJson(Map<String, dynamic> json) => WalletBalance(
        balance: asNum(json['balance']),
        frozen: asNum(json['frozen']),
        commissionBalance: asNum(json['commissionBalance']),
      );

  /// 可用 USDT 余额。
  final num balance;
  final num frozen;
  final num commissionBalance;
}

/// 充值订单。
class DepositOrder {
  const DepositOrder({
    required this.orderNo,
    required this.chain,
    required this.depositAddress,
    required this.requestAmount,
    required this.payableAmount,
    required this.networkLabel,
    required this.token,
    required this.expiresAt,
    required this.status,
    this.txHash,
  });

  factory DepositOrder.fromJson(Map<String, dynamic> json) => DepositOrder(
        orderNo: '${json['orderNo'] ?? ''}',
        chain: '${json['chain'] ?? ''}',
        depositAddress: '${json['depositAddress'] ?? ''}',
        requestAmount: asNum(json['requestAmount']).toDouble(),
        payableAmount: asNum(json['payableAmount']).toDouble(),
        networkLabel: '${json['networkLabel'] ?? ''}',
        token: '${json['token'] ?? ''}',
        expiresAt: _parseDateTime(json['expiresAt']),
        status: _asInt(json['status']),
        txHash: json['txHash']?.toString(),
      );

  final String orderNo;
  final String chain;
  final String depositAddress;
  final double requestAmount;
  final double payableAmount;
  final String networkLabel;
  final String token;
  final DateTime? expiresAt;
  final int status;
  final String? txHash;

  bool get isExpired => expiresAt != null && DateTime.now().isAfter(expiresAt!);
}

/// 充值订单分页。
class DepositOrderPage {
  const DepositOrderPage({required this.total, required this.list});

  factory DepositOrderPage.fromJson(Map<String, dynamic> json) {
    final rawList = json['list'];
    return DepositOrderPage(
      total: _asInt(json['total']),
      list: rawList is List
          ? rawList
              .whereType<Map>()
              .map((e) => DepositOrder.fromJson(Map<String, dynamic>.from(e)))
              .toList()
          : const [],
    );
  }

  final int total;
  final List<DepositOrder> list;
}

/// 提现记录分页。
class WalletWithdrawalPage {
  const WalletWithdrawalPage({required this.total, required this.list});

  factory WalletWithdrawalPage.fromJson(Map<String, dynamic> json) {
    final rawList = json['list'];
    return WalletWithdrawalPage(
      total: _asInt(json['total']),
      list: rawList is List
          ? rawList
              .whereType<Map>()
              .map(
                  (e) => WalletWithdrawalRecord.fromJson(Map<String, dynamic>.from(e)))
              .toList()
          : const [],
    );
  }

  final int total;
  final List<WalletWithdrawalRecord> list;
}

/// 提现记录。
class WalletWithdrawalRecord {
  const WalletWithdrawalRecord({
    required this.id,
    required this.amount,
    required this.fee,
    required this.toAddress,
    required this.status,
    required this.createTime,
    this.txHash,
  });

  factory WalletWithdrawalRecord.fromJson(Map<String, dynamic> json) =>
      WalletWithdrawalRecord(
        id: _asInt(json['id']),
        amount: asNum(json['amount']),
        fee: asNum(json['fee']),
        toAddress: '${json['toAddress'] ?? ''}',
        status: _asInt(json['status']),
        txHash: json['txHash']?.toString(),
        createTime: _parseDateTime(json['createTime']),
      );

  final int id;
  final num amount;
  final num fee;
  final String toAddress;
  final int status;
  final String? txHash;
  final DateTime? createTime;
}

/// 金额展示格式化：整数不带小数、小数最多 6 位并去尾零。
String formatWalletAmount(num value) {
  if (value == value.roundToDouble()) return value.toInt().toString();
  return value.toStringAsFixed(6).replaceFirst(RegExp(r'\.?0+$'), '');
}
