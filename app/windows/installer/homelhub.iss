; Installer for the user (no administrator permission). Installing again updates the app.
; First: python windows\installer\runtime.py build\python-win (the Python of the agent)
; Usage: iscc /DAppVersion=1.0.N windows\installer\homelhub.iss
#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif

[Setup]
AppId={{7E0B2B1C-5C0E-4D0B-9E55-6B1F0C7A9D21}
AppName=HomeLhub
AppVersion={#AppVersion}
AppPublisher=HomeLhub
DefaultDirName={autopf}\HomeLhub
DisableProgramGroupPage=yes
DisableDirPage=auto
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
CloseApplications=yes
UninstallDisplayIcon={app}\homelhub.exe
SetupIconFile=..\runner\resources\app_icon.ico
OutputDir=..\..\build\installer
OutputBaseFilename=HomeLhub-Setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ShowLanguageDialog=no

; The first is the one used when the language of Windows is not in the list
[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
Name: "it"; MessagesFile: "compiler:Languages\Italian.isl"

[CustomMessages]
en.CannotStop=Sharing cannot be stopped. Turn it off from "This device" and try again.
it.CannotStop=Non riesco a fermare la condivisione. Spegnila da "Questo dispositivo" e riprova.

[Tasks]
Name: "desktop"; Description: "{cm:CreateDesktopIcon}"; Flags: unchecked

[InstallDelete]
Type: filesandordirs; Name: "{app}\data"
Type: filesandordirs; Name: "{app}\agent"
Type: filesandordirs; Name: "{app}\python"

[UninstallDelete]
; The .pyc files created by Python
Type: filesandordirs; Name: "{app}\agent"
Type: filesandordirs; Name: "{app}\python"

[Files]
Source: "..\..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion
Source: "..\..\build\python-win\*"; DestDir: "{app}\python"; Flags: recursesubdirs ignoreversion

[Icons]
Name: "{autoprograms}\HomeLhub"; Filename: "{app}\homelhub.exe"
Name: "{autodesktop}\HomeLhub"; Filename: "{app}\homelhub.exe"; Tasks: desktop

[Run]
Filename: "{app}\python\pythonw.exe"; Parameters: "-X utf8 -m homelhub_agent service resume"; WorkingDir: "{app}\agent"; Flags: runhidden
Filename: "{app}\homelhub.exe"; Description: "{cm:LaunchProgram,HomeLhub}"; Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "{app}\python\pythonw.exe"; Parameters: "-X utf8 -m homelhub_agent service uninstall"; WorkingDir: "{app}\agent"; Flags: runhidden; RunOnceId: "agent"

[Code]
// The agent stays on with the window closed and would keep the files to update busy. It starts again at the end, from [Run].
function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Code: Integer;
begin
  Result := '';
  if FileExists(ExpandConstant('{app}\python\pythonw.exe')) then
    if not Exec(ExpandConstant('{app}\python\pythonw.exe'), '-X utf8 -m homelhub_agent service halt',
        ExpandConstant('{app}\agent'), SW_HIDE, ewWaitUntilTerminated, Code) or (Code <> 0) then
      Result := CustomMessage('CannotStop');
end;
