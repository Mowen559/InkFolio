// GENERATED CODE - DO NOT MODIFY BY HAND.
// Source of truth: packages/deep-page-dsl/src/oss-widgets-manifest.json
// Run `npm run sync:oss-widgets` after modifying the manifest.

const List<Map<String, String>> kGeneratedOssLibraries = [
  {
    'id': 'shadcn',
    'package': 'shadcn_ui',
    'version': '0.16.3',
    'themeScope': 'ShadTheme',
    'status': 'active',
    'note': '原生 ShadTheme 隔离作用域，自动跟随宿主深浅色或通过 props.theme 强制指定',
  },
  {
    'id': 'forui',
    'package': 'forui',
    'version': '^0.7.0',
    'themeScope': 'FTheme',
    'status': 'active',
    'note': '原生 FTheme 隔离作用域（FThemes.zinc.dark / light）',
  },
  {
    'id': 'fluent',
    'package': 'fluent_ui',
    'version': '^4.9.2',
    'themeScope': 'FluentTheme',
    'status': 'active',
    'note': '原生 FluentTheme + FluentLocalizations 隔离作用域（Windows 11 质感）',
  },
  {
    'id': 'cupertino',
    'package': 'flutter/cupertino',
    'version': 'sdk',
    'themeScope': 'CupertinoTheme',
    'status': 'active',
    'note': 'macOS / Apple 风格原生域；说明：macos_ui 2.2.0 需 Flutter 3.27+（Color.withValues），暂由 SDK CupertinoTheme 直通替代',
  },
];

const Set<String> kGeneratedOssWidgetIds = {
  'oss:shadcn:ShadButton',
  'oss:shadcn:ShadBadge',
  'oss:shadcn:ShadInput',
  'oss:shadcn:ShadSwitch',
  'oss:shadcn:ShadCheckbox',
  'oss:shadcn:ShadSlider',
  'oss:shadcn:ShadProgress',
  'oss:shadcn:ShadAlert',
  'oss:forui:FButton',
  'oss:forui:FBadge',
  'oss:forui:FTextField',
  'oss:forui:FSwitch',
  'oss:forui:FCheckbox',
  'oss:forui:FCard',
  'oss:forui:FAlert',
  'oss:fluent:FilledButton',
  'oss:fluent:Button',
  'oss:fluent:HyperlinkButton',
  'oss:fluent:TextBox',
  'oss:fluent:ToggleSwitch',
  'oss:fluent:Checkbox',
  'oss:fluent:Slider',
  'oss:fluent:ProgressBar',
  'oss:fluent:InfoBar',
  'oss:cupertino:CupertinoButton',
  'oss:cupertino:CupertinoTextField',
  'oss:cupertino:CupertinoSwitch',
  'oss:cupertino:CupertinoSlider',
  'oss:cupertino:CupertinoActivityIndicator',
};

