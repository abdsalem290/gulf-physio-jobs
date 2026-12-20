; Inno Setup script: NetPulse Optimizer installer for Windows 10/11 (x64).
; Build: iscc /DAppVersion=1.0.0 /DSourceDir=..\..\build\windows\x64\runner\Release netpulse.iss

#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif

[Setup]
AppId={{6E2B3E8A-6F0C-4C55-9C64-0A7E5B1D2F31}
AppName=NetPulse Optimizer
AppVersion={#AppVersion}
AppPublisher=NetPulse
DefaultDirName={autopf}\NetPulse Optimizer
DefaultGroupName=NetPulse Optimizer
UninstallDisplayIcon={app}\NetPulse.exe
OutputBaseFilename=NetPulse-Setup-{#AppVersion}-x64
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
; Windows 10 1809 (build 17763) or newer, including all Windows 11 builds
MinVersion=10.0.17763
; Per-user or per-machine install, user's choice; the app itself runs unelevated
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
CloseApplications=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"
Name: "arabic"; MessagesFile: "compiler:Languages\Arabic.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\NetPulse Optimizer"; Filename: "{app}\NetPulse.exe"
Name: "{group}\Uninstall NetPulse Optimizer"; Filename: "{uninstallexe}"
Name: "{autodesktop}\NetPulse Optimizer"; Filename: "{app}\NetPulse.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\NetPulse.exe"; Description: "{cm:LaunchProgram,NetPulse Optimizer}"; Flags: nowait postinstall skipifsilent
