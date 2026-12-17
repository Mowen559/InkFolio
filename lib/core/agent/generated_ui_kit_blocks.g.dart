// GENERATED CODE - DO NOT MODIFY BY HAND.
// Source of truth: packages/deep-page-dsl/src/ui-kit-blocks.js & schema.js
// Run `npm run sync:dsl-catalog` after modifying DSL blocks or ecosystem roles.

const List<String> kGeneratedEcosystemRoles = [
  'searchable-source',
  'pan-search-source',
  'netdisk-provider',
  'magnet-provider',
  'stream-resolver',
  'danmaku-provider',
  'lyrics-provider',
  'subtitle-provider',
  'metadata-provider',
  'tracker-provider',
  'widget-provider',
  'catalog-provider',
  'search-discovery',
  'trending-provider',
  'system-utility',
];

const List<Map<String, String>> kGeneratedUiKitBlocks = [
  {
    'id': 'poster-grid',
    'title': '海报网格',
    'category': 'ui',
    'summary': '分栏标题 + 多列自适应海报卡片，绑定列表数组并跳转详情页。',
    'snippet': r'''{
  "id": "blk_poster_sec",
  "type": "Section",
  "props": {
    "title": "推荐片单"
  },
  "children": [
    {
      "id": "blk_poster_grid",
      "type": "Grid",
      "props": {
        "columns": {
          "desktop": 5,
          "tablet": 4,
          "mobile": 3
        },
        "gap": 14
      },
      "bind": "${state.items}",
      "itemTemplate": {
        "id": "blk_poster_card",
        "type": "MediaCard",
        "variant": "poster",
        "props": {
          "title": "${item.title}",
          "cover": "${item.cover}",
          "badge": "${item.badge}",
          "subtitle": "${item.subtitle}"
        },
        "onClick": [
          {
            "type": "navigate",
            "page": "detail",
            "params": {
              "id": "${item.id}",
              "title": "${item.title}",
              "cover": "${item.cover}"
            }
          }
        ]
      }
    }
  ]
}''',
  },
  {
    'id': 'category-filter',
    'title': '分类筛选栏',
    'category': 'ui',
    'summary': '横向胶囊分类切换条，选中后更新 category 状态并刷新列表管道。',
    'snippet': r'''{
  "id": "blk_filter_bar",
  "type": "FilterBar",
  "variant": "pill",
  "props": {
    "options": "${state.categories}",
    "value": "${state.category}"
  },
  "onChange": [
    {
      "type": "setState",
      "patch": {
        "category": "${event.value}",
        "page": 1
      }
    },
    {
      "type": "fetchPipeline",
      "pipeline": "fetchHome",
      "assignTo": "state.items"
    }
  ]
}''',
  },
  {
    'id': 'data-list',
    'title': '渲染列表',
    'category': 'ui',
    'summary': '设置类或文本榜单类动态列表，通过 ListGroup(bind + itemTemplate) 驱动。',
    'snippet': r'''{
  "id": "blk_dynamic_list",
  "type": "ListGroup",
  "bind": "${state.rows}",
  "itemTemplate": {
    "id": "blk_dynamic_row",
    "type": "ListRow",
    "props": {
      "icon": "layers",
      "iconColor": "blue",
      "title": "${item.title}",
      "subtitle": "${item.subtitle}",
      "trailing": "${item.badge}"
    },
    "onClick": [
      {
        "type": "toast",
        "message": "选中: ${item.title}"
      }
    ]
  }
}''',
  },
  {
    'id': 'detail-episodes',
    'title': '详情页与选集',
    'category': 'ui',
    'summary': '影视简介头部 + 多线路分集矩阵，点击选集直接触发播放器起播。',
    'snippet': r'''{
  "id": "blk_detail_page",
  "type": "Page",
  "children": [
    {
      "id": "blk_detail_header",
      "type": "DetailHeader",
      "props": {
        "title": "${state.detail.title}",
        "cover": "${state.detail.cover}",
        "description": "${state.detail.description}",
        "year": "${state.detail.year}",
        "rating": "${state.detail.rating}"
      }
    },
    {
      "id": "blk_detail_matrix",
      "type": "EpisodeMatrix",
      "variant": "pill",
      "bind": "${state.detail.playlists}",
      "onClick": [
        {
          "type": "playMedia",
          "mediaType": "video",
          "url": "${item.url}",
          "urls": "${item.urls}",
          "title": "${state.detail.title}",
          "episodeTitle": "${item.name}"
        }
      ]
    }
  ]
}''',
  },
  {
    'id': 'submit-form',
    'title': '提交表单',
    'category': 'ui',
    'summary': '声明式配置/搜索/认证提交表单，结合 Input、Select、Switch 与 submitForm 动作。',
    'snippet': r'''{
  "id": "blk_submit_form",
  "type": "Form",
  "props": {
    "title": "参数提交表单",
    "submitLabel": "提交保存"
  },
  "onSubmit": [
    {
      "type": "submitForm",
      "pipeline": "saveConfig",
      "assignTo": "state.submitResult"
    },
    {
      "type": "toast",
      "message": "已提交配置"
    }
  ],
  "children": [
    {
      "id": "blk_form_endpoint",
      "type": "Input",
      "props": {
        "field": "endpoint",
        "label": "接口地址",
        "placeholder": "https://api.example"
      }
    },
    {
      "id": "blk_form_mode",
      "type": "Select",
      "props": {
        "field": "mode",
        "label": "解析模式",
        "options": [
          {
            "label": "JSON 接口",
            "value": "json"
          },
          {
            "label": "HTML 选择器",
            "value": "html"
          }
        ]
      }
    },
    {
      "id": "blk_form_cache",
      "type": "Switch",
      "props": {
        "field": "enableCache",
        "label": "启用本地缓存"
      }
    },
    {
      "id": "blk_form_submit",
      "type": "ActionButton",
      "props": {
        "label": "提交保存"
      },
      "onClick": [
        {
          "type": "submitForm",
          "pipeline": "saveConfig",
          "assignTo": "state.submitResult"
        },
        {
          "type": "toast",
          "message": "已提交配置"
        }
      ]
    }
  ]
}''',
  },
  {
    'id': 'search-bar',
    'title': '搜索栏',
    'category': 'ui',
    'summary': '标准关键词搜索框，绑定 searchValue 并触发 search 管道。',
    'snippet': r'''{
  "id": "blk_search_bar",
  "type": "SearchBar",
  "props": {
    "placeholder": "输入片名、作者或关键词"
  },
  "onSubmit": [
    {
      "type": "fetchPipeline",
      "pipeline": "search",
      "params": {
        "keyword": "${state.keyword}"
      },
      "assignTo": "state.items"
    }
  ]
}''',
  },
  {
    'id': 'empty-state',
    'title': '空态占位与重试',
    'category': 'ui',
    'summary': '无数据或加载失败时的提示文本与一键重试按钮。',
    'snippet': r'''{
  "id": "blk_empty_box",
  "type": "Section",
  "props": {
    "title": "暂无数据"
  },
  "children": [
    {
      "id": "blk_empty_tip",
      "type": "Text",
      "props": {
        "text": "当前列表为空，请尝试切换分类或点击重试。",
        "tone": "muted"
      }
    },
    {
      "id": "blk_empty_retry",
      "type": "ActionButton",
      "variant": "outline",
      "props": {
        "label": "重新加载",
        "icon": "refresh"
      },
      "onClick": [
        {
          "type": "fetchPipeline",
          "pipeline": "fetchHome",
          "assignTo": "state.items"
        }
      ]
    }
  ]
}''',
  },
  {
    'id': 'staggered-grid',
    'title': '瀑布流网格',
    'category': 'ui',
    'summary': '基于开源 flutter_staggered_grid_view 的错落瀑布流布局，适合图集、漫画与发现页。',
    'snippet': r'''{
  "id": "blk_staggered_sec",
  "type": "Section",
  "props": {
    "title": "瀑布流发现"
  },
  "children": [
    {
      "id": "blk_staggered_grid",
      "type": "Grid",
      "variant": "staggered",
      "props": {
        "columns": {
          "desktop": 5,
          "tablet": 4,
          "mobile": 2
        },
        "gap": 12
      },
      "bind": "${state.items}",
      "itemTemplate": {
        "id": "blk_staggered_card",
        "type": "MediaCard",
        "variant": "poster",
        "props": {
          "title": "${item.title}",
          "cover": "${item.cover}",
          "badge": "${item.badge}",
          "subtitle": "${item.subtitle}"
        },
        "onClick": [
          {
            "type": "navigate",
            "page": "detail",
            "params": {
              "id": "${item.id}",
              "title": "${item.title}",
              "cover": "${item.cover}"
            }
          }
        ]
      }
    }
  ]
}''',
  },
  {
    'id': 'qr-card',
    'title': '二维码卡片',
    'category': 'ui',
    'summary': '基于开源 qr_flutter / qrcode 的扫码登录与分享二维码展示区块。',
    'snippet': r'''{
  "id": "blk_qr_sec",
  "type": "Section",
  "props": {
    "title": "扫码授权"
  },
  "children": [
    {
      "id": "blk_qr_code",
      "type": "QrCode",
      "props": {
        "data": "${state.qrUrl}",
        "size": 180
      }
    },
    {
      "id": "blk_qr_tip",
      "type": "Text",
      "props": {
        "text": "请使用对应客户端扫描上方二维码完成授权",
        "tone": "muted"
      }
    }
  ]
}''',
  },
  {
    'id': 'immersive-hero',
    'title': '沉浸式全幅大海报',
    'category': 'ui',
    'summary': '顶出血全幅视觉背景 + 底部融色渐变 + 居中片名与胶囊指示点。',
    'snippet': r'''{
  "id": "blk_immersive_hero",
  "type": "HeroBanner",
  "variant": "immersive-backdrop",
  "bind": "${state.items}",
  "onClick": [
    {
      "type": "navigate",
      "page": "detail",
      "params": {
        "id": "${item.id}",
        "title": "${item.title}",
        "cover": "${item.cover}"
      }
    }
  ]
}''',
  },
  {
    'id': 'clean-poster-section',
    'title': '净版分类栏目（全部 >）',
    'category': 'ui',
    'summary': 'Section(category-more-row) + 净版 3 列/6 列海报（右上角胶囊标签，无左上角标）。',
    'snippet': r'''{
  "id": "blk_clean_poster_sec",
  "type": "Section",
  "variant": "category-more-row",
  "props": {
    "title": "精选频道",
    "trailingText": "全部 >",
    "hideWhenEmpty": true
  },
  "children": [
    {
      "id": "blk_clean_poster_grid",
      "type": "Grid",
      "props": {
        "columns": {
          "desktop": 6,
          "tablet": 4,
          "mobile": 3
        },
        "gap": 12
      },
      "bind": "${state.items}",
      "itemTemplate": {
        "id": "blk_clean_poster_card",
        "type": "MediaCard",
        "variant": "clean-poster",
        "props": {
          "title": "${item.title}",
          "cover": "${item.cover}",
          "badge": "${item.badge}"
        },
        "onClick": [
          {
            "type": "navigate",
            "page": "detail",
            "params": {
              "id": "${item.id}",
              "title": "${item.title}",
              "cover": "${item.cover}"
            }
          }
        ]
      }
    }
  ]
}''',
  },
  {
    'id': 'floating-capsule-dock',
    'title': '悬浮胶囊工具栏',
    'category': 'ui',
    'summary': '圆角药丸悬浮条，适合承载快捷视图切换与高亮搜索入口。',
    'snippet': r'''{
  "id": "blk_floating_dock",
  "type": "FloatingBar",
  "children": [
    {
      "id": "blk_dock_home",
      "type": "ActionButton",
      "variant": "ghost",
      "props": {
        "label": "推荐",
        "icon": "home"
      },
      "onClick": [
        {
          "type": "toast",
          "message": "切换推荐"
        }
      ]
    },
    {
      "id": "blk_dock_live",
      "type": "ActionButton",
      "variant": "ghost",
      "props": {
        "label": "直播",
        "icon": "tv"
      },
      "onClick": [
        {
          "type": "toast",
          "message": "切换直播"
        }
      ]
    },
    {
      "id": "blk_dock_search",
      "type": "IconButton",
      "variant": "capsule",
      "props": {
        "label": "搜索",
        "icon": "search",
        "iconOnly": true
      },
      "onClick": [
        {
          "type": "toast",
          "message": "打开搜索"
        }
      ]
    }
  ]
}''',
  },
];
