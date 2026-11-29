import '../../domain/dsl/deep_page_models.dart';

/// 内置纯白盒小程序工具包注册表（零商业站点/零预置凭据）
///
/// 当宿主壳（如「影客」）通过 `callProvider` 或跨应用 `navigate` 引入标准能力小程序时，
/// 若用户尚未单独导入对应规则包，由此中立白盒兜底解析器提供标准协议包定义。
class BuiltinToolkitRegistry {
  BuiltinToolkitRegistry._();

  static DeepAppPackage? findById(String appId) {
    if (appId == 'toolkit-netdisk-accounts') {
      return _buildNetdiskAccountsPackage();
    }
    return null;
  }

  static DeepAppPackage _buildNetdiskAccountsPackage() {
    Map<String, dynamic> row(String provider, String title, String iconColor) => {
          'id': 'na_row_$provider',
          'type': 'ListRow',
          'props': {
            'icon': 'cloud',
            'iconColor': iconColor,
            'title': title,
            'trailing': '\${state.statuses.$provider.statusText}',
          },
          'onClick': [
            {'type': 'openHost', 'target': 'toolkitNetdiskAccount', 'provider': provider},
            {'type': 'fetchPipeline', 'pipeline': 'getAccountStatuses', 'assignTo': 'state.statuses'},
          ],
        };

    return DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'app': {
        'id': 'toolkit-netdisk-accounts',
        'name': '网盘账号',
        'version': 1,
        'entryPage': 'home',
        'description': '纯白盒 TVBox 网盘账号本机凭据管理小程序（支持夸克、UC、百度网盘）。',
      },
      'styleRecipe': {'preset': 'editorial', 'chrome': 'app-shell', 'surfaceMode': 'auto'},
      'roles': ['stream-resolver'],
      'exports': {
        'pipelines': {
          'getAccountStatuses': {'description': '读取网盘账号本机登录状态'},
          'listAccounts': {'description': '列举网盘账号条目'},
          'getProviderCredential': {'description': '读取指定网盘本机 Cookie'},
          'saveAccountCredential': {'description': '保存指定网盘本机 Cookie'},
          'logoutProvider': {'description': '清除指定网盘本机凭据'},
          'resolveSharePlay': {'description': '解析网盘分享播放地址'},
        },
      },
      'pipelines': {
        'getAccountStatuses': {
          'steps': [
            {'op': 'hostQuery', 'target': 'toolkit', 'toolkit': 'netdiskAccounts', 'action': 'statuses'}
          ],
        },
        'listAccounts': {
          'steps': [
            {'op': 'hostQuery', 'target': 'toolkit', 'toolkit': 'netdiskAccounts', 'action': 'list'}
          ],
        },
        'getProviderCredential': {
          'steps': [
            {'op': 'hostQuery', 'target': 'toolkit', 'toolkit': 'netdiskAccounts', 'action': 'getCredential', 'provider': '\${params.provider}'}
          ],
        },
        'saveAccountCredential': {
          'steps': [
            {
              'op': 'hostQuery',
              'target': 'toolkit',
              'toolkit': 'netdiskAccounts',
              'action': 'save',
              'provider': '\${params.provider}',
              'cookie': '\${params.cookie}',
              'accountName': '\${params.accountName}',
            }
          ],
        },
        'logoutProvider': {
          'steps': [
            {'op': 'hostQuery', 'target': 'toolkit', 'toolkit': 'netdiskAccounts', 'action': 'logout', 'provider': '\${params.provider}'}
          ],
        },
        'resolveSharePlay': {
          'steps': [
            {
              'op': 'hostQuery',
              'target': 'toolkit',
              'toolkit': 'netdiskAccounts',
              'action': 'resolveShare',
              'url': '\${params.url}',
              'passcode': '\${params.passcode}',
            }
          ],
        },
      },
      'pages': {
        'home': {
          'title': '网盘账号',
          'targets': ['desktop', 'mobile'],
          'state': {
            'activeView': 'home',
            'statuses': {
              'quark': {'loggedIn': false, 'statusText': '未登录'},
              'uc': {'loggedIn': false, 'statusText': '未登录'},
              'baidu': {'loggedIn': false, 'statusText': '未登录'},
              'alipan': {'loggedIn': false, 'statusText': '未登录'},
              'summaryText': '未登录',
            },
          },
          'onLoad': [
            {'type': 'fetchPipeline', 'pipeline': 'getAccountStatuses', 'assignTo': 'state.statuses'},
          ],
          'root': {
            'id': 'na_shell',
            'type': 'SidebarShell',
            'props': {
              'brandTitle': '网盘账号',
              'activeValue': '\${state.activeView}',
              'sections': [
                {
                  'items': [
                    {'label': '网盘账号', 'value': 'home', 'icon': 'cloud'}
                  ],
                }
              ],
              'footerItems': const [],
            },
            'children': [
              {
                'id': 'na_views',
                'type': 'ViewSwitch',
                'bind': '\${state.activeView}',
                'children': [
                  {
                    'id': 'na_view_home',
                    'type': 'Column',
                    'props': {'viewKey': 'home', 'centered': true, 'maxWidth': 680, 'gap': 14},
                    'children': [
                      {
                        'id': 'na_lbl_title',
                        'type': 'Text',
                        'props': {'text': '网盘账号', 'size': 'xs', 'tone': 'muted', 'weight': 'semibold'},
                      },
                      {
                        'id': 'na_group_accounts',
                        'type': 'ListGroup',
                        'children': [
                          row('quark', '夸克网盘', 'blue'),
                          row('uc', 'UC 网盘', 'amber'),
                          row('baidu', '百度网盘', 'purple'),
                          row('alipan', '阿里云盘', 'indigo'),
                        ],
                      },
                      {
                        'id': 'na_lbl_footer',
                        'type': 'Text',
                        'props': {
                          'text': '支持夸克、UC、百度、阿里云盘扫码或 Cookie 登录，凭据仅保存在本机。',
                          'size': 'xs',
                          'tone': 'muted',
                          'maxLines': 3,
                        },
                      },
                    ],
                  },
                ],
              },
            ],
          },
        },
      },
    });
  }
}
