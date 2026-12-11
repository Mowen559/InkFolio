/// 墨海原生 DeepPage DSL v1 中立开发示例与管道算子说明（零真实站点脚本）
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

  static const Map<String, dynamic> pipelineOperatorGuide = {
    'http': '{ op: "http", url: "https://...", method: "GET|POST", headers?: {}, body?: {} }',
    'htmlExtract': '{ op: "htmlExtract", list?: "css", single?: bool, baseUrl?: "...", fields: { key: "sel@attr|absUrl" } }',
    'jsonExtract': '{ op: "jsonExtract", path?: "data.list", single?: bool, fields: { key: "fieldA|fieldB" } }',
    'parsePlaylists': '{ op: "parsePlaylists", sourceField?: "rawPlaylists" }',
    'filter': '{ op: "filter", where: { field: "status", eq: "active" } }',
    'sort': '{ op: "sort", by: "score", order: "desc|asc" }',
    'mapFields': '{ op: "mapFields", fields: { id: "\${item.id}", title: "\${item.name}" } }',
    'slice': '{ op: "slice", start: 0, end: 20 }',
    'dedup': '{ op: "dedup", by: "id" }',
    'merge': '{ op: "merge", sources: ["\${state.a}", "\${state.b}"] }',
    'hostQuery': '{ op: "hostQuery", target: "installedRules|favorites|history|lanRpc|resourceStore" }',
    'callRole': '{ op: "callRole", role: "catalog-provider|stream-resolver", pipeline: "...", params?: {} }',
  };

  static const List<String> commonPitfalls = [
    'app.id 仅允许 2~64 位小写字母、数字、点、下划线或连字符（如 example.portal.demo）。',
    'app.version 必须为 >= 1 的整数；app.entryPage 必须在 pages 中存在。',
    'pages.<key>.root 及所有子组件节点必须包含 id 和 type 字段。',
    'pipelines.<name>.steps 不能为空，且每步 op 必须在 pipelineOperators 允许集合内。',
    '表达式 \${...} 的首段根名称必须属于 expressionRoots（如 state/item/params/env/event）。',
    '试跑管道请调用 test_rule_draft(rule=..., pipeline="fetchHome")，真机热预览请调用 preview_deep_app。',
  ];

  static Map<String, dynamic> toExamplesMap() => {
        'minimalHtmlPortalApp': minimalHtmlPortalApp,
        'minimalTemplateApp': minimalTemplateApp,
        'pipelineOperatorGuide': pipelineOperatorGuide,
        'commonPitfalls': commonPitfalls,
      };
}
