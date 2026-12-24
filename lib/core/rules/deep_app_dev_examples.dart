/// 墨海原生 DeepPage DSL v1 / v2 / v3 中立开发示例与管道算子说明（零真实站点脚本）
class DeepAppDevExamples {
  DeepAppDevExamples._();

  /// 完整可校验的 HTML 门户类 DeepApp 最小示例（含首页、搜索、详情与管道）
  static const Map<String, dynamic> minimalHtmlPortalApp = {
    'kind': 'DeepApp',
    'schemaVersion': '1.0',
    'app': {
      'id': 'example.portal.demo',
      'name': '示例原生门户应用',
      'version': 1,
      'entryPage': 'home',
      'author': 'dev',
      'description': '最小可运行 DeepPage DSL v1 示例（100% 占位地址）',
    },
    'styleRecipe': {
      'preset': 'cinema',
      'chrome': 'app-shell',
      'surfaceMode': 'auto',
    },
    'roles': ['searchable-source'],
    'pipelines': {
      'fetchHome': {
        'steps': [
          {
            'op': 'http',
            'url': 'https://example.invalid/list?cat=\${state.category}&pg=\${state.page}',
            'method': 'GET',
          },
          {
            'op': 'htmlExtract',
            'baseUrl': 'https://example.invalid',
            'list': 'ul.vod-list > li',
            'fields': {
              'id': 'a@data-id|a@href',
              'title': 'a@title|.title@text',
              'cover': 'img@data-original|img@src|absUrl',
              'badge': '.badge@text',
              'url': 'a@href|absUrl',
            },
          },
        ],
      },
      'searchMedia': {
        'steps': [
          {
            'op': 'http',
            'url': 'https://example.invalid/search?wd=\${state.keyword}',
            'method': 'GET',
          },
          {
            'op': 'htmlExtract',
            'baseUrl': 'https://example.invalid',
            'list': '.search-list > .item',
            'fields': {
              'id': 'a@href',
              'title': 'h3@text',
              'cover': 'img@src|absUrl',
              'badge': '.meta@text',
              'url': 'a@href|absUrl',
            },
          },
        ],
      },
      'fetchDetail': {
        'steps': [
          {
            'op': 'http',
            'url': '\${params.detailUrl}',
            'method': 'GET',
          },
          {
            'op': 'htmlExtract',
            'baseUrl': 'https://example.invalid',
            'single': true,
            'fields': {
              'title': 'h1.title@text',
              'cover': '.poster img@src|absUrl',
              'description': '.intro@text',
              'rawPlaylists': '.playlist@html',
            },
          },
          {
            'op': 'parsePlaylists',
            'sourceField': 'rawPlaylists',
          },
        ],
      },
    },
    'pages': {
      'home': {
        'title': '首页',
        'targets': ['desktop', 'mobile'],
        'state': {'category': 'all', 'page': 1, 'keyword': '', 'items': []},
        'onEnter': [
          {'type': 'fetchPipeline', 'pipeline': 'fetchHome', 'assign': 'items'},
        ],
        'root': {
          'id': 'home_page',
          'type': 'Page',
          'children': [
            {
              'id': 'home_search',
              'type': 'SearchBar',
              'props': {'placeholder': '搜索片名或关键词'},
              'onSubmit': [
                {
                  'type': 'navigate',
                  'page': 'search',
                  'params': {'keyword': '\${event.value}'},
                },
              ],
            },
            {
              'id': 'home_grid',
              'type': 'Grid',
              'props': {'columns': 3},
              'bind': '\${state.items}',
              'itemTemplate': {
                'id': 'home_card',
                'type': 'MediaCard',
                'onClick': [
                  {
                    'type': 'navigate',
                    'page': 'detail',
                    'params': {
                      'title': '\${item.title}',
                      'cover': '\${item.cover}',
                      'detailUrl': '\${item.url}',
                    },
                  },
                ],
              },
            },
          ],
        },
      },
      'search': {
        'title': '搜索',
        'targets': ['desktop', 'mobile'],
        'state': {'keyword': '\${params.keyword}', 'items': []},
        'onEnter': [
          {'type': 'fetchPipeline', 'pipeline': 'searchMedia', 'assign': 'items'},
        ],
        'root': {
          'id': 'search_page',
          'type': 'Page',
          'children': [
            {
              'id': 'search_grid',
              'type': 'Grid',
              'props': {'columns': 3},
              'bind': '\${state.items}',
              'itemTemplate': {
                'id': 'search_card',
                'type': 'MediaCard',
                'onClick': [
                  {
                    'type': 'navigate',
                    'page': 'detail',
                    'params': {
                      'title': '\${item.title}',
                      'cover': '\${item.cover}',
                      'detailUrl': '\${item.url}',
                    },
                  },
                ],
              },
            },
          ],
        },
      },
      'detail': {
        'title': '详情',
        'targets': ['desktop', 'mobile'],
        'state': {'detail': {}},
        'onEnter': [
          {'type': 'fetchPipeline', 'pipeline': 'fetchDetail', 'assign': 'detail'},
        ],
        'root': {
          'id': 'detail_page',
          'type': 'Page',
          'children': [
            {
              'id': 'detail_header',
              'type': 'DetailHeader',
              'props': {
                'title': '\${state.detail.title}',
                'cover': '\${state.detail.cover}',
                'description': '\${state.detail.description}',
              },
            },
            {
              'id': 'detail_episodes',
              'type': 'EpisodeMatrix',
              'bind': '\${state.detail.playlists}',
              'onSelect': [
                {
                  'type': 'playMedia',
                  'url': '\${item.url}',
                  'title': '\${state.detail.title} - \${item.name}',
                },
              ],
            },
          ],
        },
      },
    },
  };

