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
;   iscc /DAppVersion=1.0.4 /DAppBuild=5 /DSourceDir=<bundle>
;        /DRedistFile=<vc_redist.x64.exe> /DOutputDir=<dist> aethone.iss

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
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
; Windows 10 1809+ (the runner's manifest targets Windows 10/11).
MinVersion=10.0.17763
OutputDir={#OutputDir}
OutputBaseFilename=aethone-{#AppVersion}-windows-x64-setup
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

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
#if RedistFile != ""
Source: "{#RedistFile}"; DestDir: "{tmp}"; DestName: "vc_redist.x64.exe"; Flags: deleteafterinstall; Check: VCRedistNeeded
#endif

[Icons]
Name: "{group}\AETHONE"; Filename: "{app}\aethone.exe"; WorkingDir: "{app}"
Name: "{group}\{cm:UninstallProgram,AETHONE}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\AETHONE"; Filename: "{app}\aethone.exe"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
#if RedistFile != ""
Filename: "{tmp}\vc_redist.x64.exe"; Parameters: "/install /quiet /norestart"; StatusMsg: "Installing the Microsoft Visual C++ runtime..."; Flags: waituntilterminated; Check: VCRedistNeeded
#endif
Filename: "{app}\aethone.exe"; Description: "{cm:LaunchProgram,AETHONE}"; Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "{app}\aethone.exe"; Parameters: "--cleanup"; Flags: runhidden waituntilterminated; RunOnceId: "AethoneCleanup"

[Code]
// The system-wide VC++ 2015-2022 x64 runtime is registered here by every
// vc_redist.x64 since 2015. The app-local CRT already covers aethone.exe;
// this keeps anything that resolves the runtime system-wide covered too.
function VCRedistNeeded: Boolean;
var
  Installed: Cardinal;
begin
  Result := True;
  if RegQueryDWordValue(HKLM64, 'SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\x64', 'Installed', Installed) then
    Result := Installed <> 1;
end;
