import 'package:flutter/material.dart';
import 'feature_guide_anchor_registry.dart';
import 'feature_guide_models.dart';

/// Flutter 客户端连贯动作联动式新手功能引导剧本
/// 严格遵守白盒零内置业务代码规范：仅演示容器通用操作与真实按钮位置，不预置任何第三方具体规则或链接。
class FeatureGuideScripts {
  FeatureGuideScripts._();

  static List<FeatureGuideStep> stepsForChapter(
    GuideChapter chapter, {
    required bool isOfflineOnly,
    bool hasActiveRules = true,
    bool mcpEnabled = false,
    bool allowLan = false,
  }) {
    final raw = switch (chapter) {
      GuideChapter.importGuide => _importSteps,
      GuideChapter.usageGuide => _usageSteps,
      GuideChapter.sidebarGuide => _sidebarSteps,
      GuideChapter.mcpSetup =>
        _mcpSteps(mcpEnabled: mcpEnabled, allowLan: allowLan),
    };
    return FeatureGuideFilter.filterSteps(
      raw,
      isOfflineOnly: isOfflineOnly,
      hasActiveRules: hasActiveRules,
    );
  }

  static List<FeatureGuideStep> fullTourSteps({
    required bool isOfflineOnly,
    bool hasActiveRules = true,
  }) {
    final chapters = hasActiveRules
        ? const [
            GuideChapter.usageGuide,
            GuideChapter.sidebarGuide,
            GuideChapter.importGuide
          ]
        : const [
            GuideChapter.importGuide,
            GuideChapter.sidebarGuide,
            GuideChapter.usageGuide
          ];
    return [
      for (final c in chapters)
        ...stepsForChapter(c,
            isOfflineOnly: isOfflineOnly, hasActiveRules: hasActiveRules),
    ];
  }

  static List<FeatureGuideStep> _mcpSteps(
          {required bool mcpEnabled, required bool allowLan}) =>
      [
        _mcpSettingsStep(),
        _mcpGatewayStep(),
        _mcpLocalStep(mcpEnabled),
        _mcpLanStep(allowLan),
        _mcpCopyConfigStep(),
      ];

  static FeatureGuideStep _mcpSettingsStep() => const FeatureGuideStep(
        id: 'mcp_open_settings',
        chapter: GuideChapter.mcpSetup,
        title: '第 1 步：从侧边栏进入系统设置',
        description: '教程已展开侧边栏。点击「系统设置」打开多端协同与中枢设置，再进入 AI 助手与 MCP 网关。',
        icon: Icons.settings_outlined,
        anchorId: FeatureGuideAnchors.sidebarNavSettings,
        sidebarSectionName: 'apps',
        advanceOnTargetTap: true,
        targetHint: '打开系统设置',
      );

  static FeatureGuideStep _mcpGatewayStep() => const FeatureGuideStep(
        id: 'mcp_open_gateway',
        chapter: GuideChapter.mcpSetup,
        title: '第 2 步：打开 AI 助手与 MCP 网关',
        description: '在设置页找到「AI 助手与 MCP 网关」，点击高亮卡片进入本地服务配置；也可直接点击「下一步」自动跳转。',
        icon: Icons.hub_outlined,
        anchorId: FeatureGuideAnchors.settingsAgentMcp,
        advanceOnTargetTap: true,
        targetHint: '打开 MCP 网关设置',
      );

  static FeatureGuideStep _mcpLocalStep(bool enabled) => FeatureGuideStep(
        id: enabled ? 'mcp_local_enabled' : 'mcp_local_enable',
        chapter: GuideChapter.mcpSetup,
        title: enabled ? '本地 MCP 已启用' : '第 3 步：启用本地 MCP 模式',
        description: enabled
            ? '当前本地 MCP 服务已启用。保持开关开启并点击「下一步」继续。'
            : '点击高亮的开关启动本地 MCP 服务；若只在本机使用，之后可跳过局域网步骤。',
        icon: Icons.power_settings_new_rounded,
        anchorId: enabled ? null : FeatureGuideAnchors.agentMcpEnabled,
        allowTargetTap: !enabled,
        advanceOnTargetTap: !enabled,
        targetHint: enabled ? null : '启用本地 MCP',
      );

