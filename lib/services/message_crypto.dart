import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:pointycastle/export.dart';

/// IM 消息内容解密（AES-256-GCM）：
///
/// 后端对私聊/群聊消息的 content 做加密下发，客户端收信后解密显示。
/// 密文格式（后端约定）：`base64( iv(12字节) + ciphertext + tag(16字节) )`。
class MessageCrypto {
  MessageCrypto._();

  /// 当前约定的内容密钥（base64，32 字节 AES-256）。
  /// 正式下发渠道后续再替换（接口下发/登录协商），先与后端保持一致。
  static const String _keyBase64 =
      'nOqdLk0CNRkENKOZUBd6hVZVqaUGwLLk4kYaPpVkJjE=';

  /// 解密消息内容：
  /// - 输入：base64 密文（含 iv + tag）；
  /// - 成功返回明文；密文格式非法 / tag 校验失败 / 非本密钥加密 → null。
  ///
  /// 非加密内容（旧消息/未加密字段）不是合法 base64 或长度不足时返回 null，
  /// 由调用方决定回退显示原文。
  static String? decrypt(String base64Cipher) {
    return decryptWithKey(base64Cipher, _keyBase64);
  }

  /// 指定密钥版本（解密测试/多密钥场景）。
  static String? decryptWithKey(String base64Cipher, String keyBase64) {
    try {
      final Uint8List all;
      final Uint8List keyBytes;
      try {
        all = base64Decode(base64Cipher);
        keyBytes = base64Decode(keyBase64);
      } catch (_) {
        return null; // 非 base64
      }
      // 格式：iv(12) + ciphertext + tag(16)。tag 之外至少要有密文，
      // 且密文与 tag 至少 16+1 字节才可能是 GCM 输出。
      if (all.length < 12 + 16 + 1 || keyBytes.length != 32) {
        return null;
      }
      final iv = Uint8List.sublistView(all, 0, 12);
      final ctAndTag = Uint8List.sublistView(all, 12);
      final cipher = GCMBlockCipher(AESEngine())
        ..init(
          false,
          AEADParameters(KeyParameter(keyBytes), 16 * 8, iv, Uint8List(0)),
        );
      final clear = cipher.process(ctAndTag);
      return utf8.decode(clear);
    } catch (e) {
      // tag 校验失败等：返回 null 由调用方回退
      debugPrint('[MessageCrypto] 解密失败: $e');
      return null;
    }
  }
}