  /// 使用内置数据连接器模板的极简配置型 DeepApp 示例
  static const Map<String, dynamic> minimalTemplateApp = {
    'kind': 'DeepApp',
    'schemaVersion': '1.0',
    'app': {
      'id': 'example.cms.template',
      'name': '示例CMS模板应用',
      'version': 1,
      'entryPage': 'home',
      'author': 'dev',
    },
    'styleRecipe': {'preset': 'cinema'},
    'extendsData': {
      'template': 'maccms-json-v10',
      'params': {'baseUrl': 'https://example.invalid/api.php/provide/vod'},
    },
    'pages': {
      'home': {
        'title': '首页',
        'root': {
          'id': 'root_page',
          'type': 'Page',
          'children': [
            {
              'id': 'sec_1',
              'type': 'Section',
              'props': {'title': '最新推荐'},
            },
          ],
        },
      },
    },
  };

  /// 完整可校验的 DSL v2 强契约应用示例（appState + paramsSchema + route.* + SidebarShell.onChange + pagination）
  static const Map<String, dynamic> minimalV2ContractApp = {
    'kind': 'DeepApp',
    'schemaVersion': '1.0',
    'dslContract': 'v2',
    'app': {
      'id': 'example.v2.contract',
      'name': '示例 DSL v2 强契约应用',
      'version': 1,
      'entryPage': 'home',
      'author': 'dev',
    },
    'appState': {'activeView': 'discover', 'page': 1},
    'styleRecipe': {'preset': 'cinema', 'chrome': 'app-shell'},
    'pipelines': {
      'fetchList': {
        'cachePolicy': 'swr-disk',
        'steps': [
          {
            'op': 'http',
            'url': 'https://example.invalid/api/v2/items?pg=\${state.page}',
            'method': 'GET',
          },
          {
            'op': 'jsonExtract',
            'path': 'data.list',
            'fields': {'id': 'id', 'title': 'name', 'cover': 'pic'},
          },
        ],
      },
    },
    'pages': {
      'home': {
        'title': '首页',
        'state': {'page': 1, 'items': []},
        'onEnter': [
          {'type': 'fetchPipeline', 'pipeline': 'fetchList', 'assign': 'items'},
        ],
        'onResume': [
          {'type': 'setState', 'patch': {'page': 1}},
        ],
        'root': {
          'id': 'v2_shell',
          'type': 'SidebarShell',
          'props': {'activeKey': '\${appState.activeView}'},
          'onChange': [
            {'type': 'setAppState', 'patch': {'activeView': '\${event.value}'}},
          ],
          'children': [
            {
              'id': 'v2_views',
              'type': 'ViewSwitch',
              'props': {'activeKey': '\${appState.activeView}'},
              'children': [
                {
                  'id': 'v2_grid',
                  'type': 'Grid',
                  'bind': '\${state.items}',
                  'pagination': {'pipeline': 'fetchList', 'assignTo': 'items', 'mode': 'page'},
                  'itemTemplate': {
                    'id': 'v2_card',
                    'type': 'MediaCard',
                    'onClick': [
                      {
                        'type': 'navigate',
                        'page': 'detail',
                        'mode': 'push',
                        'params': {'itemId': '\${item.id}', 'title': '\${item.title}'},
                      },
                    ],
                  },
                },
              ],
            },
          ],
        },
      },
      'detail': {
        'title': '详情',
        'paramsSchema': {'required': ['itemId']},
        'state': {'currentId': '\${route.itemId}'},
        'root': {
          'id': 'v2_detail_page',
          'type': 'Page',
          'children': [
            {'id': 'v2_detail_title', 'type': 'Text', 'props': {'text': '\${route.title}'}},
            {'id': 'v2_back_btn', 'type': 'ActionButton', 'props': {'label': '返回'}, 'onClick': [{'type': 'navigateBack'}]},
          ],
        },
      },
    },
  };

