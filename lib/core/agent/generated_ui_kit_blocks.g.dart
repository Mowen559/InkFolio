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
  'audio-discover',
  'audio-search',
  'audio-resolver',
  'audiobook-source',
  'system-utility',
  'browser-provider',
];

const List<Map<String, String>> kGeneratedUiKitBlocks = [
  {
    'id': 'split-poster-hero',
    'title': '分栏海报 Hero',
    'category': 'ui',
    'summary': '左侧标题与状态、右侧竖版封面的分栏 Hero，可绑定影片数组并跳转详情。',
    'snippet': r'''{
  "id": "blk_split_poster_hero",
  "type": "Section",
  "props": {
    "title": "精选片单"
  },
  "children": [
    {
      "id": "blk_split_poster_banner",
      "type": "HeroBanner",
      "variant": "split-poster-card",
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
    }
  ]
}''',
  },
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
    'id': 'landscape-poster-rail',
    'title': '横版剧照轨道',
    'category': 'ui',
    'summary': '横向滚动的 16:9 剧照卡片轨道，绑定影片数组并跳转详情。',
    'snippet': r'''{
  "id": "blk_landscape_poster_sec",
  "type": "Section",
  "props": {
    "title": "横版剧照"
  },
  "children": [
    {
      "id": "blk_landscape_poster_rail",
      "type": "Rail",
      "props": {
        "cardWidth": 196,
        "ratio": "16:9",
        "gap": 12
      },
      "bind": "${state.items}",
      "itemTemplate": {
        "id": "blk_landscape_poster_card",
        "type": "MediaCard",
        "variant": "landscape",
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
  {
    'id': 'media-discovery-home',
    'title': '沉浸发现首页',
    'category': 'ui',
    'summary': '海报氛围背景、关键词搜索、分类切换与精选媒体卡片组成的移动端发现页。',
    'snippet': r'''{
  "id": "media_home_root",
  "type": "Page",
  "children": [
    {
      "id": "media_home_atmosphere",
      "type": "PosterMarquee",
      "bind": "${state.items}",
      "props": {
        "rows": 3,
        "maxItems": 18,
        "cycleSeconds": 52
      }
    },
    {
      "id": "media_home_search",
      "type": "SearchBar",
      "props": {
        "placeholder": "搜索作品、演员或关键词",
        "showHistory": true
      },
      "onSubmit": [
        {
          "type": "navigate",
          "page": "search",
          "params": {
            "keyword": "${event.keyword}"
          }
        }
      ]
    },
    {
      "id": "media_home_categories",
      "type": "FilterBar",
      "variant": "pill",
      "props": {
        "options": "${state.categories}",
        "activeValue": "${state.category}"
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
          "params": {
            "category": "${event.value}"
          },
          "assignTo": "state.items"
        }
      ]
    },
    {
      "id": "media_home_featured",
      "type": "Section",
      "props": {
        "title": "为你精选",
        "subtitle": "根据当前片单持续更新"
      },
      "children": [
        {
          "id": "media_home_grid",
          "type": "Grid",
          "props": {
            "columns": {
              "mobile": 2,
              "tablet": 4,
              "desktop": 5
            },
            "gap": 14
          },
          "bind": "${state.items}",
          "itemTemplate": {
            "id": "media_home_card",
            "type": "MediaCard",
            "variant": "glass-reflective",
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
                  "id": "${item.id}"
                }
              }
            ]
          }
        }
      ]
    }
  ]
}''',
  },
  {
    'id': 'media-search',
    'title': '搜索与结果',
    'category': 'ui',
    'summary': '搜索框、历史建议、分类筛选、结果网格和空态重试组成的搜索页。',
    'snippet': r'''{
  "id": "media_search_root",
  "type": "Page",
  "children": [
    {
      "id": "media_search_input",
      "type": "SearchBar",
      "props": {
        "placeholder": "搜索作品、演员或关键词",
        "showHistory": true,
        "showSuggestions": true
      },
      "onSubmit": [
        {
          "type": "setState",
          "patch": {
            "keyword": "${event.keyword}",
            "page": 1
          }
        },
        {
          "type": "fetchPipeline",
          "pipeline": "search",
          "params": {
            "keyword": "${event.keyword}"
          },
          "assignTo": "state.results"
        }
      ]
    },
    {
      "id": "media_search_filters",
      "type": "FacetFilterSheet",
      "bind": "${state.filterGroups}",
      "props": {
        "title": "筛选",
        "selected": "${state.filters}",
        "defaults": "${state.defaultFilters}"
      },
      "onChange": [
        {
          "type": "setState",
          "patch": {
            "filters": "${event.selected}",
            "page": 1
          }
        },
        {
          "type": "fetchPipeline",
          "pipeline": "search",
          "params": {
            "keyword": "${state.keyword}",
            "filters": "${event.selected}"
          },
          "assignTo": "state.results"
        }
      ]
    },
    {
      "id": "media_search_results",
      "type": "Grid",
      "props": {
        "columns": {
          "mobile": 2,
          "tablet": 4,
          "desktop": 5
        },
        "gap": 14
      },
      "bind": "${state.results}",
      "itemTemplate": {
        "id": "media_search_card",
        "type": "MediaCard",
        "variant": "glass-reflective",
        "props": {
          "title": "${item.title}",
          "cover": "${item.cover}",
          "subtitle": "${item.subtitle}"
        },
        "onClick": [
          {
            "type": "navigate",
            "page": "detail",
            "params": {
              "id": "${item.id}"
            }
          }
        ]
      }
    }
  ]
}''',
  },
  {
    'id': 'media-detail-seasons',
    'title': '详情与分季选集',
    'category': 'ui',
    'summary': '作品简介、收藏/追更入口、分季选择和稳定 ID 选集组成的详情页。',
    'snippet': r'''{
  "id": "media_detail_root",
  "type": "Page",
  "children": [
    {
      "id": "media_detail_header",
      "type": "DetailHeader",
      "props": {
        "title": "${state.detail.title}",
        "cover": "${state.detail.cover}",
        "description": "${state.detail.description}",
        "year": "${state.detail.year}",
        "region": "${state.detail.region}",
        "rating": "${state.detail.rating}"
      }
    },
    {
      "id": "media_detail_seasons",
      "type": "SeasonEpisodePicker",
      "bind": "${state.detail.seasons}",
      "props": {
        "seasonLayout": "tabs",
        "episodeLayout": "grid",
        "preserveEpisodeById": true
      },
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
    'id': 'media-library',
    'title': '收藏与观看记录',
    'category': 'ui',
    'summary': '收藏、观看记录页签及按稳定作品 ID 绑定的媒体海报列表。',
    'snippet': r'''{
  "id": "media_library_root",
  "type": "Page",
  "children": [
    {
      "id": "media_library_tabs",
      "type": "FilterBar",
      "variant": "pill",
      "props": {
        "options": [
          {
            "label": "收藏",
            "value": "favorites"
          },
          {
            "label": "观看记录",
            "value": "history"
          }
        ],
        "activeValue": "${state.libraryTab}"
      },
      "onChange": [
        {
          "type": "setState",
          "patch": {
            "libraryTab": "${event.value}"
          }
        },
        {
          "type": "fetchPipeline",
          "pipeline": "loadLibrary",
          "params": {
            "tab": "${event.value}"
          },
          "assignTo": "state.libraryItems"
        }
      ]
    },
    {
      "id": "media_library_grid",
      "type": "Grid",
      "props": {
        "columns": {
          "mobile": 2,
          "tablet": 4,
          "desktop": 5
        },
        "gap": 14
      },
      "bind": "${state.libraryItems}",
      "itemTemplate": {
        "id": "media_library_card",
        "type": "MediaCard",
        "variant": "glass-reflective",
        "props": {
          "title": "${item.title}",
          "cover": "${item.cover}",
          "subtitle": "${item.subtitle}"
        },
        "onClick": [
          {
            "type": "navigate",
            "page": "detail",
            "params": {
              "id": "${item.id}"
            }
          }
        ]
      }
    }
  ]
}''',
  },
  {
    'id': 'media-preferences',
    'title': '播放与显示偏好',
    'category': 'ui',
    'summary': '播放连续性、画质、字幕、减少动态效果和海报样式等偏好控制。',
    'snippet': r'''{
  "id": "media_preferences_root",
  "type": "Page",
  "children": [
    {
      "id": "media_preferences_playback",
      "type": "Section",
      "props": {
        "title": "播放偏好"
      },
      "children": [
        {
          "id": "media_preferences_continue",
          "type": "Switch",
          "props": {
            "label": "连续播放下一集",
            "value": "${state.preferences.autoNext}"
          },
          "onChange": [
            {
              "type": "setState",
              "patch": {
                "preferences.autoNext": "${event.value}"
              }
            }
          ]
        },
        {
          "id": "media_preferences_quality",
          "type": "Select",
          "props": {
            "label": "默认画质",
            "value": "${state.preferences.quality}",
            "options": [
              {
                "label": "自动",
                "value": "auto"
              },
              {
                "label": "高清",
                "value": "high"
              }
            ]
          },
          "onChange": [
            {
              "type": "setState",
              "patch": {
                "preferences.quality": "${event.value}"
              }
            }
          ]
        }
      ]
    },
    {
      "id": "media_preferences_accessibility",
      "type": "Section",
      "props": {
        "title": "显示与辅助"
      },
      "children": [
        {
          "id": "media_preferences_motion",
          "type": "Switch",
          "props": {
            "label": "减少动态效果",
            "value": "${state.preferences.reduceMotion}"
          },
          "onChange": [
            {
              "type": "setState",
              "patch": {
                "preferences.reduceMotion": "${event.value}"
              }
            }
          ]
        },
        {
          "id": "media_preferences_captions",
          "type": "Switch",
          "props": {
            "label": "优先显示字幕",
            "value": "${state.preferences.captions}"
          },
          "onChange": [
            {
              "type": "setState",
              "patch": {
                "preferences.captions": "${event.value}"
              }
            }
          ]
        }
      ]
    }
  ]
}''',
  },
  {
    'id': 'media-short-drama-home',
    'title': '沉浸海报发现首页',
    'category': 'ui',
    'summary': '搜索入口、精选主视觉、动态频道、海报片单和图标底栏组成的移动端首页。',
    'snippet': r'''{
  "id": "media_short_home_root",
  "type": "Page",
  "children": [
    {
      "id": "media_short_home_search",
      "type": "SearchBar",
      "props": {
        "placeholder": "搜索作品、演员或关键词",
        "showHistory": true
      },
      "onSubmit": [
        {
          "type": "setState",
          "patch": {
            "keyword": "${event.keyword}"
          }
        }
      ]
    },
    {
      "id": "media_short_home_showcase",
      "type": "Row",
      "props": {
        "gap": 8,
        "align": "stretch"
      },
      "children": [
        {
          "id": "media_short_home_feature",
          "type": "MediaCard",
          "variant": "immersive-poster",
          "style": {
            "flex": 13
          },
          "props": {
            "title": "${state.items.0.title}",
            "cover": "${state.items.0.cover}",
            "badge": "${state.items.0.badge}"
          },
          "onClick": [
            {
              "type": "navigate",
              "page": "detail",
              "params": {
                "id": "${state.items.0.id}",
                "detailUrl": "${state.items.0.detailUrl}"
              }
            }
          ]
        },
        {
          "id": "media_short_home_side",
          "type": "Column",
          "style": {
            "flex": 10
          },
          "props": {
            "gap": 8
          },
          "children": [
            {
              "id": "media_short_home_resume",
              "type": "Box",
              "style": {
                "flex": 3
              },
              "children": [
                {
                  "id": "media_short_home_resume_title",
                  "type": "Text",
                  "props": {
                    "text": "继续观看",
                    "size": "sm",
                    "weight": "bold"
                  }
                },
                {
                  "id": "media_short_home_resume_item",
                  "type": "Text",
                  "props": {
                    "text": "${state.history.0.title || '暂无观看记录'}",
                    "size": "md",
                    "weight": "bold"
                  }
                },
                {
                  "id": "media_short_home_resume_meta",
                  "type": "Text",
                  "props": {
                    "text": "${state.history.0.episodeTitle || '打开片库查看记录'}",
                    "size": "xs",
                    "tone": "muted"
                  }
                }
              ]
            },
            {
              "id": "media_short_home_library",
              "type": "Box",
              "style": {
                "flex": 5
              },
              "children": [
                {
                  "id": "media_short_home_favorites",
                  "type": "ActionButton",
                  "variant": "ghost",
                  "props": {
                    "label": "我的视频 · ${state.favorites.length} 部"
                  },
                  "onClick": [
                    {
                      "type": "navigate",
                      "page": "library",
                      "params": {
                        "tab": "favorites"
                      }
                    }
                  ]
                },
                {
                  "id": "media_short_home_history",
                  "type": "ActionButton",
                  "variant": "ghost",
                  "props": {
                    "label": "历史记录 · ${state.history.length} 条"
                  },
                  "onClick": [
                    {
                      "type": "navigate",
                      "page": "library",
                      "params": {
                        "tab": "history"
                      }
                    }
                  ]
                }
              ]
            }
          ]
        }
      ]
    },
    {
      "id": "media_short_home_channels",
      "type": "FilterBar",
      "variant": "pill",
      "props": {
        "options": "${state.categories}",
        "activeValue": "${state.category}"
      },
      "onChange": [
        {
          "type": "setState",
          "patch": {
            "category": "${event.value}",
            "channel": "${event.label}"
          }
        },
        {
          "type": "fetchPipeline",
          "pipeline": "fetchHome",
          "params": {
            "page": 1
          },
          "assignTo": "state.items"
        }
      ]
    },
    {
      "id": "media_short_home_grid",
      "type": "Grid",
      "props": {
        "columns": {
          "mobile": 3,
          "tablet": 5,
          "desktop": 6
        },
        "gap": 12,
        "aspectRatio": 0.58
      },
      "bind": "${state.items}",
      "itemTemplate": {
        "id": "media_short_home_card",
        "type": "MediaCard",
        "variant": "clean-poster",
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
              "detailUrl": "${item.detailUrl}"
            }
          }
        ]
      }
    },
    {
      "id": "media_short_home_nav",
      "type": "BottomNav",
      "bind": "${state.activeTab}",
      "props": {
        "presentation": "icon-label",
        "activeValue": "${state.activeTab}",
        "anchor": "bottomOverlay",
        "items": [
          {
            "key": "home",
            "label": "首页",
            "icon": "home",
            "page": "home"
          },
          {
            "key": "search",
            "label": "搜索",
            "icon": "search",
            "page": "search"
          },
          {
            "key": "library",
            "label": "片库",
            "icon": "library",
            "page": "library"
          }
        ]
      }
    }
  ]
}''',
  },
  {
    'id': 'media-ranking-grid',
    'title': '三列榜单海报网格',
    'category': 'ui',
    'summary': '移动端三列竖版海报、作品标题和榜单分页提示，使用规则绑定的条目。',
    'snippet': r'''{
  "id": "media_ranking_root",
  "type": "Page",
  "children": [
    {
      "id": "media_ranking_heading",
      "type": "Row",
      "props": {
        "justify": "between"
      },
      "children": [
        {
          "id": "media_ranking_title",
          "type": "Text",
          "props": {
            "text": "${state.rankingTitle}",
            "size": "xl",
            "weight": "bold"
          }
        },
        {
          "id": "media_ranking_page",
          "type": "Badge",
          "props": {
            "text": "第 ${state.page} 页"
          }
        }
      ]
    },
    {
      "id": "media_ranking_grid",
      "type": "Grid",
      "props": {
        "columns": {
          "mobile": 3,
          "tablet": 5,
          "desktop": 6
        },
        "gap": 12,
        "aspectRatio": 0.58
      },
      "bind": "${state.items}",
      "itemTemplate": {
        "id": "media_ranking_card",
        "type": "MediaCard",
        "variant": "clean-poster",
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
              "id": "${item.id}"
            }
          }
        ]
      }
    },
    {
      "id": "media_ranking_nav",
      "type": "BottomNav",
      "bind": "${state.activeTab}",
      "props": {
        "presentation": "icon-label",
        "activeValue": "${state.activeTab}",
        "anchor": "bottomOverlay",
        "items": [
          {
            "key": "home",
            "label": "首页",
            "icon": "home",
            "page": "home"
          },
          {
            "key": "search",
            "label": "搜索",
            "icon": "search",
            "page": "search"
          },
          {
            "key": "library",
            "label": "片库",
            "icon": "library",
            "page": "library"
          }
        ]
      }
    }
  ]
}''',
  },
  {
    'id': 'media-search-bottom-sheet',
    'title': '搜索底部抽屉',
    'category': 'ui',
    'summary': '在已有媒体页面上展示圆角搜索抽屉，含最近搜索和固定图标导航。',
    'snippet': r'''{
  "id": "media_search_sheet_root",
  "type": "Page",
  "children": [
    {
      "id": "media_search_sheet_background",
      "type": "Grid",
      "props": {
        "columns": {
          "mobile": 3,
          "tablet": 5,
          "desktop": 6
        },
        "gap": 12,
        "aspectRatio": 0.58
      },
      "bind": "${state.items}",
      "itemTemplate": {
        "id": "media_search_sheet_backdrop_card",
        "type": "MediaCard",
        "variant": "clean-poster",
        "props": {
          "title": "${item.title}",
          "cover": "${item.cover}"
        }
      }
    },
    {
      "id": "media_search_sheet",
      "type": "BottomSheet",
      "props": {
        "open": "${state.sheetOpen}",
        "expanded": true,
        "expandedHeight": 92
      },
      "onClick": [
        {
          "type": "setState",
          "patch": {
            "sheetOpen": false
          }
        }
      ],
      "children": [
        {
          "id": "media_search_sheet_heading",
          "type": "Text",
          "props": {
            "text": "搜索\\n想看什么？",
            "size": "xl",
            "weight": "bold"
          }
        },
        {
          "id": "media_search_sheet_hint",
          "type": "Text",
          "props": {
            "text": "按片名、演员或关键词查找影片。",
            "size": "sm",
            "tone": "muted"
          }
        },
        {
          "id": "media_search_sheet_input",
          "type": "SearchBar",
          "props": {
            "placeholder": "片名、演员、关键词",
            "showHistory": true
          },
          "onSubmit": [
            {
              "type": "setState",
              "patch": {
                "keyword": "${event.keyword}",
                "page": 1
              }
            }
          ]
        },
        {
          "id": "media_search_sheet_recent",
          "type": "ChipGroup",
          "props": {
            "options": "${state.recentSearches}",
            "value": "${state.keyword}"
          },
          "onChange": [
            {
              "type": "setState",
              "patch": {
                "keyword": "${event.value}"
              }
            }
          ]
        },
        {
          "id": "media_search_sheet_nav",
          "type": "BottomNav",
          "bind": "${state.activeTab}",
          "props": {
            "presentation": "icon-label",
            "activeValue": "${state.activeTab}",
            "sheetSlot": "footer",
            "items": [
              {
                "key": "home",
                "label": "首页",
                "icon": "home",
                "page": "home"
              },
              {
                "key": "search",
                "label": "搜索",
                "icon": "search",
                "page": "search"
              },
              {
                "key": "library",
                "label": "片库",
                "icon": "library",
                "page": "library"
              }
            ]
          }
        }
      ]
    }
  ]
}''',
  },
  {
    'id': 'media-library-bottom-sheet',
    'title': '片库空态底部抽屉',
    'category': 'ui',
    'summary': '收藏与历史记录切换、列表/网格显示选择、可复用空态和固定图标导航。',
    'snippet': r'''{
  "id": "media_library_sheet_root",
  "type": "Page",
  "children": [
    {
      "id": "media_library_sheet_background",
      "type": "Grid",
      "props": {
        "columns": {
          "mobile": 3,
          "tablet": 5,
          "desktop": 6
        },
        "gap": 12,
        "aspectRatio": 0.58
      },
      "bind": "${state.items}",
      "itemTemplate": {
        "id": "media_library_sheet_backdrop_card",
        "type": "MediaCard",
        "variant": "clean-poster",
        "props": {
          "title": "${item.title}",
          "cover": "${item.cover}"
        }
      }
    },
    {
      "id": "media_library_sheet",
      "type": "BottomSheet",
      "props": {
        "open": "${state.sheetOpen}",
        "expanded": true,
        "expandedHeight": 92
      },
      "onClick": [
        {
          "type": "setState",
          "patch": {
            "sheetOpen": false
          }
        }
      ],
      "children": [
        {
          "id": "media_library_sheet_title",
          "type": "Text",
          "props": {
            "text": "我的视频",
            "size": "xl",
            "weight": "bold"
          }
        },
        {
          "id": "media_library_sheet_tabs",
          "type": "FilterBar",
          "variant": "segmented",
          "props": {
            "options": [
              {
                "label": "我的视频",
                "value": "favorites"
              },
              {
                "label": "历史记录",
                "value": "history"
              }
            ],
            "activeValue": "${state.libraryTab}"
          },
          "onChange": [
            {
              "type": "setState",
              "patch": {
                "libraryTab": "${event.value}"
              }
            }
          ]
        },
        {
          "id": "media_library_sheet_view",
          "type": "ViewSwitch",
          "props": {
            "value": "${state.libraryView}",
            "options": [
              {
                "label": "列表",
                "value": "list"
              },
              {
                "label": "网格",
                "value": "grid"
              },
              {
                "label": "管理",
                "value": "manage"
              }
            ]
          },
          "onChange": [
            {
              "type": "setState",
              "patch": {
                "libraryView": "${event.value}"
              }
            }
          ]
        },
        {
          "id": "media_library_sheet_empty",
          "type": "Section",
          "props": {
            "title": "还没有收藏",
            "subtitle": "在详情页点击收藏，就会出现在这里"
          }
        },
        {
          "id": "media_library_sheet_nav",
          "type": "BottomNav",
          "bind": "${state.activeTab}",
          "props": {
            "presentation": "icon-label",
            "activeValue": "${state.activeTab}",
            "sheetSlot": "footer",
            "items": [
              {
                "key": "home",
                "label": "首页",
                "icon": "home",
                "page": "home"
              },
              {
                "key": "search",
                "label": "搜索",
                "icon": "search",
                "page": "search"
              },
              {
                "key": "library",
                "label": "片库",
                "icon": "library",
                "page": "library"
              }
            ]
          }
        }
      ]
    }
  ]
}''',
  },
  {
    'id': 'media-detail-episode-sheet',
    'title': '详情与选集底部抽屉',
    'category': 'ui',
    'summary': '海报主视觉上叠加可收起/展开详情抽屉；季集列表滚动，操作区可固定。',
    'snippet': r'''{
  "id": "media_detail_sheet_root",
  "type": "Page",
  "children": [
    {
      "id": "media_detail_sheet_hero",
      "type": "DetailHeader",
      "props": {
        "title": "${state.detail.title}",
        "cover": "${state.detail.cover}",
        "description": "${state.detail.description}"
      }
    },
    {
      "id": "media_detail_episode_sheet",
      "type": "BottomSheet",
      "props": {
        "open": true,
        "expanded": "${state.sheetExpanded}",
        "peekHeight": 45,
        "expandedHeight": 92
      },
      "onChange": [
        {
          "type": "setState",
          "patch": {
            "sheetExpanded": "${event.value}"
          }
        }
      ],
      "children": [
        {
          "id": "media_detail_sheet_title",
          "type": "Text",
          "props": {
            "text": "选集 · 共 ${state.episodeCount} 集",
            "size": "lg",
            "weight": "bold"
          }
        },
        {
          "id": "media_detail_sheet_description",
          "type": "Text",
          "props": {
            "text": "${state.detail.description}",
            "size": "sm"
          }
        },
        {
          "id": "media_detail_sheet_resume",
          "type": "ActionButton",
          "variant": "primary",
          "props": {
            "label": "▶ 继续播放 · ${state.resumeLabel}"
          },
          "onClick": [
            {
              "type": "playMedia",
              "mediaType": "video",
              "url": "${state.resumeUrl}",
              "title": "${state.detail.title}",
              "episodeTitle": "${state.resumeLabel}"
            }
          ]
        },
        {
          "id": "media_detail_sheet_picker",
          "type": "SeasonEpisodePicker",
          "bind": "${state.seasons}",
          "props": {
            "seasonLayout": "tabs",
            "episodeLayout": "grid",
            "episodeColumns": 6,
            "preserveEpisodeById": true
          },
          "onClick": [
            {
              "type": "playMedia",
              "mediaType": "video",
              "url": "${item.url}",
              "title": "${state.detail.title}",
              "episodeTitle": "${item.name}"
            }
          ]
        }
      ]
    }
  ]
}''',
  },
];
