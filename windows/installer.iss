; Inno Setup 7 构建脚本 - 墨海云笈 Windows 标准安装程序
#define MyAppName "墨海云笈"
#ifndef MyAppVersion
  #define MyAppVersion "1.0.7"
#endif
#define MyAppPublisher "DeepCloud Team"
#define MyAppExeName "deepcloud_mobile.exe"
#ifndef MyAppSourcePath
  #define MyAppSourcePath "..\build\windows\x64\runner\Release"
#endif

[Setup]
AppId={{D3E9C102-4A7B-4B52-9A8E-DEEPCLOUD001}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppMutex=DeepCloudMobileAppMutex
CloseApplications=yes
RestartApplications=yes
DefaultDirName={autopf}\{#MyAppName}
DisableProgramGroupPage=yes
OutputDir=..\dist
OutputBaseFilename=墨海云笈_Windows_Setup_v{#MyAppVersion}
SetupIconFile=runner\resources\app_icon.ico
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
ArchitecturesInstallIn64BitMode=x64compatible
UninstallDisplayIcon={app}\{#MyAppExeName}
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog

[Languages]
#if FileExists(CompilerPath + "Languages\ChineseSimplified.isl")
Name: "chinesesimplified"; MessagesFile: "compiler:Languages\ChineseSimplified.isl"
#endif
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#MyAppSourcePath}\{#MyAppExeName}"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#MyAppSourcePath}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs; Excludes: "*.msix,AppxManifest.xml,*.pfx,*.cer,*.bat,data\deepcloud_auth_vault.json,data\databases\*,data\deepcloud_cookies\*,data\deepcloud_hiker_files\*,data\logs\*,data\python_runtime\*,data\SeaCloudUpdates\*,data\tvbox_pc_jar\*,data\data\*"

[Icons]
Name: "{autoprograms}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Registry]
; 默认无感注册 HKCU「用墨海云笈打开」右键菜单与打开方式（免提权、不修改 UserChoice、卸载自动清理）
Root: HKCU; Subkey: "Software\Classes\Applications\{#MyAppExeName}"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "{#MyAppName}"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\Applications\{#MyAppExeName}\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"
Root: HKCU; Subkey: "Software\Classes\Applications\{#MyAppExeName}\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""
Root: HKCU; Subkey: "Software\Classes\DeepCloud.Mobile"; ValueType: string; ValueData: "{#MyAppName}"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\DeepCloud.Mobile\DefaultIcon"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"",0"
Root: HKCU; Subkey: "Software\Classes\DeepCloud.Mobile\shell\open\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""
#define Ext ""
#sub RegisterOwnedExt
  Root: HKCU; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: "{#Ext}"; ValueData: ""; Flags: uninsdeletevalue
  Root: HKCU; Subkey: "Software\Classes\{#Ext}\OpenWithProgids"; ValueType: string; ValueName: "DeepCloud.Mobile"; ValueData: ""; Flags: uninsdeletevalue
  Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\{#Ext}\shell\OpenWithDeepCloud"; ValueType: string; ValueData: "用{#MyAppName}打开"; Flags: uninsdeletekey
  Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\{#Ext}\shell\OpenWithDeepCloud"; ValueType: string; ValueName: "Icon"; ValueData: """{app}\{#MyAppExeName}"",0"
  Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\{#Ext}\shell\OpenWithDeepCloud\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""
#endsub
#sub RegisterSharedExt
  ; 通用格式仅追加「打开方式」候选与「用墨海云笈打开」右键菜单，不写 OpenWithProgids，绝不抢占默认打开方式
  Root: HKCU; Subkey: "Software\Classes\Applications\{#MyAppExeName}\SupportedTypes"; ValueType: string; ValueName: "{#Ext}"; ValueData: ""; Flags: uninsdeletevalue
  Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\{#Ext}\shell\OpenWithDeepCloud"; ValueType: string; ValueData: "用{#MyAppName}打开"; Flags: uninsdeletekey
  Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\{#Ext}\shell\OpenWithDeepCloud"; ValueType: string; ValueName: "Icon"; ValueData: """{app}\{#MyAppExeName}"",0"
  Root: HKCU; Subkey: "Software\Classes\SystemFileAssociations\{#Ext}\shell\OpenWithDeepCloud\command"; ValueType: string; ValueData: """{app}\{#MyAppExeName}"" ""%1"""
#endsub
#define Ext ".hkzip"
#expr RegisterOwnedExt
#define Ext ".hiker"
#expr RegisterOwnedExt
#define Ext ".hkpkg"
#expr RegisterOwnedExt
#define Ext ".dcbackup"
#expr RegisterOwnedExt
#define Ext ".dcskin"
#expr RegisterOwnedExt
#define Ext ".dcapp"
#expr RegisterOwnedExt
#define Ext ".dcsnap"
#expr RegisterOwnedExt
#define Ext ".json"
#expr RegisterSharedExt
#define Ext ".py"
#expr RegisterSharedExt
#define Ext ".m3u"
#expr RegisterSharedExt
#define Ext ".m3u8"
#expr RegisterSharedExt

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#StringChange(MyAppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent
