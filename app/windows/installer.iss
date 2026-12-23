; The Windows installer: DestinovaSetup.exe. Built by GitHub Actions (see .github/workflows/build.yml) after
; `flutter build windows`. Installs for the current user only, so it never asks for admin rights.
#ifndef AppVersion
  #define AppVersion "0.1.0"
#endif
; /DTestApp makes the test app: a separate app ("Destinova Test") that installs next to the normal one.
; The address the website opens invite and friend links with (destinova://invite/CODE), see
; runner/links_windows.h.
#ifdef TestApp
  #define Scheme "destinova-test"
#else
  #define Scheme "destinova"
#endif
#ifdef TestApp
  #define Name "Destinova Test"
  #define Id "{{B2E7C41D-5A93-4F08-8C6E-71D9A3F0E2B5}"
#else
  #define Name "Destinova"
  #define Id "{{6F3A9C2E-8D41-4B7A-9E15-3C0D2B7F4A61}"
#endif

[Setup]
AppId={#Id}
AppName={#Name}
AppVersion={#AppVersion}
AppVerName={#Name} {#AppVersion}
AppPublisher=Destinova
DefaultDirName={localappdata}\Programs\{#Name}
DefaultGroupName={#Name}
DisableProgramGroupPage=yes
DisableDirPage=yes
PrivilegesRequired=lowest
OutputDir=..\build\installer
OutputBaseFilename=DestinovaSetup
SetupIconFile=runner\resources\app_icon.ico
UninstallDisplayIcon={app}\destinova.exe
UninstallDisplayName={#Name}
#ifdef TestApp
Compression=lzma2/fast
#else
Compression=lzma2
#endif
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
; An update starts this while the old copy is closing: force closes a copy that doesn't answer (it would otherwise keep
; files in use, and a silent install stops without a word).
CloseApplications=force
; Tells Windows icons changed, so a new logo shows instead of the one Windows kept from before.
ChangesAssociations=yes

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Shortcuts:"

[InstallDelete]
; A test app's trial WebRTC libraries (runner/webrtc_library.h) come only with the build that has them.
Type: filesandordirs; Name: "{app}\webrtc-trial"
Type: filesandordirs; Name: "{app}\webrtc-trial-*"
Type: files; Name: "{app}\webrtc-usual-test.txt"
; The FFmpeg DLL the small build (native/ffmpeg) does without; a build that still has it puts it back.
Type: files; Name: "{app}\swresample-*.dll"
; Leftovers of the build that older installers brought along.
Type: files; Name: "{app}\rnnoise.lib"
Type: files; Name: "{app}\glass_pane.lib"
Type: files; Name: "{app}\destinova.lib"
Type: files; Name: "{app}\destinova.exp"
; LiveKit's data-stream library, which the app no longer has (packages/livekit_ffi).
Type: files; Name: "{app}\livekit_ffi.dll"

[Files]
; Without the linker's own files (.lib, .exp): they're already in destinova.exe, and nothing reads them on a PC.
Source: "..\build\windows\x64\runner\Release\*"; Excludes: "*.lib,*.exp"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
; The logo on its own, for the shortcuts: a file Windows hasn't seen yet, so it reads the current logo.
Source: "runner\resources\app_icon.ico"; DestDir: "{app}"; DestName: "destinova.ico"; Flags: ignoreversion

[Registry]
; destinova:// links open the app (the website's invite and friend pages offer them, like Discord's).
Root: HKCU; Subkey: "Software\Classes\{#Scheme}"; ValueType: string; ValueName: ""; ValueData: "URL:{#Name}"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\{#Scheme}"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKCU; Subkey: "Software\Classes\{#Scheme}\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: """{app}\destinova.exe"",0"
Root: HKCU; Subkey: "Software\Classes\{#Scheme}\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\destinova.exe"" ""%1"""
; "Open when Windows starts" (Settings, lib/start_with_windows_io.dart) is set by the app, off until turned on: this
; only removes it on uninstall (type none writes no value).
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: none; ValueName: "{#Name}"; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run"; ValueType: none; ValueName: "{#Name}"; Flags: uninsdeletevalue

[Icons]
Name: "{group}\{#Name}"; Filename: "{app}\destinova.exe"; IconFilename: "{app}\destinova.ico"
; Only on a normal (shown) install: auto-updates run silently and would put the shortcut back each time, even after
; the user deleted it.
Name: "{userdesktop}\{#Name}"; Filename: "{app}\destinova.exe"; IconFilename: "{app}\destinova.ico"; Tasks: desktopicon; Check: not WizardSilent

[Run]
; Refreshes Windows' saved icons (the taskbar and Start keep showing an old logo otherwise).
Filename: "{sys}\ie4uinit.exe"; Parameters: "-show"; Flags: runhidden skipifdoesntexist
Filename: "{app}\destinova.exe"; Description: "Open {#Name}"; Flags: nowait postinstall skipifsilent
; The new app waits for this silent setup to finish before activating its acrylic window.
; Keep nowait so setup can exit while the app waits.
Filename: "{app}\destinova.exe"; Parameters: "--updated={code:SetupProcessId}"; Flags: nowait; Check: WizardSilent

[Code]
function CurrentSetupPid: Cardinal;
  external 'GetCurrentProcessId@kernel32.dll stdcall';

function SetupProcessId(Param: String): String;
begin
  Result := IntToStr(CurrentSetupPid());
end;

#ifdef TestApp
// A slot such as "trial" can hold a different library after an update.
// Keep an opt-in only when its release name and build commit still match.
var
  TrialNameFile: String;
  PreviousTrial: AnsiString;

procedure CurStepChanged(CurStep: TSetupStep);
var
  ChoiceFile, Slot: String;
  Choice, NewTrial: AnsiString;
  I: Integer;
begin
  ChoiceFile := ExpandConstant('{app}\webrtc-library.txt');
  if CurStep = ssInstall then
  begin
    if not LoadStringFromFile(ChoiceFile, Choice) then Exit;
    Slot := Trim(String(Choice));
    if Pos('trial', Slot) <> 1 then Exit;
    TrialNameFile := ExpandConstant('{app}\webrtc-trial\name.txt');
    if Slot <> 'trial' then
    begin
      TrialNameFile := '';
      for I := 2 to 9 do
        if Slot = 'trial-' + IntToStr(I) then
          TrialNameFile := ExpandConstant('{app}\webrtc-') + Slot + '\name.txt';
    end;
    if (TrialNameFile = '') or not LoadStringFromFile(TrialNameFile, PreviousTrial) then
      DeleteFile(ChoiceFile);
  end
  else if (CurStep = ssPostInstall) and (TrialNameFile <> '') then
  begin
    if not LoadStringFromFile(TrialNameFile, NewTrial) or (PreviousTrial <> NewTrial) then
      DeleteFile(ChoiceFile);
  end;
end;
#endif
