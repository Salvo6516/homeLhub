; Installer per utente (nessun permesso di amministratore). Reinstallare aggiorna l'app.
; Prima: python windows\installer\runtime.py build\python-win (il Python dell'agent)
; Uso: iscc /DAppVersion=1.0.N windows\installer\homelhub.iss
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

[Languages]
Name: "it"; MessagesFile: "compiler:Languages\Italian.isl"

[Tasks]
Name: "desktop"; Description: "{cm:CreateDesktopIcon}"; Flags: unchecked

[InstallDelete]
Type: filesandordirs; Name: "{app}\data"
Type: filesandordirs; Name: "{app}\agent"
Type: filesandordirs; Name: "{app}\python"

[UninstallDelete]
; I file .pyc creati da Python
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
// L'agent resta acceso a finestra chiusa e terrebbe occupati i file da aggiornare. Riparte alla fine, da [Run].
function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Code: Integer;
begin
  Result := '';
  if FileExists(ExpandConstant('{app}\python\pythonw.exe')) then
    if not Exec(ExpandConstant('{app}\python\pythonw.exe'), '-X utf8 -m homelhub_agent service halt',
        ExpandConstant('{app}\agent'), SW_HIDE, ewWaitUntilTerminated, Code) or (Code <> 0) then
      Result := 'Non riesco a fermare la condivisione. Spegnila da "Questo dispositivo" e riprova.';
end;
