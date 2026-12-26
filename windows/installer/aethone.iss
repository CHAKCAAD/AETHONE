; AETHONE — the Windows installer (r31, Inno Setup 6).
;
; The owner's report: the CI produced a portable folder/zip, and the app
; died with missing-DLL errors unless the user installed the Visual C++
; Redistributable by hand. This script builds a REAL installer:
;   * Program Files install, Start Menu entry, optional desktop shortcut,
;     an uninstaller (Apps & features), the pubspec version, the app icon;
;   * admin elevation (the app itself is requireAdministrator: the Wintun
;     adapter and the WFP strict-route filters refuse a normal token);
;   * the MSVC runtime twice over: the CRT DLLs ship APP-LOCAL beside
;     aethone.exe (the CI stages them from the build's own VS redist and
;     proves every PE import resolves), AND the matching vc_redist.x64.exe
;     runs silently when the system runtime is missing;
;   * AppMutex = the app's single-instance mutex: setup and uninstall ask
;     to close a running AETHONE first (the Restart Manager closes it);
;   * uninstall runs `aethone.exe --cleanup` first: restores an OS proxy a
;     crashed session left set, deletes the logon task and asks wintun.dll
;     to remove its driver.
;
; Compiled by .github/workflows/windows-installer.yml:
;   iscc /DAppVersion=1.0.7 /DAppBuild=9 /DSourceDir=<bundle>
;        /DRedistFile=<vc_redist.x64.exe> /DOutputDir=<dist> aethone.iss
; and, for the native Windows ARM64 build, by windows-installer-arm64.yml
; with /DAppArch=arm64 (/DRedistFile=<vc_redist.arm64.exe>). AppArch
; defaults to x64, which leaves the x64 installer exactly as before.

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef AppBuild
  #define AppBuild "0"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif
#ifndef RedistFile
  #define RedistFile ""
#endif
#ifndef AppArch
  #define AppArch "x64"
#endif
#if AppArch == "arm64"
  #define ArchAllowed "arm64"
  #define RedistName "vc_redist.arm64.exe"
  #define RuntimesKey "arm64"
#else
  #define ArchAllowed "x64compatible"
  #define RedistName "vc_redist.x64.exe"
  #define RuntimesKey "x64"
#endif
#ifndef OutputDir
  #define OutputDir "..\..\dist"
#endif

