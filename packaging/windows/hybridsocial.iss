; Inno Setup script; run by package.ps1, which gives Version.
[Setup]
; Never change it: it is how an update finds the installed version.
AppId={{6B0B3C0E-7C1F-4E0B-9B53-2C8E5E0F4A71}
AppName=HybridSocial
AppVersion={#Version}
AppPublisher=qfiber and SalehGNUTUX
AppPublisherURL=https://qfiber.github.io/hybridsocial-app/
AppSupportURL=https://github.com/qfiber/hybridsocial-app/issues
LicenseFile=..\..\LICENSE
; For this user only, so no administrator is needed.
PrivilegesRequired=lowest
DefaultDirName={autopf}\HybridSocial
DisableProgramGroupPage=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
SetupIconFile=..\..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\hybridsocial.exe
OutputDir=..\..\build\dist
OutputBaseFilename=HybridSocial-{#Version}-windows-x64-setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
; Not in every version of Inno Setup.
#if FileExists(AddBackslash(CompilerPath) + "Languages\Arabic.isl")
Name: "ar"; MessagesFile: "compiler:Languages\Arabic.isl"
#endif

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; Flags: unchecked

[InstallDelete]
; Files a newer version no longer has.
Type: filesandordirs; Name: "{app}\data"

[Files]
Source: "..\..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs

[Icons]
Name: "{autoprograms}\HybridSocial"; Filename: "{app}\hybridsocial.exe"; AppUserModelID: "com.qfiber.hybridsocial"
Name: "{autodesktop}\HybridSocial"; Filename: "{app}\hybridsocial.exe"; Tasks: desktopicon

[Registry]
; Written by the app when signing in (lib/core/desktop_sign_in.dart).
Root: HKCU; Subkey: "Software\Classes\com.qfiber.hybridsocial"; Flags: dontcreatekey uninsdeletekey

[Run]
Filename: "{app}\hybridsocial.exe"; Description: "{cm:LaunchProgram,HybridSocial}"; Flags: nowait postinstall skipifsilent
; After an update from inside the app (lib/core/updates.dart), which installs quietly.
Filename: "{app}\hybridsocial.exe"; Flags: nowait skipifnotsilent
