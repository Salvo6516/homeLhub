; Installer per utente (nessun permesso di amministratore). Reinstallare aggiorna l'app.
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

[Files]
Source: "..\..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion

[Icons]
Name: "{autoprograms}\HomeLhub"; Filename: "{app}\homelhub.exe"
Name: "{autodesktop}\HomeLhub"; Filename: "{app}\homelhub.exe"; Tasks: desktop

[Run]
Filename: "{app}\homelhub.exe"; Description: "{cm:LaunchProgram,HomeLhub}"; Flags: nowait postinstall skipifsilent
