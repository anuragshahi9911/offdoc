; Inno Setup script for OffDoc on Windows (a plain .exe installer for website downloads).
; Built by .github/workflows/windows.yml:  iscc /DAppVersion=1.0.0 /DSourceDir=<Release folder> offdoc.iss
; It registers OffDoc in "Open with" for PDF, Word, Excel, PowerPoint, CSV, text and images without
; taking over anyone's defaults, and adds a Windows Firewall rule that blocks OffDoc from the network.
#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif

[Setup]
AppId={{6B0F1D2C-0FFD-4C0C-9A51-0FFD0C0FFD0C}
AppName=OffDoc
AppVersion={#AppVersion}
AppPublisher=Slothtech Solutions
AppPublisherURL=https://www.slothtechsolutions.com/offdoc/
DefaultDirName={autopf}\OffDoc
DefaultGroupName=OffDoc
DisableProgramGroupPage=yes
OutputBaseFilename=OffDoc-Setup-{#AppVersion}
OutputDir=..\..\build\windows\installer
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\OffDoc.exe
Compression=lzma2/max
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
; Admin: Program Files and the firewall rule.
PrivilegesRequired=admin
ChangesAssociations=yes
WizardStyle=modern

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\OffDoc"; Filename: "{app}\OffDoc.exe"
Name: "{autodesktop}\OffDoc"; Filename: "{app}\OffDoc.exe"; Tasks: desktopicon

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; Flags: unchecked

[Registry]
; The app itself and the types it opens ("Open with OffDoc").
Root: HKLM; Subkey: "Software\Classes\Applications\OffDoc.exe"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "OffDoc"; Flags: uninsdeletekey
Root: HKLM; Subkey: "Software\Classes\Applications\OffDoc.exe\shell\open\command"; ValueType: string; ValueData: """{app}\OffDoc.exe"" ""%1"""
Root: HKLM; Subkey: "Software\Classes\Applications\OffDoc.exe\DefaultIcon"; ValueType: string; ValueData: "{app}\OffDoc.exe,0"
Root: HKLM; Subkey: "Software\Classes\OffDoc.Document"; ValueType: string; ValueData: "OffDoc document"; Flags: uninsdeletekey
Root: HKLM; Subkey: "Software\Classes\OffDoc.Document\DefaultIcon"; ValueType: string; ValueData: "{app}\OffDoc.exe,0"
Root: HKLM; Subkey: "Software\Classes\OffDoc.Document\shell\open\command"; ValueType: string; ValueData: """{app}\OffDoc.exe"" ""%1"""
Root: HKLM; Subkey: "Software\Classes\Applications\OffDoc.exe\SupportedTypes"; ValueType: string; ValueName: ".pdf"; ValueData: ""
Root: HKLM; Subkey: "Software\Classes\.pdf\OpenWithProgids"; ValueType: string; ValueName: "OffDoc.Document"; ValueData: ""; Flags: uninsdeletevalue
Root: HKLM; Subkey: "Software\Classes\Applications\OffDoc.exe\SupportedTypes"; ValueType: string; ValueName: ".docx"; ValueData: ""
Root: HKLM; Subkey: "Software\Classes\.docx\OpenWithProgids"; ValueType: string; ValueName: "OffDoc.Document"; ValueData: ""; Flags: uninsdeletevalue
Root: HKLM; Subkey: "Software\Classes\Applications\OffDoc.exe\SupportedTypes"; ValueType: string; ValueName: ".xlsx"; ValueData: ""
Root: HKLM; Subkey: "Software\Classes\.xlsx\OpenWithProgids"; ValueType: string; ValueName: "OffDoc.Document"; ValueData: ""; Flags: uninsdeletevalue
Root: HKLM; Subkey: "Software\Classes\Applications\OffDoc.exe\SupportedTypes"; ValueType: string; ValueName: ".pptx"; ValueData: ""
Root: HKLM; Subkey: "Software\Classes\.pptx\OpenWithProgids"; ValueType: string; ValueName: "OffDoc.Document"; ValueData: ""; Flags: uninsdeletevalue
Root: HKLM; Subkey: "Software\Classes\Applications\OffDoc.exe\SupportedTypes"; ValueType: string; ValueName: ".csv"; ValueData: ""
Root: HKLM; Subkey: "Software\Classes\.csv\OpenWithProgids"; ValueType: string; ValueName: "OffDoc.Document"; ValueData: ""; Flags: uninsdeletevalue
Root: HKLM; Subkey: "Software\Classes\Applications\OffDoc.exe\SupportedTypes"; ValueType: string; ValueName: ".txt"; ValueData: ""
Root: HKLM; Subkey: "Software\Classes\.txt\OpenWithProgids"; ValueType: string; ValueName: "OffDoc.Document"; ValueData: ""; Flags: uninsdeletevalue
Root: HKLM; Subkey: "Software\Classes\Applications\OffDoc.exe\SupportedTypes"; ValueType: string; ValueName: ".jpg"; ValueData: ""
Root: HKLM; Subkey: "Software\Classes\.jpg\OpenWithProgids"; ValueType: string; ValueName: "OffDoc.Document"; ValueData: ""; Flags: uninsdeletevalue
Root: HKLM; Subkey: "Software\Classes\Applications\OffDoc.exe\SupportedTypes"; ValueType: string; ValueName: ".jpeg"; ValueData: ""
Root: HKLM; Subkey: "Software\Classes\.jpeg\OpenWithProgids"; ValueType: string; ValueName: "OffDoc.Document"; ValueData: ""; Flags: uninsdeletevalue
Root: HKLM; Subkey: "Software\Classes\Applications\OffDoc.exe\SupportedTypes"; ValueType: string; ValueName: ".png"; ValueData: ""
Root: HKLM; Subkey: "Software\Classes\.png\OpenWithProgids"; ValueType: string; ValueName: "OffDoc.Document"; ValueData: ""; Flags: uninsdeletevalue
Root: HKLM; Subkey: "Software\Classes\Applications\OffDoc.exe\SupportedTypes"; ValueType: string; ValueName: ".heic"; ValueData: ""
Root: HKLM; Subkey: "Software\Classes\.heic\OpenWithProgids"; ValueType: string; ValueName: "OffDoc.Document"; ValueData: ""; Flags: uninsdeletevalue
Root: HKLM; Subkey: "Software\Classes\Applications\OffDoc.exe\SupportedTypes"; ValueType: string; ValueName: ".webp"; ValueData: ""
Root: HKLM; Subkey: "Software\Classes\.webp\OpenWithProgids"; ValueType: string; ValueName: "OffDoc.Document"; ValueData: ""; Flags: uninsdeletevalue
Root: HKLM; Subkey: "Software\Classes\Applications\OffDoc.exe\SupportedTypes"; ValueType: string; ValueName: ".gif"; ValueData: ""
Root: HKLM; Subkey: "Software\Classes\.gif\OpenWithProgids"; ValueType: string; ValueName: "OffDoc.Document"; ValueData: ""; Flags: uninsdeletevalue
Root: HKLM; Subkey: "Software\Classes\Applications\OffDoc.exe\SupportedTypes"; ValueType: string; ValueName: ".bmp"; ValueData: ""
Root: HKLM; Subkey: "Software\Classes\.bmp\OpenWithProgids"; ValueType: string; ValueName: "OffDoc.Document"; ValueData: ""; Flags: uninsdeletevalue
Root: HKLM; Subkey: "Software\Classes\Applications\OffDoc.exe\SupportedTypes"; ValueType: string; ValueName: ".tif"; ValueData: ""
Root: HKLM; Subkey: "Software\Classes\.tif\OpenWithProgids"; ValueType: string; ValueName: "OffDoc.Document"; ValueData: ""; Flags: uninsdeletevalue
Root: HKLM; Subkey: "Software\Classes\Applications\OffDoc.exe\SupportedTypes"; ValueType: string; ValueName: ".tiff"; ValueData: ""
Root: HKLM; Subkey: "Software\Classes\.tiff\OpenWithProgids"; ValueType: string; ValueName: "OffDoc.Document"; ValueData: ""; Flags: uninsdeletevalue

[Run]
; OffDoc never uses the network; this makes Windows enforce it.
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall add rule name=""OffDoc (no network)"" dir=out action=block program=""{app}\OffDoc.exe"" enable=yes"; Flags: runhidden
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall add rule name=""OffDoc (no network)"" dir=in action=block program=""{app}\OffDoc.exe"" enable=yes"; Flags: runhidden
Filename: "{app}\OffDoc.exe"; Description: "Open OffDoc"; Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=""OffDoc (no network)"""; Flags: runhidden; RunOnceId: "OffDocFirewall"
