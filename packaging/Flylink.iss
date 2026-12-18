[Setup]
AppId={{474CCD4C-44B6-44BE-88EA-2A75150EA87E}
AppName=Flylink Studio
AppVersion=1.0.0
DefaultDirName={localappdata}\Programs\Flylink Studio
DefaultGroupName=Flylink Studio
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
WizardStyle=modern
Compression=lzma2/fast
SolidCompression=yes
OutputDir=..\dist\Studio
OutputBaseFilename=Flylink-Setup
SetupIconFile=..\studio\FlylinkStudio\Assets\flylink.ico
UninstallDisplayIcon={app}\FlylinkStudio.exe
CloseApplications=yes
CloseApplicationsFilter=FlylinkStudio.exe,adb.exe,*.dll
RestartApplications=no

[Files]
Source: "..\out\studio\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion; Excludes: "*.pdb"
[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; Flags: unchecked
[Icons]
Name: "{autoprograms}\Flylink Studio"; Filename: "{app}\FlylinkStudio.exe"
Name: "{autodesktop}\Flylink Studio"; Filename: "{app}\FlylinkStudio.exe"; Tasks: desktopicon
[Run]
Filename: "{app}\FlylinkStudio.exe"; Description: "Launch Flylink Studio"; Flags: nowait postinstall skipifsilent