  /// 完整可校验的 DSL v3 自由布局与纯声明式六算子示例（If/Match/Repeat + style + emitEvent）
  static const Map<String, dynamic> minimalV3FreeformApp = {
    'kind': 'DeepApp',
    'schemaVersion': '1.0',
    'dslContract': 'v3',
    'app': {
      'id': 'example.v3.freeform',
      'name': '示例 DSL v3 自由布局应用',
      'version': 1,
      'entryPage': 'home',
      'author': 'dev',
    },
    'styleRecipe': {'preset': 'bento', 'brandAccent': 'indigo'},
    'components': {
      'TagPill': {
        'events': ['picked'],
        'propsSchema': {'required': ['label']},
        'root': {
          'id': 'tag_box',
          'type': 'Badge',
          'props': {'text': '\${props.label}'},
          'onClick': [{'type': 'emitEvent', 'event': 'picked', 'payload': {'label': '\${props.label}'}}],
        },
      },
    },
    'pipelines': {
      'curateList': {
        'steps': [
          {'op': 'http', 'url': 'https://example.invalid/api/v3/feed', 'method': 'GET'},
          {'op': 'jsonExtract', 'path': 'items', 'fields': {'id': 'id', 'title': 'title', 'status': 'status', 'score': 'score'}},
          {'op': 'filter', 'where': {'field': 'status', 'cmp': 'eq', 'value': 'active'}},
          {'op': 'dedup', 'by': 'id', 'keep': 'first'},
          {'op': 'sort', 'by': 'score', 'order': 'desc'},
          {'op': 'slice', 'offset': 0, 'limit': 20},
        ],
      },
    },
    'pages': {
      'home': {
        'title': '精选',
        'state': {'tab': 'all', 'items': []},
        'onEnter': [
          {'type': 'fetchPipeline', 'pipeline': 'curateList', 'assign': 'items'},
        ],
        'root': {
          'id': 'v3_page',
          'type': 'Page',
          'children': [
            {
              'id': 'v3_tabs',
              'type': 'TopTabs',
              'props': {'activeKey': '\${state.tab}', 'items': [{'key': 'all', 'label': '全部'}, {'key': 'top', 'label': '榜单'}]},
              'onChange': [{'type': 'setState', 'patch': {'tab': '\${event.value}'}}],
            },
            {
              'id': 'v3_if_empty',
              'type': 'If',
              'props': {'condition': '\${state.items}'},
              'thenChild': {
                'id': 'v3_repeat',
                'type': 'Repeat',
                'bind': '\${state.items}',
                'itemTemplate': {
                  'id': 'v3_item_row',
                  'type': 'ListRow',
                  'props': {'title': '\${item.title}'},
                },
              },
              'elseChild': {
                'id': 'v3_empty',
                'type': 'Empty',
                'props': {'title': '暂无内容'},
              },
            },
          ],
        },
      },
    },
  };