[Setup]
AppId={{5E2B9C4A-7D31-4F8E-A6B2-1C9D3E7F0A54}
AppName=AETHONE
AppVersion={#AppVersion}
AppVerName=AETHONE {#AppVersion}
AppPublisher=CHAKCAAD
AppPublisherURL=https://github.com/CHAKCAAD/AETHONE
AppSupportURL=https://t.me/AETHONE
VersionInfoVersion={#AppVersion}.{#AppBuild}
VersionInfoProductName=AETHONE
VersionInfoCompany=CHAKCAAD
VersionInfoDescription=AETHONE Setup
DefaultDirName={autopf}\AETHONE
DefaultGroupName=AETHONE
DisableProgramGroupPage=yes
PrivilegesRequired=admin
ArchitecturesAllowed={#ArchAllowed}
ArchitecturesInstallIn64BitMode={#ArchAllowed}
; Windows 10 1809+ (the runner's manifest targets Windows 10/11).
MinVersion=10.0.17763
OutputDir={#OutputDir}
OutputBaseFilename=aethone-{#AppVersion}-windows-{#AppArch}-setup
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\aethone.exe
UninstallDisplayName=AETHONE
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
AppMutex=AETHONE_SingleInstance_Mutex
CloseApplications=yes
RestartApplications=no
SetupLogging=yes
; Round 32 — the setup UI speaks every app language. The OS UI language
; picks the default (LanguageDetectionMethod=uilanguage matches each .isl's
; LanguageID: fa $0429, en $0409, ru $0419, zh-Hans $0804, tk $0442) and
; the language dialog is always shown so the user can override it.
ShowLanguageDialog=yes
LanguageDetectionMethod=uilanguage

[Languages]
; English and Russian ship with every Inno Setup 6 install ("compiler:").
; Farsi and Chinese Simplified are Inno's user-contributed translations,
; vendored VERBATIM from jrsoftware/issrc tag is-6_7_1 (the runner's ISCC
; is 6.7.1) with their own headers; Turkmen has no Inno translation and is
; written for this project from Default.isl. Licence:
; licenses/inno-setup-isl-LICENSE.txt.
Name: "english"; MessagesFile: "compiler:Default.isl"
Name: "persian"; MessagesFile: "languages\Farsi.isl"
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "chinesesimplified"; MessagesFile: "languages\ChineseSimplified.isl"
Name: "turkmen"; MessagesFile: "languages\Turkmen.isl"

[CustomMessages]
; The project's own installer strings, in all five app languages.
english.VCRedistStatus=Installing the Microsoft Visual C++ runtime...
persian.VCRedistStatus=در حال نصب Microsoft Visual C++ Runtime...
russian.VCRedistStatus=Установка среды выполнения Microsoft Visual C++...
chinesesimplified.VCRedistStatus=正在安装 Microsoft Visual C++ 运行库...
turkmen.VCRedistStatus=Microsoft Visual C++ runtime gurnalýar...
english.CleanupStatus=Restoring network settings and removing the AETHONE network driver...
persian.CleanupStatus=در حال بازگردانی تنظیمات شبکه و حذف درایور شبکه AETHONE...
russian.CleanupStatus=Восстановление сетевых настроек и удаление сетевого драйвера AETHONE...
chinesesimplified.CleanupStatus=正在恢复网络设置并移除 AETHONE 网络驱动程序...
turkmen.CleanupStatus=Tor sazlamalary dikeldilýär we AETHONE tor drýweri aýrylýar...
english.DesktopShortcutGroup=Shortcuts:
persian.DesktopShortcutGroup=میان‌برها:
russian.DesktopShortcutGroup=Ярлыки:
chinesesimplified.DesktopShortcutGroup=快捷方式：
turkmen.DesktopShortcutGroup=Gysga ýollar:
english.DesktopShortcut=Create a &desktop shortcut for AETHONE
persian.DesktopShortcut=ایجاد میان‌بر AETHONE روی &دسکتاپ
russian.DesktopShortcut=Создать &ярлык AETHONE на рабочем столе
chinesesimplified.DesktopShortcut=创建 AETHONE 桌面快捷方式(&D)
turkmen.DesktopShortcut=AETHONE üçin &iş stolunda gysga ýol döret
english.LaunchAethone=Launch AETHONE now
persian.LaunchAethone=اجرای AETHONE
russian.LaunchAethone=Запустить AETHONE
chinesesimplified.LaunchAethone=立即启动 AETHONE
turkmen.LaunchAethone=AETHONE-ni häzir işlet
english.UninstallAethone=Uninstall AETHONE
persian.UninstallAethone=حذف AETHONE
russian.UninstallAethone=Удалить AETHONE
chinesesimplified.UninstallAethone=卸载 AETHONE
turkmen.UninstallAethone=AETHONE-ni aýyr

[Tasks]
Name: "desktopicon"; Description: "{cm:DesktopShortcut}"; GroupDescription: "{cm:DesktopShortcutGroup}"

[InstallDelete]
; Telegram Proxy sidecar (PyInstaller ONEDIR): an upgrade replaces the whole
; tgproxy\ folder, so no stale _internal\ module from an older Python /
; wheel set can be picked up next to the new aethone-tgproxy.exe. It is
; recreated from the bundle by [Files] below (recursesubdirs). It holds no
; user data: its config, secret and logs live under the app's filesDir.
Type: filesandordirs; Name: "{app}\tgproxy"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
#if RedistFile != ""
Source: "{#RedistFile}"; DestDir: "{tmp}"; DestName: "{#RedistName}"; Flags: deleteafterinstall; Check: VCRedistNeeded
#endif

[Icons]
Name: "{group}\AETHONE"; Filename: "{app}\aethone.exe"; WorkingDir: "{app}"
Name: "{group}\{cm:UninstallAethone}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\AETHONE"; Filename: "{app}\aethone.exe"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
#if RedistFile != ""
Filename: "{tmp}\{#RedistName}"; Parameters: "/install /quiet /norestart"; StatusMsg: "{cm:VCRedistStatus}"; Flags: waituntilterminated; Check: VCRedistNeeded
#endif
; Round 32 — the owner's real install ended with "Unable to execute file
; ... CreateProcess failed; code 740. The requested operation requires
; elevation". A postinstall entry runs as the ORIGINAL (non-elevated) user
; by default, and a plain CreateProcess can never start a
; requireAdministrator exe from a non-elevated token (ERROR_ELEVATION_
; REQUIRED = 740). `shellexec` launches it through ShellExecuteEx, which
; honours the manifest and shows the UAC consent, still as the original
; user (not the installing admin account, so HKCU and the tray land in the
; right profile).
Filename: "{app}\aethone.exe"; Description: "{cm:LaunchAethone}"; WorkingDir: "{app}"; Flags: shellexec nowait postinstall skipifsilent

[UninstallRun]
; The uninstaller is elevated (PrivilegesRequired=admin), so CreateProcess
; would already work here; `shellexec` keeps it correct even if that ever
; changes (ShellExecuteEx elevates a requireAdministrator target instead of
; failing with 740). runhidden + waituntilterminated work with shellexec.
Filename: "{app}\aethone.exe"; Parameters: "--cleanup"; WorkingDir: "{app}"; Flags: shellexec runhidden waituntilterminated; RunOnceId: "AethoneCleanup"

[Code]
// The system-wide VC++ 2015-2022 x64 runtime is registered here by every
// vc_redist.x64 since 2015. The app-local CRT already covers aethone.exe;
// this keeps anything that resolves the runtime system-wide covered too.
function VCRedistNeeded: Boolean;
var
  Installed: Cardinal;
begin
  Result := True;
  if RegQueryDWordValue(HKLM64, 'SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\{#RuntimesKey}', 'Installed', Installed) then
    Result := Installed <> 1;
end;

// Round 32 — the uninstall progress label names the cleanup step in the
// user's setup language while `aethone.exe --cleanup` runs ([UninstallRun]
// has no StatusMsg). No Exec/CreateProcess of aethone.exe lives in [Code].
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usUninstall then
    UninstallProgressForm.StatusLabel.Caption := CustomMessage('CleanupStatus');
end;
