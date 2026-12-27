; -- DiscordStorage Kurulum Betiği / Setup Script --
; Modern Windows uygulamaları için yapılandırılmıştır. / Optimized for modern Windows applications.

; === Temel Bilgiler / Basic Info ===
#define AppName "DiscordStorage"
#ifndef AppVersion
  #define FileHandle
  #define FileLine
  #define TempLine
  #define AppVersion ""
  #if FileHandle = FileOpen(AddBackslash(SourcePath) + "..\pubspec.yaml")
    #for {FileLine = ""; !FileEof(FileHandle); FileLine = FileRead(FileHandle)} \
      Pos("version:", Trim(FileLine)) == 1 ? ( \
        TempLine = Trim(Copy(Trim(FileLine), 9)), \
        Pos("+", TempLine) > 0 ? (AppVersion = Copy(TempLine, 1, Pos("+", TempLine) - 1)) : (AppVersion = TempLine) \
      ) : 0
    #expr FileClose(FileHandle)
  #endif
  #if AppVersion == ""
    #define AppVersion "0.6.1-beta"
  #endif
#endif
#define AppPublisher "Kerem Kuyucu"
#define AppURL "https://github.com/KeremKuyucu/DiscordStorage"
#define AppExeName "discordstorage.exe"
; Eski sürümler logo.ico adını kullanırdı; Windows o yoldaki simgeyi önbellekten gösterebilir.
#define IconName "DiscordStorage.ico"
; local_notifier'ın kullandığı kimlik. Kısayolda da olunca kendi kısayolunu ayrıca oluşturmaz.
#define AppUserModel "DiscordStorage"

; === Derleme Ayarları / Build Configuration ===
#ifndef ProjectRoot
  #define ProjectRoot AddBackslash(SourcePath) + ".."
#endif
#ifndef OutputDir
  #define OutputDir ProjectRoot + "\installers"
#endif
; Inno Setup'ın kendi SourcePath değişkeni bu betiğin klasörüdür; o ad kullanılmaz.
#ifndef BuildDir
  #define BuildDir ProjectRoot + "\build\windows\x64\runner\Release"
#endif
#if !FileExists(BuildDir + "\" + AppExeName)
  #error discordstorage.exe not found. Run "flutter build windows --release" first.
#endif
#ifndef LogoFile
  #define LogoFile ProjectRoot + "\assets\logo.ico"
#endif

[Setup]
AppId={{C6D2D8F6-9634-4A82-A558-75F7A43C21E3}}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher={#AppPublisher}
AppPublisherURL={#AppURL}
AppSupportURL={#AppURL}
AppUpdatesURL={#AppURL}

DefaultDirName={userappdata}\{#AppName}
DisableProgramGroupPage=yes

OutputDir={#OutputDir}
OutputBaseFilename={#AppName}_{#AppVersion}_Installer

Compression=lzma2
SolidCompression=yes

WizardStyle=modern
SetupIconFile={#LogoFile}
WizardImageFile=installer\banner.bmp
WizardSmallImageFile=installer\logo.bmp
UninstallDisplayIcon={app}\{#AppExeName}
; Kurulum bitince Windows'a simgeleri yeniletir.
ChangesAssociations=yes
PrivilegesRequired=lowest

[Languages]
Name: "turkish"; MessagesFile: "compiler:Languages\Turkish.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[InstallDelete]
; 0.6.0-beta ve öncesinin simgesi ve kısayol klasörü
Type: files; Name: "{app}\logo.ico"
Type: files; Name: "{userprograms}\{#AppName}\{#AppName}.lnk"
Type: files; Name: "{userprograms}\{#AppName}\{cm:UninstallProgram,{#AppName}}.lnk"
Type: dirifempty; Name: "{userprograms}\{#AppName}"

[Files]
Source: "{#BuildDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#LogoFile}"; DestDir: "{app}"; DestName: "{#IconName}"; Flags: ignoreversion

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "Ek Kısayollar / Additional Shortcuts:"
Name: "quicklaunchicon"; Description: "{cm:CreateQuickLaunchIcon}"; GroupDescription: "Ek Kısayollar / Additional Shortcuts:"

[Icons]
Name: "{userprograms}\{#AppName}"; Filename: "{app}\{#AppExeName}"; IconFilename: "{app}\{#IconName}"; WorkingDir: "{app}"; AppUserModelID: "{#AppUserModel}"
Name: "{userdesktop}\{#AppName}"; Filename: "{app}\{#AppExeName}"; IconFilename: "{app}\{#IconName}"; WorkingDir: "{app}"; AppUserModelID: "{#AppUserModel}"; Tasks: desktopicon
Name: "{userappdata}\Microsoft\Internet Explorer\Quick Launch\{#AppName}"; Filename: "{app}\{#AppExeName}"; IconFilename: "{app}\{#IconName}"; WorkingDir: "{app}"; AppUserModelID: "{#AppUserModel}"; Tasks: quicklaunchicon

[Run]
Filename: "{app}\{#AppExeName}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent

[Registry]
Root: HKCU; Subkey: "Software\Classes\discordstorage"; ValueType: string; ValueName: ""; ValueData: "URL:DiscordStorage Protocol"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\discordstorage"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\discordstorage\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: "{app}\{#AppExeName},0"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\discordstorage\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#AppExeName}"" ""%1"""; Flags: uninsdeletekey

[UninstallDelete]
; Kullanıcı ayarlarını veya log dosyalarını kaldır / Delete user settings or logs
Type: filesandordirs; Name: "{userappdata}\{#AppName}\UserSettings"
Type: filesandordirs; Name: "{app}\logs"
Type: filesandordirs; Name: "{userappdata}\{#AppName}\logs"
