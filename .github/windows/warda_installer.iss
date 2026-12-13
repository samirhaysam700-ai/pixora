; Inno Setup Script for warda editor Windows Desktop (.exe)
#ifndef AppVersion
  #define AppVersion "2.41.0"
#endif

[Setup]
AppId={{8D6E3B7B-6D2C-4E19-9F1A-7C93A9E2D410}
AppName=warda editor
AppVersion={#AppVersion}
AppVerName=warda editor v{#AppVersion}
AppPublisher=warda editor
AppPublisherURL=https://github.com/samirhaysam700-ai/pixora
DefaultDirName={autopf}\warda editor
DefaultGroupName=warda editor
DisableProgramGroupPage=yes
OutputDir=..\..\dist
OutputBaseFilename=warda-editor-setup-v{#AppVersion}
SetupIconFile=..\..\assets\images\warda_icon.ico
UninstallDisplayIcon={app}\warda_editor.exe
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "..\..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\warda editor"; Filename: "{app}\warda_editor.exe"
Name: "{autodesktop}\warda editor"; Filename: "{app}\warda_editor.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\warda_editor.exe"; Description: "{cm:LaunchProgram,warda editor}"; Flags: nowait postinstall skipifsilent
