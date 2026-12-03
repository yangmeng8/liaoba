import 'package:flutter_test/flutter_test.dart';
import 'package:liaoba/services/message_crypto.dart';

/// AES-GCM 消息解密验证（数据由后端加密生成，用于确认格式/密钥链路一致）。
void main() {
  test('解密后端加密的消息内容', () {
    const cipher =
        'cTO1ZJnCg4iFb4IbD5+1X4iHl4UuIH7/r8z5Tao1rmRHBFDc76vZEjGZYMPS5z2y';
    expect(MessageCrypto.decrypt(cipher), '芋道IM测试消息');
  });

  test('非法输入返回 null（不抛异常）', () {
    expect(MessageCrypto.decrypt(''), isNull);
    expect(MessageCrypto.decrypt('不是密文'), isNull);
    // 长度不足（短于 iv+tag 最小长度）
    expect(MessageCrypto.decrypt('AAAAAAAA'), isNull);
  });

  test('错误密钥返回 null（tag 校验失败）', () {
    const cipher =
        'cTO1ZJnCg4iFb4IbD5+1X4iHl4UuIH7/r8z5Tao1rmRHBFDc76vZEjGZYMPS5z2y';
    expect(
      MessageCrypto.decryptWithKey(
        cipher,
        'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=', // 任意非约定密钥
      ),
      isNull,
    );
  });
}
