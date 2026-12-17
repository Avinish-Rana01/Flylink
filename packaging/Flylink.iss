[Setup]
AppName=Flylink
AppId=dev.flylink.desktop
AppVersion=1.0.0
DefaultDirName={localappdata}\Programs\Flylink
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\dist
OutputBaseFilename=Flylink-Setup
Compression=lzma2
SolidCompression=yes
UninstallDisplayIcon={app}\flylink.exe
[Files]
Source: "..\app\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs
[Icons]
Name: "{userprograms}\Flylink"; Filename: "{app}\flylink.exe"
[Run]
Filename: "{app}\flylink.exe"; Description: "Launch Flylink"; Flags: nowait postinstall skipifsilent
