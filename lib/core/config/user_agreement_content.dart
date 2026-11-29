/// 协议分节条目模型
class UserAgreementSection {
  final String title;
  final String body;

  const UserAgreementSection({
    required this.title,
    required this.body,
  });
}

/// 墨海云笈用户协议与免责声明单一数据源
class UserAgreementContent {
  UserAgreementContent._();

  static const String version = '1.0';
  static const String effectiveDate = '2026-11-29';
  static const String title = '用户协议与免责声明';
  static const String summary =
      '欢迎使用墨海云笈。在安装并首次使用前，请仔细阅读并确认以下条款。';

  static const List<UserAgreementSection> sections = [
    UserAgreementSection(
      title: '1. 软件定位与低代码编辑器声明',
      body:
          '墨海云笈是一款纯白盒低代码编辑器与跨端规则沙箱调试工具，仅提供可视化页面编排、脚本编辑、DOM 结构解析与本地受控执行环境。软件本身不内置、不预装、不存储、不分发任何第三方业务数据或外部站点内容，首次安装保持纯净零数据白盒状态。',
    ),
    UserAgreementSection(
      title: '2. 用户自主编写、导入与合规责任',
      body:
          '您在编辑器中创建、调试或运行的所有低代码工程、页面规则、插件脚本及外部配置源，均由您自主编写、显式导入或主动连接第三方仓库获取。相关内容与数据源的知识产权归原作者及权利方所有；您应严格遵守所在地法律法规及目标站点使用规范，因编写、导入或使用非合规代码与规则产生的一切法律责任与争议由您自行承担。',
    ),
    UserAgreementSection(
      title: '3. 本地数据存储与隐私保护',
      body:
          '低代码工程文件、页面配置、本地调试缓存及私有凭据（如本地令牌与同步配置）均优先保存在您本设备的受保护应用沙箱中。除非您主动开启云端同步、WebDAV 备份或局域网互传，否则软件不会主动向任何外部服务器上传您的私有工程与个人数据。',
    ),
    UserAgreementSection(
      title: '4. 技术学习与测试版免责条款',
      body:
          '本软件用于低代码开发学习、跨端界面编排与技术验证，按“现状”提供服务。开发者不对第三方导入脚本、外部配置源的可用性、持续性、安全性或执行结果准确性作任何明示或暗示担保，亦不对因不可抗力、网络波动或第三方变更导致的损失承担责任。',
    ),
    UserAgreementSection(
      title: '5. 协议确认与条款更新',
      body:
          '点击“同意并继续”即表示您已充分理解并自愿接受本协议全部条款；如您不同意其中任何内容，请点击“不同意并退出”停止使用并可自行卸载本应用。后续若协议发生实质性修订，应用将再次提示您确认。',
    ),
  ];

  /// 导出纯文本版本（便于用户复制留存）
  static String toPlainText() {
    final buffer = StringBuffer()
      ..writeln('《墨海云笈 $title》')
      ..writeln('协议版本：v$version  |  更新日期：$effectiveDate')
      ..writeln()
      ..writeln(summary)
      ..writeln();
    for (final section in sections) {
      buffer
        ..writeln(section.title)
        ..writeln(section.body)
        ..writeln();
    }
    return buffer.toString().trim();
  }
}