  static FeatureGuideStep _mcpLanStep(bool enabled) => FeatureGuideStep(
        id: enabled ? 'mcp_lan_enabled' : 'mcp_lan_optional',
        chapter: GuideChapter.mcpSetup,
        title: enabled ? '局域网接入已开启' : '第 4 步：按需允许局域网接入',
        description: enabled
            ? '当前已允许局域网 AI 接入。局域网设备需与本机处于同一可信网络，并使用 Bearer 配对令牌。'
            : '需要其他设备连接时，开启高亮开关。连接设备需在同一可信局域网，访问时使用 Bearer 配对令牌；只在本机使用可点「下一步」跳过。',
        icon: Icons.wifi_tethering_rounded,
        anchorId: enabled ? null : FeatureGuideAnchors.agentMcpAllowLan,
        allowTargetTap: !enabled,
        advanceOnTargetTap: !enabled,
        targetHint: enabled ? null : '可选：允许局域网 AI 接入',
      );

  static FeatureGuideStep _mcpCopyConfigStep() => const FeatureGuideStep(
        id: 'mcp_copy_config',
        chapter: GuideChapter.mcpSetup,
        title: '第 5 步：复制 MCP 配置',
        description:
            '点击「复制 MCP 配置」即可复制当前 JSON。局域网模式会带上当前端点和 Bearer 令牌；若局域网地址尚未检测到，请先连接 Wi-Fi 并刷新地址。',
        icon: Icons.content_copy_rounded,
        anchorId: FeatureGuideAnchors.agentMcpCopyConfig,
        fallbackAnchorId: FeatureGuideAnchors.agentMcpEnabled,
        advanceOnTargetTap: true,
        targetHint: '复制当前 MCP JSON 配置',
      );

  static const List<FeatureGuideStep> _importSteps = [
    FeatureGuideStep(
      id: 'import_empty_repo',
      chapter: GuideChapter.importGuide,
      title: '方式一：从规则仓库一键导入',
      description: '已为您打开「小程序管理」页。初次使用可直接点击高亮的「规则仓库一键导入」大按钮，按分类挑选安装所需小程序。',
      icon: Icons.cloud_download_outlined,
      anchorId: FeatureGuideAnchors.rulesEmptyRepoBtn,
      requiresEmptyRules: true,
      targetHint: '规则仓库一键导入按钮',
    ),
    FeatureGuideStep(
      id: 'import_empty_cmd',
      chapter: GuideChapter.importGuide,
      title: '方式二：导入口令',
      description:
          '点击高亮的「导入口令」打开文本导入窗口；文件/备份包导入与本地脚本目录扫描可从管理页「+」或「更多」菜单进入。点击「下一步」，我将为您直接弹出导入窗口！',
      icon: Icons.add_link_rounded,
      anchorId: FeatureGuideAnchors.rulesEmptyImportBtn,
      requiresEmptyRules: true,
      targetHint: '点击下一步自动打开',
    ),
    FeatureGuideStep(
      id: 'import_manager_add',
      chapter: GuideChapter.importGuide,
      title: '小程序管理：右上角「+」导入总入口',
      description:
          '已为您打开「小程序管理」页。右上角「+」菜单集合了「导入规则口令」「导入文件/备份包」「扫描本地脚本目录」「新建分组」与「新建规则」；「更多」菜单也提供文件导入和目录扫描。点击「下一步」自动为您弹出导入弹窗！',
      icon: Icons.add_circle_outline_rounded,
      anchorId: FeatureGuideAnchors.rulesAddMenu,
      requiresActiveRules: true,
      targetHint: '所有导入与新建总入口',
    ),
    FeatureGuideStep(
      id: 'import_dialog_input',
      chapter: GuideChapter.importGuide,
      title: '口令导入窗：输入框位置',
      description:
          '已为您自动弹出「导入小程序口令」窗口。把规则口令、￥口令、base64:// 或 JSON 规则粘贴到这个输入框中即可识别。',
      icon: Icons.edit_outlined,
      anchorId: FeatureGuideAnchors.ruleImportInput,
      targetHint: '在这里输入或粘贴口令',
      tips: [
        '平时复制口令后直接切回应用，剪切板检测也会自动弹窗提示导入',
      ],
    ),
    FeatureGuideStep(
      id: 'import_dialog_paste',
      chapter: GuideChapter.importGuide,
      title: '口令导入窗：一键粘贴剪贴板',
      description: '如果刚复制了规则口令，点击输入框内的剪贴板图标即可快速填入，省去长按粘贴操作。',
      icon: Icons.content_paste_rounded,
      anchorId: FeatureGuideAnchors.ruleImportPasteBtn,
      targetHint: '一键读取剪贴板',
    ),
    FeatureGuideStep(
      id: 'import_dialog_confirm',
      chapter: GuideChapter.importGuide,
      title: '选好分组后点击「确认导入」',
      description: '填写口令并确认推荐分组后，点击右下角「确认导入」即可加入本地小程序列表。下一步带您看侧边栏快捷仓库入口。',
      icon: Icons.check_circle_outline_rounded,
      anchorId: FeatureGuideAnchors.ruleImportConfirmBtn,
      targetHint: '最后点此完成导入',
    ),
    FeatureGuideStep(
      id: 'import_repo_sidebar',
      chapter: GuideChapter.importGuide,
      title: '日常快捷入口：侧边栏「规则仓库」',
      description: '已为您收起弹窗并切至侧边栏「规则仓库」。日常无需进入管理页，拉开侧边栏点击此处即可浏览市场并一键导入或更新规则。',
      icon: Icons.storefront_outlined,
      anchorId: FeatureGuideAnchors.sidebarNavRepo,
      sidebarSectionName: 'repo',
      targetHint: '右侧已展开规则仓库',
    ),
  ];

