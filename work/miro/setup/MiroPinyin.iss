#ifndef ManagerExe
  #error ManagerExe is required
#endif
#ifndef MiroVersion
  #error MiroVersion is required
#endif
#ifndef ManagerSha256
  #error ManagerSha256 is required
#endif

[Setup]
AppId={{79E8A74E-037B-4C28-B82E-06D8605D5D31}
AppName=Miro 拼音
AppVersion={#MiroVersion}
AppVerName=Miro 拼音 {#MiroVersion}
AppPublisher=Misakamiro
AppPublisherURL=https://github.com/Misakamiro/MiroPinyin
AppSupportURL=https://github.com/Misakamiro/MiroPinyin/issues
DefaultDirName={localappdata}\Programs\MiroPinyin
UsePreviousAppDir=no
DisableDirPage=yes
DisableProgramGroupPage=yes
DisableWelcomePage=no
DisableStartupPrompt=yes
UsePreviousTasks=no
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
OutputBaseFilename=MiroPinyin-Setup
VersionInfoVersion={#MiroVersion}.0
VersionInfoProductVersion={#MiroVersion}.0
VersionInfoDescription=Miro 拼音安装程序
VersionInfoProductName=Miro 拼音
SetupIconFile=..\miro.ico
UninstallDisplayIcon={app}\MiroPinyin.exe
UninstallDisplayName=Miro 拼音
WizardStyle=modern
Compression=lzma2/fast
SolidCompression=no
SetupLogging=yes
SetupMutex=Local\MiroPinyin.Setup
; Do not ask Restart Manager to terminate arbitrary input host applications or
; schedule loaded input component files for deletion on reboot.
CloseApplications=no
RestartApplications=no
AlwaysRestart=no
UninstallRestartComputer=no
RestartIfNeededByRun=no

[Languages]
Name: "chinesesimp"; MessagesFile: "ChineseSimplified.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Messages]
chinesesimp.ConfirmUninstall=确定卸载 %1 吗？将移除当前账户的输入法入口、启动项和更新任务。个人词库、配置和学习记录会保留。共享输入组件不会被强行删除。
english.ConfirmUninstall=Uninstall %1? Your configuration, dictionaries and learned data are preserved. The current user input method, startup and update tasks are removed.

[CustomMessages]
chinesesimp.SmartMode=首次安装时启用智能模式（需下载额外模型；已有配置默认保留）
english.SmartMode=Enable Smart mode on first installation (extra model download; saved settings are preserved by default)
chinesesimp.OptionalIcons=可选功能：
english.OptionalIcons=Optional features:
chinesesimp.PreparingEngine=正在准备 Miro 输入引擎，请确认管理员权限提示。此阶段可能需要几分钟。
english.PreparingEngine=Preparing the input engine. Please confirm the administrator permission prompt. This can take a few minutes.
chinesesimp.EngineInstallFailed=输入法安装未完成。请结束当前组字、关闭正在运行的设置中心后重试。你的配置和词库已保留。错误码：
english.EngineInstallFailed=The input method could not be installed. Finish composing text, close the settings window and retry. Your data is preserved. Error code:
chinesesimp.EngineUninstallFailed=卸载尚未完成。请结束当前组字并关闭设置中心，再重试。已保留卸载入口和个人数据。错误码：
english.EngineUninstallFailed=Uninstallation did not complete. Finish composing text and close settings, then retry. The uninstall entry and personal data remain available. Error code:
chinesesimp.EngineMissing=安装管理器文件缺失，请重新运行安装包修复后再卸载。
english.EngineMissing=The installation manager is missing. Repair using the setup package before uninstalling.
chinesesimp.EngineInvalid=安装包内部文件校验失败，请重新下载安装包。
english.EngineInvalid=The embedded installer file did not pass verification. Please download Setup again.

[Tasks]
Name: "smartmode"; Description: "{cm:SmartMode}"; GroupDescription: "{cm:OptionalIcons}"; Flags: unchecked
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:OptionalIcons}"; Flags: unchecked

[Files]
; A single embedded manager is also kept as the stable launcher/uninstaller
; bridge. The actual runtime is managed by Miro itself in versioned directories.
; No wildcard deletes or restartreplace/uninsrestartdelete flags.
Source: "{#ManagerExe}"; DestDir: "{app}"; DestName: "MiroPinyin.exe"; Flags: replacesameversion

[Icons]
Name: "{userprograms}\Miro 拼音"; Filename: "{app}\MiroPinyin.exe"; Parameters: "--setup-open"; WorkingDir: "{app}"
Name: "{userdesktop}\Miro 拼音"; Filename: "{app}\MiroPinyin.exe"; Parameters: "--setup-open"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
Filename: "{app}\MiroPinyin.exe"; Parameters: "--setup-open"; Description: "{cm:LaunchProgram,Miro 拼音}"; Flags: postinstall nowait skipifsilent

[Code]
var
  EngineInstalled: Boolean;
  EngineRunning: Boolean;

procedure CancelButtonClick(CurPageID: Integer; var Cancel, Confirm: Boolean);
begin
  // The engine owns its journaled deployment transaction. Do not terminate
  // its temporary host while registration or input data activation is active.
  if EngineRunning then begin
    Cancel := False;
    Confirm := False;
  end;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Engine, Args: String;
  Code: Integer;
begin
  Result := '';
  NeedsRestart := False;
  if EngineInstalled then Exit;
  WizardForm.PreparingLabel.Caption := CustomMessage('PreparingEngine');
  EngineRunning := True;
  try
    try
      Engine := ExpandConstant('{tmp}\MiroPinyin.exe');
      if not FileExists(Engine) then ExtractTemporaryFile('MiroPinyin.exe');
    if CompareText(GetSHA256OfFile(Engine), '{#ManagerSha256}') <> 0 then begin
      Result := CustomMessage('EngineInvalid');
      Exit;
    end;
    Args := '--setup-install';
    if WizardIsTaskSelected('smartmode') then Args := Args + ' --smart';
    if WizardSilent then Args := Args + ' --quiet';
    if not Exec(Engine, Args, ExpandConstant('{tmp}'), SW_SHOW, ewWaitUntilTerminated, Code) then begin
      Result := CustomMessage('EngineInstallFailed') + IntToStr(Code);
      Exit;
    end;
    if Code <> 0 then begin
      Result := CustomMessage('EngineInstallFailed') + IntToStr(Code);
      Exit;
    end;
    EngineInstalled := True;
    except
      Result := GetExceptionMessage;
    end;
  finally
    EngineRunning := False;
  end;
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  Code: Integer;
begin
  if CurStep = ssPostInstall then begin
    // Update the Inno ARP version from the active engine, including when this
    // Setup wrapper adopted an already installed newer online release.
    if not Exec(ExpandConstant('{app}\MiroPinyin.exe'), '--setup-refresh --quiet',
      ExpandConstant('{app}'), SW_HIDE, ewWaitUntilTerminated, Code) then
      Log('Could not refresh active display version: ' + IntToStr(Code))
    else if Code <> 0 then
      Log('Active display version refresh returned: ' + IntToStr(Code));
  end;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  Engine, Args: String;
  Code: Integer;
begin
  // This event is after the user's uninstall confirmation, before Inno deletes
  // files or its ARP entry. A failure leaves the uninstall path available.
  if CurUninstallStep <> usUninstall then Exit;
  Engine := ExpandConstant('{app}\MiroPinyin.exe');
  if not FileExists(Engine) then begin
    SuppressibleMsgBox(CustomMessage('EngineMissing'), mbCriticalError, MB_OK, IDOK);
    Abort;
  end;
  Args := '--setup-uninstall';
  if UninstallSilent then Args := Args + ' --quiet';
  if not Exec(Engine, Args, ExpandConstant('{app}'), SW_SHOW, ewWaitUntilTerminated, Code) then begin
    SuppressibleMsgBox(CustomMessage('EngineUninstallFailed') + IntToStr(Code), mbCriticalError, MB_OK, IDOK);
    Abort;
  end;
  if Code <> 0 then begin
    SuppressibleMsgBox(CustomMessage('EngineUninstallFailed') + IntToStr(Code), mbCriticalError, MB_OK, IDOK);
    Abort;
  end;
end;