  static const Map<String, dynamic> pipelineOperatorGuide = {
    'http': '{ op: "http", url: "https://example.invalid/...", method: "GET|POST", headers?: {}, body?: {} }',
    'htmlExtract': '{ op: "htmlExtract", list?: "css", single?: bool, baseUrl?: "...", fields: { key: "sel@attr|absUrl" } }',
    'jsonExtract': '{ op: "jsonExtract", path?: "data.list", single?: bool, fields: { key: "fieldA|fieldB" } }',
    'parsePlaylists': '{ op: "parsePlaylists", sourceField?: "rawPlaylists" }',
    'filter': '{ op: "filter", where: { field: "status", cmp: "eq", value: "active" } } // cmp 枚举校验，支持最多两层 all/any',
    'sort': '{ op: "sort", by: "score", order: "desc|asc" }',
    'mapFields': '{ op: "mapFields", fields: { id: "\${item.id}", title: "\${item.name}" } }',
    'slice': '{ op: "slice", offset: 0, limit: 20 }',
    'dedup': '{ op: "dedup", by: "id", keep: "first|last" }',
    'merge': '{ op: "merge", mode: "concat|objectMerge", inputs: ["\${state.a}", "\${state.b}"] }',
    'hostQuery': '{ op: "hostQuery", target: "mediaCatalog|localVault|installedRules|favorites|history|lanRpc|resourceStore" }',
    'callRole': '{ op: "callRole", role: "catalog-provider|stream-resolver", pipeline: "...", params?: {} }',
  };

  static const List<String> commonPitfalls = [
    'app.id 仅允许 2~64 位小写字母、数字、点、下划线或连字符（如 example.portal.demo）。',
    'app.version 必须为 >= 1 的整数；app.entryPage 必须在 pages 中存在。',
    'v2/v3 UI 节点绑定禁止使用 \${params.*}，请改用 \${route.*} / \${state.*} / \${appState.*}。',
    'SidebarShell 导航事件必须使用 onChange（而非已废弃的 onSelect），且 setState/setAppState 必须带非空 patch。',
    'v3 声明式算子严格契约：filter 使用 where.{field,cmp,value}、slice 使用 offset/limit、merge 使用 mode + inputs。',
    'style 禁止像素偏移/zIndex/裸色值/嵌套 scrollable；components.<name>.root 隔离域禁止读取外部 state/appState/vault。',
    '试跑管道请调用 test_rule_draft(rule=..., pipeline="fetchHome")，真机热预览请调用 preview_deep_app。',
  ];

  static Map<String, dynamic> toExamplesMap() => {
        'minimalHtmlPortalApp': minimalHtmlPortalApp,
        'minimalV2ContractApp': minimalV2ContractApp,
        'minimalV3FreeformApp': minimalV3FreeformApp,
        'minimalTemplateApp': minimalTemplateApp,
        'pipelineOperatorGuide': pipelineOperatorGuide,
        'commonPitfalls': commonPitfalls,
      };
}
