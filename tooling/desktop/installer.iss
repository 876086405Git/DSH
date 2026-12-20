; Inno Setup 6 script for DSH Go Windows Desktop one-click installer.
; Built by tooling/build-desktop.ps1 with:
;   ISCC.exe /DAppVersion=... /DStageDir=... /DArtDir=... /DOutputDir=... /DOutputBaseFilename=... installer.iss

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef StageDir
  #error "StageDir must be defined"
#endif
#ifndef ArtDir
  #error "ArtDir must be defined"
#endif
#ifndef OutputDir
  #define OutputDir "..\..\dist"
#endif
#ifndef OutputBaseFilename
  #define OutputBaseFilename "dsh-go-windows-x64-" + AppVersion + "-setup"
#endif

[Setup]
; Fixed GUID so upgrades cleanly replace previous installations in place.
AppId={{B4E73E3A-7F1B-4D4B-9C1E-6D49A7C9D3A1}
AppName=DSH Go
AppVersion={#AppVersion}
AppVerName=DSH Go {#AppVersion}
AppPublisher=DSH Go
AppPublisherURL=https://github.com/ccch1mneyyy/dsh-Go
AppSupportURL=https://github.com/ccch1mneyyy/dsh-Go/issues
AppUpdatesURL=https://github.com/ccch1mneyyy/dsh-Go/releases
DefaultDirName={localappdata}\Programs\DSH Go
DefaultGroupName=DSH Go
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern dynamic
WizardImageFile={#ArtDir}\wizard-banner.bmp,{#ArtDir}\wizard-banner-200.bmp
WizardSmallImageFile={#ArtDir}\wizard-small.bmp,{#ArtDir}\wizard-small-200.bmp
SetupIconFile=..\..\app\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\dsh_go.exe
UninstallDisplayName=DSH Go
OutputDir={#OutputDir}
OutputBaseFilename={#OutputBaseFilename}
CloseApplications=yes
RestartApplications=yes
; Only filter the GUI binary; StopBundledHost shuts down <app>\data\node\node.exe by exact path
; so Restart Manager never flags unrelated node.exe processes.
CloseApplicationsFilter=dsh_go.exe
ShowLanguageDialog=auto
UsePreviousLanguage=yes
UsePreviousAppDir=yes
UsePreviousTasks=yes
MinVersion=10.0.17763

[Languages]
Name: "zh"; MessagesFile: "compiler:Default.isl,ChineseSimplified.isl"
Name: "en"; MessagesFile: "compiler:Default.isl"
Name: "ja"; MessagesFile: "compiler:Languages\Japanese.isl"
Name: "ko"; MessagesFile: "compiler:Languages\Korean.isl"
Name: "ru"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "es"; MessagesFile: "compiler:Languages\Spanish.isl"

[CustomMessages]
zh.TaskDesktopIcon=创建桌面快捷方式
zh.TaskAutoStart=开机自动启动并最小化到托盘
zh.LaunchApp=立即启动 DSH Go
en.TaskDesktopIcon=Create a desktop shortcut
en.TaskAutoStart=Start automatically minimized to system tray
en.LaunchApp=Launch DSH Go now
ja.TaskDesktopIcon=デスクトップにショートカットを作成
ja.TaskAutoStart=Windows 起動時にトレイへ最小化して自動起動
ja.LaunchApp=今すぐ DSH Go を起動
ko.TaskDesktopIcon=바탕 화면에 바로 가기 만들기
ko.TaskAutoStart=Windows 시작 시 트레이로 최소화하여 자동 실행
ko.LaunchApp=지금 DSH Go 실행
ru.TaskDesktopIcon=Создать ярлык на рабочем столе
ru.TaskAutoStart=Запускать автоматически свёрнутым в трей
ru.LaunchApp=Запустить DSH Go сейчас
es.TaskDesktopIcon=Crear un acceso directo en el escritorio
es.TaskAutoStart=Iniciar automáticamente minimizado en la bandeja
es.LaunchApp=Iniciar DSH Go ahora

[Tasks]
Name: "desktopicon"; Description: "{cm:TaskDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"
Name: "autostart"; Description: "{cm:TaskAutoStart}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#StageDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\DSH Go"; Filename: "{app}\dsh_go.exe"
Name: "{autodesktop}\DSH Go"; Filename: "{app}\dsh_go.exe"; Tasks: desktopicon

[Registry]
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: string; ValueName: "DSHGo"; ValueData: """{app}\dsh_go.exe"" --minimized"; Tasks: autostart; Flags: uninsdeletevalue

[Run]
Filename: "{app}\dsh_go.exe"; Description: "{cm:LaunchApp}"; Flags: nowait postinstall skipifsilent
Filename: "{app}\dsh_go.exe"; Flags: nowait skipifnotsilent; Check: WantsSilentRelaunch

[Code]
const
  SYNCHRONIZE = $00100000;

function OpenProcess(dwDesiredAccess: DWORD; bInheritHandle: BOOL; dwProcessId: DWORD): THandle;
  external 'OpenProcess@kernel32.dll stdcall';
function WaitForSingleObject(hHandle: THandle; dwMilliseconds: DWORD): DWORD;
  external 'WaitForSingleObject@kernel32.dll stdcall';
function CloseHandle(hObject: THandle): BOOL;
  external 'CloseHandle@kernel32.dll stdcall';

function WantsSilentRelaunch: Boolean;
begin
  Result := ExpandConstant('{param:relaunch|0}') = '1';
end;

function InitializeSetup: Boolean;
var
  WaitPidStr: String;
  WaitPid: Longint;
  ProcHandle: THandle;
begin
  Result := True;
  WaitPidStr := ExpandConstant('{param:waitpid|0}');
  WaitPid := StrToIntDef(WaitPidStr, 0);
  if WaitPid > 0 then
  begin
    ProcHandle := OpenProcess(SYNCHRONIZE, False, WaitPid);
    if ProcHandle <> 0 then
    begin
      WaitForSingleObject(ProcHandle, 8000);
      CloseHandle(ProcHandle);
    end;
  end;
end;

function QuotePs(const Value: String): String;
begin
  Result := Value;
  StringChangeEx(Result, '''', '''''', True);
  Result := '''' + Result + '''';
end;

procedure StopBundledHost(const AppDir: String);
var
  AppNode: String;
  PsExe: String;
  Script: String;
  ResultCode: Integer;
begin
  AppNode := AddBackslash(AppDir) + 'data\node\node.exe';
  if not FileExists(AppNode) then
    Exit;

  PsExe := ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe');
  if not FileExists(PsExe) then
    Exit;

  // Match ExecutablePath exactly so global/system Node processes are never touched.
  // Avoid double quotes inside -Command so CommandLineToArgvW cannot split or corrupt paths.
  Script :=
    '$node = [IO.Path]::GetFullPath(' + QuotePs(AppNode) + '); ' +
    'function Get-Bundled { Get-CimInstance Win32_Process -Filter ''Name=''''node.exe'''''' -ErrorAction SilentlyContinue | Where-Object { $_.ExecutablePath -and ($_.ExecutablePath -ieq $node) } }; ' +
    '$procs = @(Get-Bundled); ' +
    'if (-not $procs.Count) { exit 0 }; ' +
    '$hostDir = if ($env:USERPROFILE) { Join-Path $env:USERPROFILE ''.dsh-go\host'' } else { $null }; ' +
    '$statePath = if ($hostDir) { Join-Path $hostDir ''state.json'' } else { $null }; ' +
    'if ($statePath -and (Test-Path -LiteralPath $statePath)) { ' +
      'try { [IO.File]::WriteAllText((Join-Path $hostDir ''stop''), '''') } catch {}; ' +
      'try { $h = (Get-Content -LiteralPath $statePath -Raw -Encoding UTF8 | ConvertFrom-Json).current.hash } catch { $h = $null }; ' +
      'if ($h -match ''^[0-9a-f]{16}$'') { ' +
        '$entry = Join-Path $hostDir (''versions\'' + $h + ''\bin\dsh-go-agents.js''); ' +
        'if (Test-Path -LiteralPath $entry) { ' +
          'try { ' +
            '$psi = New-Object Diagnostics.ProcessStartInfo; ' +
            '$psi.FileName = $node; ' +
            '$psi.Arguments = [char]34 + $entry + [char]34 + '' stop''; ' +
            '$psi.CreateNoWindow = $true; ' +
            '$psi.UseShellExecute = $false; ' +
            '$p = [Diagnostics.Process]::Start($psi); ' +
            'if ($p -and -not $p.WaitForExit(4500)) { try { $p.Kill() } catch {} } ' +
          '} catch {} ' +
        '} ' +
      '} ' +
    '}; ' +
    'for ($i = 0; $i -lt 2; $i++) { ' +
      '$procs = @(Get-Bundled); ' +
      'if (-not $procs.Count) { break }; ' +
      '$ids = @($procs | ForEach-Object { $_.ProcessId }); ' +
      '$procs | Sort-Object { $ids -contains $_.ParentProcessId } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }; ' +
      'if ($i -eq 0) { Start-Sleep -Milliseconds 200 } ' +
    '}';

  Exec(PsExe, '-NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "' + Script + '"', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  StopBundledHost(ExpandConstant('{app}'));
  Result := '';
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  MarkerPath: String;
begin
  if CurStep = ssPostInstall then
  begin
    MarkerPath := ExpandConstant('{app}\.installed');
    SaveStringToFile(MarkerPath, '{#AppVersion}', False);
  end;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  MarkerPath: String;
  RunValue: String;
  AppExe: String;
begin
  if CurUninstallStep = usUninstall then
  begin
    StopBundledHost(ExpandConstant('{app}'));

    MarkerPath := ExpandConstant('{app}\.installed');
    if FileExists(MarkerPath) then
      DeleteFile(MarkerPath);

    // Clean up HKCU Run entry even if auto-start was enabled inside the app
    // rather than via Setup's task, only when it points at this install.
    AppExe := Lowercase(ExpandConstant('{app}\dsh_go.exe'));
    if RegQueryStringValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Run', 'DSHGo', RunValue) then
    begin
      if (Pos('"' + AppExe + '"', Lowercase(RunValue)) = 1) or (Lowercase(RunValue) = AppExe) then
        RegDeleteValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Run', 'DSHGo');
    end;
  end;
end;