const List<Map<String, Object>> kGeneratedOssWidgets = [
  {
    'type': 'oss:shadcn:ShadButton',
    'library': 'shadcn',
    'widget': 'ShadButton',
    'summary': 'shadcn_ui 原厂按钮，支持 primary/secondary/outline/ghost/destructive 变体',
    'props': r'''{"label":"string","variant":["primary","secondary","outline","ghost","destructive"],"enabled":"boolean","theme":["auto","dark","light"]}''',
    'events': ['onClick'],
    'snippet': r'''{
  "id": "oss_shadcn_shadbutton",
  "type": "oss:shadcn:ShadButton",
  "props": {
    "label": "ShadButton",
    "variant": "primary",
    "enabled": true
  }
}''',
  },
  {
    'type': 'oss:shadcn:ShadBadge',
    'library': 'shadcn',
    'widget': 'ShadBadge',
    'summary': 'shadcn_ui 原厂徽章标签，支持 default/secondary/outline/destructive 变体',
    'props': r'''{"label":"string","variant":["default","secondary","outline","destructive"]}''',
    'events': [],
    'snippet': r'''{
  "id": "oss_shadcn_shadbadge",
  "type": "oss:shadcn:ShadBadge",
  "props": {
    "label": "ShadBadge",
    "variant": "default"
  }
}''',
  },
  {
    'type': 'oss:shadcn:ShadInput',
    'library': 'shadcn',
    'widget': 'ShadInput',
    'summary': 'shadcn_ui 原厂输入框，支持占位符、密码遮罩与值变更回调',
    'props': r'''{"placeholder":"string","initialValue":"string","obscureText":"boolean","enabled":"boolean"}''',
    'events': ['onChange'],
    'snippet': r'''{
  "id": "oss_shadcn_shadinput",
  "type": "oss:shadcn:ShadInput",
  "props": {
    "placeholder": "示例 placeholder",
    "initialValue": "示例 initialValue",
    "obscureText": true,
    "enabled": true
  }
}''',
  },
  {
    'type': 'oss:shadcn:ShadSwitch',
    'library': 'shadcn',
    'widget': 'ShadSwitch',
    'summary': 'shadcn_ui 原厂开关控件',
    'props': r'''{"value":"boolean","label":"string","sublabel":"string","enabled":"boolean"}''',
    'events': ['onChange'],
    'snippet': r'''{
  "id": "oss_shadcn_shadswitch",
  "type": "oss:shadcn:ShadSwitch",
  "props": {
    "value": true,
    "label": "ShadSwitch",
    "sublabel": "示例 sublabel",
    "enabled": true
  }
}''',
  },
  {
    'type': 'oss:shadcn:ShadCheckbox',
    'library': 'shadcn',
    'widget': 'ShadCheckbox',
    'summary': 'shadcn_ui 原厂复选框控件',
    'props': r'''{"value":"boolean","label":"string","sublabel":"string","enabled":"boolean"}''',
    'events': ['onChange'],
    'snippet': r'''{
  "id": "oss_shadcn_shadcheckbox",
  "type": "oss:shadcn:ShadCheckbox",
  "props": {
    "value": true,
    "label": "ShadCheckbox",
    "sublabel": "示例 sublabel",
    "enabled": true
  }
}''',
  },
  {
    'type': 'oss:shadcn:ShadSlider',
    'library': 'shadcn',
    'widget': 'ShadSlider',
    'summary': 'shadcn_ui 原厂滑块控件',
    'props': r'''{"value":"number","min":"number","max":"number","enabled":"boolean"}''',
    'events': ['onChange'],
    'snippet': r'''{
  "id": "oss_shadcn_shadslider",
  "type": "oss:shadcn:ShadSlider",
  "props": {
    "value": 0.6,
    "min": 0.6,
    "max": 0.6,
    "enabled": true
  }
}''',
  },
  {
    'type': 'oss:shadcn:ShadProgress',
    'library': 'shadcn',
    'widget': 'ShadProgress',
    'summary': 'shadcn_ui 原厂进度条（0.0 ~ 1.0）',
    'props': r'''{"value":"number"}''',
    'events': [],
    'snippet': r'''{
  "id": "oss_shadcn_shadprogress",
  "type": "oss:shadcn:ShadProgress",
  "props": {
    "value": 0.6
  }
}''',
  },
  {
    'type': 'oss:shadcn:ShadAlert',
    'library': 'shadcn',
    'widget': 'ShadAlert',
    'summary': 'shadcn_ui 原厂提示横幅，支持 default/destructive 变体',
    'props': r'''{"title":"string","description":"string","variant":["default","destructive"]}''',
    'events': [],
    'snippet': r'''{
  "id": "oss_shadcn_shadalert",
  "type": "oss:shadcn:ShadAlert",
  "props": {
    "title": "示例 title",
    "description": "示例 description",
    "variant": "default"
  }
}''',
  },
  {
    'type': 'oss:forui:FButton',
    'library': 'forui',
    'widget': 'FButton',
    'summary': 'forui 原厂按钮，支持 primary/secondary/outline/ghost/destructive 变体',
    'props': r'''{"label":"string","variant":["primary","secondary","outline","ghost","destructive"],"enabled":"boolean"}''',
    'events': ['onClick'],
    'snippet': r'''{
  "id": "oss_forui_fbutton",
  "type": "oss:forui:FButton",
  "props": {
    "label": "FButton",
    "variant": "primary",
    "enabled": true
  }
}''',
  },
  {
    'type': 'oss:forui:FBadge',
    'library': 'forui',
    'widget': 'FBadge',
    'summary': 'forui 原厂徽章，支持 primary/secondary/outline/destructive 变体',
    'props': r'''{"label":"string","variant":["primary","secondary","outline","destructive"]}''',
    'events': [],
    'snippet': r'''{
  "id": "oss_forui_fbadge",
  "type": "oss:forui:FBadge",
  "props": {
    "label": "FBadge",
    "variant": "primary"
  }
}''',
  },
  {
    'type': 'oss:forui:FTextField',
    'library': 'forui',
    'widget': 'FTextField',
    'summary': 'forui 原厂文本输入框',
    'props': r'''{"hint":"string","label":"string","enabled":"boolean"}''',
    'events': ['onChange'],
    'snippet': r'''{
  "id": "oss_forui_ftextfield",
  "type": "oss:forui:FTextField",
  "props": {
    "hint": "示例 hint",
    "label": "FTextField",
    "enabled": true
  }
}''',
  },
  {
    'type': 'oss:forui:FSwitch',
    'library': 'forui',
    'widget': 'FSwitch',
    'summary': 'forui 原厂开关控件',
    'props': r'''{"value":"boolean","label":"string","enabled":"boolean"}''',
    'events': ['onChange'],
    'snippet': r'''{
  "id": "oss_forui_fswitch",
  "type": "oss:forui:FSwitch",
  "props": {
    "value": true,
    "label": "FSwitch",
    "enabled": true
  }
}''',
  },
  {
    'type': 'oss:forui:FCheckbox',
    'library': 'forui',
    'widget': 'FCheckbox',
    'summary': 'forui 原厂复选框控件',
    'props': r'''{"value":"boolean","label":"string","enabled":"boolean"}''',
    'events': ['onChange'],
    'snippet': r'''{
  "id": "oss_forui_fcheckbox",
  "type": "oss:forui:FCheckbox",
  "props": {
    "value": true,
    "label": "FCheckbox",
    "enabled": true
  }
}''',
  },
  {
    'type': 'oss:forui:FCard',
    'library': 'forui',
    'widget': 'FCard',
    'summary': 'forui 原厂卡片容器',
    'props': r'''{"title":"string","subtitle":"string"}''',
    'events': [],
    'snippet': r'''{
  "id": "oss_forui_fcard",
  "type": "oss:forui:FCard",
  "props": {
    "title": "示例 title",
    "subtitle": "示例 subtitle"
  }
}''',
  },
  {
    'type': 'oss:forui:FAlert',
    'library': 'forui',
    'widget': 'FAlert',
    'summary': 'forui 原厂提示横幅，支持 primary/destructive 变体',
    'props': r'''{"title":"string","subtitle":"string","variant":["primary","destructive"]}''',
    'events': [],
    'snippet': r'''{
  "id": "oss_forui_falert",
  "type": "oss:forui:FAlert",
  "props": {
    "title": "示例 title",
    "subtitle": "示例 subtitle",
    "variant": "primary"
  }
}''',
  },
  {
    'type': 'oss:fluent:FilledButton',
    'library': 'fluent',
    'widget': 'FilledButton',
    'summary': 'fluent_ui Windows 11 主操作实心按钮',
    'props': r'''{"label":"string","enabled":"boolean"}''',
    'events': ['onClick'],
    'snippet': r'''{
  "id": "oss_fluent_filledbutton",
  "type": "oss:fluent:FilledButton",
  "props": {
    "label": "FilledButton",
    "enabled": true
  }
}''',
  },
  {
    'type': 'oss:fluent:Button',
    'library': 'fluent',
    'widget': 'Button',
    'summary': 'fluent_ui Windows 11 标准按钮',
    'props': r'''{"label":"string","enabled":"boolean"}''',
    'events': ['onClick'],
    'snippet': r'''{
  "id": "oss_fluent_button",
  "type": "oss:fluent:Button",
  "props": {
    "label": "Button",
    "enabled": true
  }
}''',
  },
  {
    'type': 'oss:fluent:HyperlinkButton',
    'library': 'fluent',
    'widget': 'HyperlinkButton',
    'summary': 'fluent_ui Windows 11 超链接按钮',
    'props': r'''{"label":"string","enabled":"boolean"}''',
    'events': ['onClick'],
    'snippet': r'''{
  "id": "oss_fluent_hyperlinkbutton",
  "type": "oss:fluent:HyperlinkButton",
  "props": {
    "label": "HyperlinkButton",
    "enabled": true
  }
}''',
  },
  {
    'type': 'oss:fluent:TextBox',
    'library': 'fluent',
    'widget': 'TextBox',
    'summary': 'fluent_ui Windows 11 输入框',
    'props': r'''{"placeholder":"string","enabled":"boolean"}''',
    'events': ['onChange'],
    'snippet': r'''{
  "id": "oss_fluent_textbox",
  "type": "oss:fluent:TextBox",
  "props": {
    "placeholder": "示例 placeholder",
    "enabled": true
  }
}''',
  },
  {
    'type': 'oss:fluent:ToggleSwitch',
    'library': 'fluent',
    'widget': 'ToggleSwitch',
    'summary': 'fluent_ui Windows 11 拨动开关',
    'props': r'''{"checked":"boolean","content":"string","enabled":"boolean"}''',
    'events': ['onChange'],
    'snippet': r'''{
  "id": "oss_fluent_toggleswitch",
  "type": "oss:fluent:ToggleSwitch",
  "props": {
    "checked": true,
    "content": "示例 content",
    "enabled": true
  }
}''',
  },
  {
    'type': 'oss:fluent:Checkbox',
    'library': 'fluent',
    'widget': 'Checkbox',
    'summary': 'fluent_ui Windows 11 复选框',
    'props': r'''{"checked":"boolean","content":"string","enabled":"boolean"}''',
    'events': ['onChange'],
    'snippet': r'''{
  "id": "oss_fluent_checkbox",
  "type": "oss:fluent:Checkbox",
  "props": {
    "checked": true,
    "content": "示例 content",
    "enabled": true
  }
}''',
  },
  {
    'type': 'oss:fluent:Slider',
    'library': 'fluent',
    'widget': 'Slider',
    'summary': 'fluent_ui Windows 11 滑块控件（默认 0 ~ 100）',
    'props': r'''{"value":"number","min":"number","max":"number","enabled":"boolean"}''',
    'events': ['onChange'],
    'snippet': r'''{
  "id": "oss_fluent_slider",
  "type": "oss:fluent:Slider",
  "props": {
    "value": 60,
    "min": 60,
    "max": 60,
    "enabled": true
  }
}''',
  },
  {
    'type': 'oss:fluent:ProgressBar',
    'library': 'fluent',
    'widget': 'ProgressBar',
    'summary': 'fluent_ui Windows 11 进度条（0 ~ 100，缺省为不确定态）',
    'props': r'''{"value":"number"}''',
    'events': [],
    'snippet': r'''{
  "id": "oss_fluent_progressbar",
  "type": "oss:fluent:ProgressBar",
  "props": {
    "value": 60
  }
}''',
  },
  {
    'type': 'oss:fluent:InfoBar',
    'library': 'fluent',
    'widget': 'InfoBar',
    'summary': 'fluent_ui Windows 11 信息横幅，支持 info/warning/error/success',
    'props': r'''{"title":"string","content":"string","severity":["info","warning","error","success"]}''',
    'events': [],
    'snippet': r'''{
  "id": "oss_fluent_infobar",
  "type": "oss:fluent:InfoBar",
  "props": {
    "title": "示例 title",
    "content": "示例 content",
    "severity": "info"
  }
}''',
  },
  {
    'type': 'oss:cupertino:CupertinoButton',
    'library': 'cupertino',
    'widget': 'CupertinoButton',
    'summary': 'Apple / macOS 风格按钮，支持 filled/default 变体',
    'props': r'''{"label":"string","variant":["filled","default"],"enabled":"boolean"}''',
    'events': ['onClick'],
    'snippet': r'''{
  "id": "oss_cupertino_cupertinobutton",
  "type": "oss:cupertino:CupertinoButton",
  "props": {
    "label": "CupertinoButton",
    "variant": "filled",
    "enabled": true
  }
}''',
  },
  {
    'type': 'oss:cupertino:CupertinoTextField',
    'library': 'cupertino',
    'widget': 'CupertinoTextField',
    'summary': 'Apple / macOS 风格输入框',
    'props': r'''{"placeholder":"string","enabled":"boolean"}''',
    'events': ['onChange'],
    'snippet': r'''{
  "id": "oss_cupertino_cupertinotextfield",
  "type": "oss:cupertino:CupertinoTextField",
  "props": {
    "placeholder": "示例 placeholder",
    "enabled": true
  }
}''',
  },
  {
    'type': 'oss:cupertino:CupertinoSwitch',
    'library': 'cupertino',
    'widget': 'CupertinoSwitch',
    'summary': 'Apple / macOS 风格开关控件',
    'props': r'''{"value":"boolean","enabled":"boolean"}''',
    'events': ['onChange'],
    'snippet': r'''{
  "id": "oss_cupertino_cupertinoswitch",
  "type": "oss:cupertino:CupertinoSwitch",
  "props": {
    "value": true,
    "enabled": true
  }
}''',
  },
  {
    'type': 'oss:cupertino:CupertinoSlider',
    'library': 'cupertino',
    'widget': 'CupertinoSlider',
    'summary': 'Apple / macOS 风格滑块控件（默认 0.0 ~ 1.0）',
    'props': r'''{"value":"number","min":"number","max":"number"}''',
    'events': ['onChange'],
    'snippet': r'''{
  "id": "oss_cupertino_cupertinoslider",
  "type": "oss:cupertino:CupertinoSlider",
  "props": {
    "value": 0.6,
    "min": 0.6,
    "max": 0.6
  }
}''',
  },
  {
    'type': 'oss:cupertino:CupertinoActivityIndicator',
    'library': 'cupertino',
    'widget': 'CupertinoActivityIndicator',
    'summary': 'Apple / macOS 风格加载指示器',
    'props': r'''{"radius":"number","animating":"boolean"}''',
    'events': [],
    'snippet': r'''{
  "id": "oss_cupertino_cupertinoactivityindicator",
  "type": "oss:cupertino:CupertinoActivityIndicator",
  "props": {
    "radius": 0.6,
    "animating": true
  }
}''',
  },
];