  static const List<FeatureGuideStep> _usageSteps = [
    FeatureGuideStep(
      id: 'usage_empty_market',
      chapter: GuideChapter.usageGuide,
      title: '当前暂无小程序：点此前往规则市场',
      description: '本地还没有已导入的小程序。您可以直接点击高亮的「规则市场」按钮挑选安装，安装后主页即刻渲染内容。',
      icon: Icons.storefront_outlined,
      anchorId: FeatureGuideAnchors.workbenchMarketBtn,
      requiresEmptyRules: true,
      targetHint: '点击打开规则市场',
    ),
    FeatureGuideStep(
      id: 'usage_empty_import',
      chapter: GuideChapter.usageGuide,
      title: '或点此导入本地规则 / 口令',
      description: '也可以点击高亮的「导入规则/小程序」按钮打开管理页导入外部口令或本地规则包。',
      icon: Icons.upload_file_rounded,
      anchorId: FeatureGuideAnchors.workbenchImportBtn,
      requiresEmptyRules: true,
      targetHint: '点击打开导入管理',
    ),
    FeatureGuideStep(
      id: 'usage_menu_switch',
      chapter: GuideChapter.usageGuide,
      title: '第 1 步：点击左上角菜单呼出负一屏',
      description:
          '在主页点击左上角这个菜单按钮（或从左边缘向右滑动）即可打开侧边栏切换小程序。可直接点击该按钮，或点「下一步」由我帮您展开！',
      icon: Icons.menu_open_rounded,
      anchorId: FeatureGuideAnchors.titleBarMenu,
      requiresActiveRules: true,
      advanceOnTargetTap: true,
      targetHint: '点此或下一步展开侧边栏',
    ),
    FeatureGuideStep(
      id: 'usage_pick_rule',
      chapter: GuideChapter.usageGuide,
      title: '第 2 步：在列表点击任意小程序切源',
      description:
          '已为您展开侧边栏。在高亮的小程序列表区上下滚动，点击任意小程序卡片即可立刻切换并在主页加载内容。点「下一步」自动回到主页。',
      icon: Icons.touch_app_outlined,
      anchorId: FeatureGuideAnchors.sidebarAppsList,
      requiresActiveRules: true,
      sidebarSectionName: 'apps',
      targetHint: '点击列表中任一小程序',
    ),
    FeatureGuideStep(
      id: 'usage_search',
      chapter: GuideChapter.usageGuide,
      title: '第 3 步：顶栏全网与规则内搜索',
      description: '已收起侧边栏回到主页。点击顶部高亮的搜索胶囊框，可在当前小程序内检索或执行多规则全网聚合搜索。',
      icon: Icons.search_rounded,
      anchorId: FeatureGuideAnchors.titleBarSearch,
      requiresActiveRules: true,
      targetHint: '点此发起搜索',
      actionLabel: '打开搜索页试看',
      quickAction: GuideQuickAction.openSearch,
    ),
    FeatureGuideStep(
      id: 'usage_filter_bar',
      chapter: GuideChapter.usageGuide,
      title: '第 4 步：使用分类与多维筛选栏',
      description: '点击这里的分类标签或筛选下拉项，可切换频道、地区或排序；如果当前小程序未定义分类栏，则会在下方直接展示推荐内容。',
      icon: Icons.tune_rounded,
      anchorId: FeatureGuideAnchors.homeFilterBar,
      fallbackAnchorId: FeatureGuideAnchors.homeViewport,
      requiresActiveRules: true,
      targetHint: '切换分类与筛选条件',
    ),
    FeatureGuideStep(
      id: 'usage_first_item',
      chapter: GuideChapter.usageGuide,
      title: '第 5 步：点击卡片进入详情剧场 / 长按菜单',
      description:
          '点击高亮的内容卡片即可进入详情页（视频类自动停靠内嵌剧场播放、支持选集、收藏与多线聚合）；长按卡片可触发更多上下文操作。',
      icon: Icons.smart_display_outlined,
      anchorId: FeatureGuideAnchors.homeFirstItem,
      requiresActiveRules: true,
      targetHint: '点击看详情 · 长按菜单',
    ),
  ];

