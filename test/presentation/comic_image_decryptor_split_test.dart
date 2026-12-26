import 'package:deepcloud_mobile/presentation/pages/reader/comic_image_decryptor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('真实黄果短剧 @image= 封面可拆分且脚本含 crypto 闭包', () {
    const raw = r'''https://pic.bnghgs.cn/upload_01/upload/20261223/2026122316311151943.jpeg?auth_key=1798183187-0-0-002e796feeb64aeb8f455617f70b2219@image=.js:(() => {
    const CryptoUtil = $.require("hiker://assets/crypto-java.js");
    let key = CryptoUtil.Data.parseUTF8("f5d965df75336270");
    let iv = CryptoUtil.Data.parseUTF8("97b60394abc2fbe1");
    let textData = CryptoUtil.Data.parseInputStream(input);
    let encrypted = CryptoUtil.AES.decrypt(textData, key, {
        mode: "AES/CBC/PKCS7Padding",
        iv: iv
    });
    return encrypted.toInputStream();
}
)()''';
    final spec = ComicImageDecryptor.splitImageAndJs(raw);
    expect(spec, isNotNull);
    expect(spec!.sourceUrl.startsWith('https://pic.bnghgs.cn/'), isTrue);
    expect(spec.sourceUrl.contains('@'), isFalse);
    expect(spec.jsCode, contains('hiker://assets/crypto-java.js'));
    expect(spec.jsCode, contains('AES.decrypt'));
    expect(spec.jsCode, contains('toInputStream'));
  });
}
