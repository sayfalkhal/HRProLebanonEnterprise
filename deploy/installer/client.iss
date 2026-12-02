#ifndef ClientSource
  #error "Pass ClientSource with the Windows build bundle."
#endif
#ifndef ArtifactDirectory
  #error "Pass ArtifactDirectory for the generated client setup."
#endif

[Setup]
AppId={{A6E3E8B3-79CA-4A03-9022-54FA8D441F8C}
AppName=HR Pro Lebanon Enterprise Client
AppVersion=0.1.0
DefaultDirName=E:\HR Pro Lebanon Client
DefaultGroupName=HR Pro Lebanon
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.19041
PrivilegesRequired=admin
OutputDir={#ArtifactDirectory}
OutputBaseFilename=HRProLebanon_Client_Setup
DisableProgramGroupPage=yes
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
SetupLogging=yes
UninstallDisplayIcon={app}\hrpro_desktop.exe

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"
Name: "arabic"; MessagesFile: "compiler:Languages\Arabic.isl"
Name: "french"; MessagesFile: "compiler:Languages\French.isl"

[CustomMessages]
english.HostTitle=HR Pro server
english.HostDescription=Choose the Windows computer hosting your company database.
english.HostInstructions=Enter the host name and HTTPS port supplied by your administrator.
english.HostName=Server name
english.HostPort=HTTPS port
english.InvalidHost=Enter a DNS name or IPv4 address and a port from 1 to 65535.
english.HostUnavailable=The server could not be reached over trusted HTTPS. Continue and save this address anyway?
french.HostTitle=Serveur HR Pro
french.HostDescription=Choisissez l’ordinateur Windows qui héberge la base de votre entreprise.
french.HostInstructions=Saisissez le nom du serveur et le port HTTPS fournis par votre administrateur.
french.HostName=Nom du serveur
french.HostPort=Port HTTPS
french.InvalidHost=Saisissez un nom DNS ou une adresse IPv4 et un port de 1 à 65535.
french.HostUnavailable=Le serveur est inaccessible via HTTPS approuvé. Enregistrer cette adresse quand même ?
arabic.HostTitle=خادم HR Pro
arabic.HostDescription=اختر جهاز Windows الذي يستضيف قاعدة بيانات شركتك.
arabic.HostInstructions=أدخل اسم الخادم ومنفذ HTTPS الذي أعطاك إياه مسؤول النظام.
arabic.HostName=اسم الخادم
arabic.HostPort=منفذ HTTPS
arabic.InvalidHost=أدخل اسم جهاز أو عنوان IPv4 ومنفذاً بين 1 و65535.
arabic.HostUnavailable=تعذّر الاتصال بالخادم عبر HTTPS موثوق. هل تريد حفظ العنوان والمتابعة؟

[Files]
Source: "{#ClientSource}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; Flags: unchecked

[Icons]
Name: "{group}\HR Pro Lebanon"; Filename: "{app}\hrpro_desktop.exe"
Name: "{commondesktop}\HR Pro Lebanon"; Filename: "{app}\hrpro_desktop.exe"; Tasks: desktopicon

[Code]
var
  HostPage: TInputQueryWizardPage;

procedure InitializeWizard;
begin
  HostPage := CreateInputQueryPage(wpSelectDir, ExpandConstant('{cm:HostTitle}'),
    ExpandConstant('{cm:HostDescription}'), ExpandConstant('{cm:HostInstructions}'));
  HostPage.Add(ExpandConstant('{cm:HostName}'), False);
  HostPage.Add(ExpandConstant('{cm:HostPort}'), False);
  HostPage.Values[0] := GetPreviousData('Host', ExpandConstant('{param:HRPROHOST|server200}'));
  HostPage.Values[1] := GetPreviousData('Port', ExpandConstant('{param:HRPROPORT|8788}'));
end;

function HostValid(Name: String; Port: String): Boolean;
var
  I, PortNumber: Integer;
begin
  Result := False;
  PortNumber := StrToIntDef(Port, 0);
  if (Name = '') or (Length(Name) > 253) or (PortNumber < 1) or (PortNumber > 65535) then
    Exit;
  if (Name[1] = '.') or (Name[Length(Name)] = '.') or (Pos('..', Name) > 0) then
    Exit;
  for I := 1 to Length(Name) do
    if Pos(Name[I], 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-') = 0 then
      Exit;
  for I := 1 to Length(Port) do
    if Pos(Port[I], '0123456789') = 0 then
      Exit;
  Result := True;
end;

function HostOrigin: String;
begin
  Result := 'https://' + Trim(HostPage.Values[0]) + ':' + Trim(HostPage.Values[1]);
end;

function Reachable: Boolean;
var
  Request: Variant;
begin
  Result := False;
  try
    Request := CreateOleObject('WinHttp.WinHttpRequest.5.1');
    Request.SetTimeouts(2500, 2500, 2500, 3000);
    Request.SetProxy(1);
    Request.Open('GET', HostOrigin + '/healthz', False);
    Request.Option[6] := False;
    Request.Send('');
    Result := (Request.Status = 200) and (Pos('"status":"ok"', Request.ResponseText) > 0);
  except
    Result := False;
  end;
end;

function NextButtonClick(CurPageID: Integer): Boolean;
begin
  Result := True;
  if CurPageID = HostPage.ID then
  begin
    if not HostValid(Trim(HostPage.Values[0]), Trim(HostPage.Values[1])) then
    begin
      MsgBox(ExpandConstant('{cm:InvalidHost}'), mbError, MB_OK);
      Result := False;
    end
    else if not WizardSilent and not Reachable then
      Result := MsgBox(ExpandConstant('{cm:HostUnavailable}'), mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES;
  end;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  Result := '';
  if not HostValid(Trim(HostPage.Values[0]), Trim(HostPage.Values[1])) then
    Result := ExpandConstant('{cm:InvalidHost}');
end;

procedure RegisterPreviousData(PreviousDataKey: Integer);
begin
  SetPreviousData(PreviousDataKey, 'Host', Trim(HostPage.Values[0]));
  SetPreviousData(PreviousDataKey, 'Port', Trim(HostPage.Values[1]));
end;

procedure CurStepChanged(Step: TSetupStep);
var
  ConfigPath, TempPath: String;
begin
  if Step = ssPostInstall then
  begin
    ConfigPath := ExpandConstant('{app}\host_config.json');
    TempPath := ConfigPath + '.tmp';
    if not SaveStringToFile(TempPath, '{"host":"' + HostOrigin + '"}' + #13#10, False) then
      RaiseException('Could not write the selected server address.');
    if not CopyFile(TempPath, ConfigPath, False) then
      RaiseException('Could not set the selected server address.');
    DeleteFile(TempPath);
  end;
end;