  static const List<FeatureGuideStep> _sidebarSteps = [
    FeatureGuideStep(
      id: 'sidebar_profile',
      chapter: GuideChapter.sidebarGuide,
      title: '云端账号头像入口',
      description: '点击左上角头像可进入云端通行证，查看账号状态、绑定仓库与个人资料。',
      icon: Icons.account_circle_outlined,
      anchorId: FeatureGuideAnchors.sidebarProfile,
      requiresCloudAuth: true,
      sidebarSectionName: 'history',
      targetHint: '云端通行证入口',
    ),
    FeatureGuideStep(
      id: 'sidebar_checkin',
      chapter: GuideChapter.sidebarGuide,
      title: '每日签到条',
      description: '展示云端积分并支持一键签到，离线模式下会自动隐藏。',
      icon: Icons.event_available_outlined,
      anchorId: FeatureGuideAnchors.sidebarCheckin,
      requiresCloudAuth: true,
      sidebarSectionName: 'history',
      targetHint: '每日签到状态条',
    ),
    FeatureGuideStep(
      id: 'sidebar_nav_history',
      chapter: GuideChapter.sidebarGuide,
      title: '导航 1：最近浏览（默认首屏）',
      description: '打开侧边栏默认展示「最近浏览」，右侧可直接点开最近访问过的小程序、播放足迹或我的收藏续播。',
      icon: Icons.history_rounded,
      anchorId: FeatureGuideAnchors.sidebarNavHistory,
      sidebarSectionName: 'history',
      targetHint: '右侧已切换最近浏览',
    ),
    FeatureGuideStep(
      id: 'sidebar_nav_apps',
      chapter: GuideChapter.sidebarGuide,
      title: '导航 2：我的程序',
      description: '点击左侧「我的程序」可切换至全部小程序面板，右侧联动展示顶部工具栏与已安装小程序列表。',
      icon: Icons.apps_rounded,
      anchorId: FeatureGuideAnchors.sidebarNavApps,
      sidebarSectionName: 'apps',
      targetHint: '右侧已联动我的程序面板',
    ),
    FeatureGuideStep(
      id: 'sidebar_apps_search',
      chapter: GuideChapter.sidebarGuide,
      title: '小程序搜索框',
      description: '在右侧顶部输入名称、作者或分组关键字，即可实时过滤本地小程序。',
      icon: Icons.manage_search_rounded,
      anchorId: FeatureGuideAnchors.sidebarAppsSearch,
      sidebarSectionName: 'apps',
      targetHint: '输入关键字过滤列表',
    ),
    FeatureGuideStep(
      id: 'sidebar_apps_group',
      chapter: GuideChapter.sidebarGuide,
      title: '分类分组下拉',
      description: '点击高亮下拉按钮按「影视、音乐、小说、漫画、听书、工具」或自定义分组快速切换视图。',
      icon: Icons.folder_outlined,
      anchorId: FeatureGuideAnchors.sidebarAppsGroup,
      sidebarSectionName: 'apps',
      targetHint: '切换小程序分组',
    ),
    FeatureGuideStep(
      id: 'sidebar_apps_manage',
      chapter: GuideChapter.sidebarGuide,
      title: '小程序管理快捷按钮',
      description: '点击此按钮直达「小程序管理」全屏页，进行导入、批量删除、分组整理与编辑规则。',
      icon: Icons.dashboard_customize_outlined,
      anchorId: FeatureGuideAnchors.sidebarAppsManage,
      sidebarSectionName: 'apps',
      targetHint: '点此打开管理页',
    ),
    FeatureGuideStep(
      id: 'sidebar_apps_list',
      chapter: GuideChapter.sidebarGuide,
      title: '小程序列表区',
      description: '点击列表中的任意小程序卡片，侧边栏会自动收起并在主页切换运行该小程序。',
      icon: Icons.view_list_rounded,
      anchorId: FeatureGuideAnchors.sidebarAppsList,
      sidebarSectionName: 'apps',
      targetHint: '点击卡片即刻切换',
    ),
    FeatureGuideStep(
      id: 'sidebar_nav_downloads',
      chapter: GuideChapter.sidebarGuide,
      title: '导航 3：离线缓存',
      description: '已切换至「离线缓存」，右侧可查看音视频下载进度与已完成的本地缓存文件。',
      icon: Icons.download_for_offline_outlined,
      anchorId: FeatureGuideAnchors.sidebarNavDownloads,
      sidebarSectionName: 'downloads',
      targetHint: '右侧已切换缓存队列',
    ),
    FeatureGuideStep(
      id: 'sidebar_nav_repo',
      chapter: GuideChapter.sidebarGuide,
      title: '导航 4：规则仓库',
      description: '已切换至「规则仓库」，右侧展示订阅源规则索引，支持按分类检索与一键安装/切换历史版本。',
      icon: Icons.cloud_download_outlined,
      anchorId: FeatureGuideAnchors.sidebarNavRepo,
      sidebarSectionName: 'repo',
      targetHint: '右侧已切换规则市场',
    ),
    FeatureGuideStep(
      id: 'sidebar_nav_capabilities',
      chapter: GuideChapter.sidebarGuide,
      title: '导航 5：能力底座',
      description: '已切换至「能力底座」，右侧可管理网盘挂载、刮削、运行环境等底层扩展能力开关。',
      icon: Icons.extension_outlined,
      anchorId: FeatureGuideAnchors.sidebarNavCapabilities,
      sidebarSectionName: 'capabilities',
      targetHint: '右侧已切换能力底座',
    ),
    FeatureGuideStep(
      id: 'sidebar_nav_share',
      chapter: GuideChapter.sidebarGuide,
      title: '导航 6：规则分享',
      description: '已切换至「规则分享」，右侧可浏览规则广场或发布/复用通用规则模板。',
      icon: Icons.share_outlined,
      anchorId: FeatureGuideAnchors.sidebarNavShare,
      sidebarSectionName: 'share',
      targetHint: '右侧已切换规则广场',
    ),
    FeatureGuideStep(
      id: 'sidebar_nav_invite',
      chapter: GuideChapter.sidebarGuide,
      title: '导航 7：我的邀请',
      description: '已切换至「我的邀请」，右侧展示个人邀请码与邀请记录（离线模式下自动隐藏）。',
      icon: Icons.confirmation_number_outlined,
      anchorId: FeatureGuideAnchors.sidebarNavInvite,
      requiresCloudAuth: true,
      sidebarSectionName: 'invite',
      targetHint: '右侧已切换我的邀请',
    ),
    FeatureGuideStep(
      id: 'sidebar_nav_more',
      chapter: GuideChapter.sidebarGuide,
      title: '导航 8：工具管理',
      description: '已切换至「工具管理」，右侧汇集分组整理、云盘工具与进阶维护工具。',
      icon: Icons.handyman_outlined,
      anchorId: FeatureGuideAnchors.sidebarNavMore,
      sidebarSectionName: 'more',
      targetHint: '右侧已切换工具管理',
    ),
    FeatureGuideStep(
      id: 'sidebar_nav_guide',
      chapter: GuideChapter.sidebarGuide,
      title: '导航 9：教程引导',
      description: '已切换至独立「教程引导」分区，集合了软件内交互式引导与 B 站等视频外链教学及社区分享。',
      icon: Icons.ondemand_video_outlined,
      anchorId: FeatureGuideAnchors.sidebarNavGuide,
      sidebarSectionName: 'guide',
      targetHint: '右侧已切换教程引导',
    ),
    FeatureGuideStep(
      id: 'sidebar_nav_feedback',
      chapter: GuideChapter.sidebarGuide,
      title: '导航 10：问题反馈',
      description: '已切换至「问题反馈」，右侧可直接填写并提交异常反馈或诊断日志。',
      icon: Icons.feedback_outlined,
      anchorId: FeatureGuideAnchors.sidebarNavFeedback,
      sidebarSectionName: 'feedback',
      targetHint: '右侧已切换问题反馈',
    ),
    FeatureGuideStep(
      id: 'sidebar_nav_settings',
      chapter: GuideChapter.sidebarGuide,
      title: '导航 11：系统设置',
      description:
          '点击高亮的「系统设置」按钮将打开「多端协同与中枢设置」（WebDAV、局域网互传、外观与播控偏好，以及随时重看本新手引导）。',
      icon: Icons.settings_outlined,
      anchorId: FeatureGuideAnchors.sidebarNavSettings,
      sidebarSectionName: 'apps',
      targetHint: '点此直接打开系统设置',
    ),
  ];
}
