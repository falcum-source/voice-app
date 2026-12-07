; The Windows installer: DestinovaSetup.exe. Built by GitHub Actions (see .github/workflows/build.yml) after
; `flutter build windows`. Installs for the current user only, so it never asks for admin rights.
#ifndef AppVersion
  #define AppVersion "0.1.0"
#endif

[Setup]
AppId={{6F3A9C2E-8D41-4B7A-9E15-3C0D2B7F4A61}
AppName=Destinova
AppVersion={#AppVersion}
AppVerName=Destinova {#AppVersion}
AppPublisher=Destinova
DefaultDirName={localappdata}\Programs\Destinova
DefaultGroupName=Destinova
DisableProgramGroupPage=yes
DisableDirPage=yes
PrivilegesRequired=lowest
OutputDir=..\build\installer
OutputBaseFilename=DestinovaSetup
SetupIconFile=runner\resources\app_icon.ico
UninstallDisplayIcon={app}\destinova.exe
UninstallDisplayName=Destinova
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
CloseApplications=yes
; Tells Windows icons changed, so a new logo shows instead of the one Windows kept from before.
ChangesAssociations=yes

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Shortcuts:"

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
; The logo on its own, for the shortcuts: a file Windows hasn't seen yet, so it reads the current logo.
Source: "runner\resources\app_icon.ico"; DestDir: "{app}"; DestName: "destinova.ico"; Flags: ignoreversion

[Icons]
Name: "{group}\Destinova"; Filename: "{app}\destinova.exe"; IconFilename: "{app}\destinova.ico"
Name: "{userdesktop}\Destinova"; Filename: "{app}\destinova.exe"; IconFilename: "{app}\destinova.ico"; Tasks: desktopicon

[Run]
; Refreshes Windows' saved icons (the taskbar and Start keep showing an old logo otherwise).
Filename: "{sys}\ie4uinit.exe"; Parameters: "-show"; Flags: runhidden skipifdoesntexist
Filename: "{app}\destinova.exe"; Description: "Open Destinova"; Flags: nowait postinstall skipifsilent
; Auto-updates run this installer silently: reopen the app straight away.
Filename: "{app}\destinova.exe"; Flags: nowait; Check: WizardSilent
