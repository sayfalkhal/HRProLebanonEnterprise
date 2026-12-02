#ifndef HostSource
  #error "Pass HostSource with prepared service and PostgreSQL binaries."
#endif
#ifndef ArtifactDirectory
  #error "Pass ArtifactDirectory for the generated installer."
#endif
#ifdef Standalone
  #ifndef ClientSource
    #error "Pass ClientSource for the Standalone bundle."
  #endif
  #define FriendlyName "HR Pro Lebanon Enterprise Standalone"
  #define SetupName "HRProLebanon_Standalone_Setup"
  #define HostMode "Standalone"
#else
  #define FriendlyName "HR Pro Lebanon Enterprise Host"
  #define SetupName "HRProLebanon_Host_Setup"
  #define HostMode "Lan"
#endif

[Setup]
#ifdef Standalone
AppId={{A5861279-109D-4CDA-A67E-C926550455E9}
#else
AppId={{0E0E807A-BB52-4BA4-BC28-E48E08EB7075}
#endif
AppName={#FriendlyName}
AppVersion=0.1.0
DefaultDirName=E:\HR Pro Lebanon Host
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.19041
PrivilegesRequired=admin
OutputBaseFilename={#SetupName}
OutputDir={#ArtifactDirectory}
DisableProgramGroupPage=yes
Compression=lzma2/fast
SolidCompression=yes
WizardStyle=modern
SetupLogging=yes

[Files]
Source: "{#HostSource}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
#ifdef Standalone
Source: "{#ClientSource}\*"; DestDir: "{app}\client"; Flags: ignoreversion recursesubdirs createallsubdirs
[Icons]
Name: "{autoprograms}\HR Pro Lebanon"; Filename: "{app}\client\hrpro_desktop.exe"
#endif

[Code]
var
  HostPage: TInputQueryWizardPage;
  CertificatePage: TInputFileWizardPage;
  DatabasePage: TInputDirWizardPage;

procedure InitializeWizard;
begin
  HostPage := CreateInputQueryPage(wpSelectDir, 'Network address', 'Select the address used by workstations.',
    'The services will run on this computer. Provide the name printed on the certificate.');
  HostPage.Add('Host name', False);
  HostPage.Add('HTTPS port', False);
  HostPage.Add('Private PostgreSQL port', False);
#ifdef Standalone
  HostPage.Values[0] := 'localhost';
  HostPage.Edits[0].Enabled := False;
#else
  HostPage.Values[0] := GetComputerNameString;
#endif
  HostPage.Values[1] := '8788';
  HostPage.Values[2] := '55472';
  DatabasePage := CreateInputDirPage(HostPage.ID, 'Data location', 'Choose a separate, local NTFS folder.',
    'The database and host credentials will be stored here.', False, '');
  DatabasePage.Add('');
  DatabasePage.Values[0] := 'E:\HR Pro Lebanon Data';
  CertificatePage := CreateInputFilePage(DatabasePage.ID, 'HTTPS certificate', 'Choose the HTTPS certificate and private key.',
    'The certificate must be valid for the selected host name and trusted on the workstations.');
  CertificatePage.Add('Certificate chain', 'PEM files|*.pem;*.crt|All files|*.*', 'pem');
  CertificatePage.Add('Private key', 'PEM files|*.pem;*.key|All files|*.*', 'pem');
end;

function HostValid(Name: String): Boolean;
var
  I: Integer;
begin
  Result := False;
  if (Name = '') or (Length(Name) > 253) then
    Exit;
  if (Name[1] = '.') or (Name[Length(Name)] = '.') or (Pos('..', Name) > 0) then
    Exit;
  for I := 1 to Length(Name) do
    if Pos(Name[I], 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-') = 0 then
      Exit;
  Result := True;
end;

function ValidPort(Value: String): Boolean;
var
  N, I: Integer;
begin
  Result := False;
  N := StrToIntDef(Value, 0);
  if (N < 1024) or (N > 65535) then
    Exit;
  for I := 1 to Length(Value) do
    if Pos(Value[I], '0123456789') = 0 then
      Exit;
  Result := True;
end;

function SafePath(Value: String): Boolean;
begin
  Result := (Length(Value) > 3) and (Value[2] = ':') and (Value[3] = '\') and
    (Pos('"', Value) = 0) and (Value[Length(Value)] <> '\');
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Target: String;
begin
  Result := '';
  Target := ExpandConstant('{app}');
  if WizardSilent then
    Result := 'This development Host setup requires interactive administrator enrollment.'
  else if not HostValid(Trim(HostPage.Values[0])) then
    Result := 'Enter a valid host name.'
  else if not ValidPort(Trim(HostPage.Values[1])) or not ValidPort(Trim(HostPage.Values[2])) or
    (StrToIntDef(Trim(HostPage.Values[1]), 0) = StrToIntDef(Trim(HostPage.Values[2]), 0)) then
    Result := 'Choose two different TCP ports from 1024 to 65535.'
  else if not SafePath(DatabasePage.Values[0]) or not SafePath(Target) then
    Result := 'Choose local, absolute application and data folders.'
  else if DirExists(DatabasePage.Values[0]) or
    FileExists(Target + '\HRProLebanon.HostService.exe') then
    Result := 'An existing host folder was found. An upgrade requires the separate, verified upgrade workflow.'
  else if not SafePath(CertificatePage.Values[0]) or not SafePath(CertificatePage.Values[1]) or
    not FileExists(CertificatePage.Values[0]) or not FileExists(CertificatePage.Values[1]) then
    Result := 'Select two existing local HTTPS certificate files.';
end;

procedure CurStepChanged(Step: TSetupStep);
var
  Args, Target, Origin: String;
  Code: Integer;
begin
  if Step <> ssPostInstall then
    Exit;
  Target := ExpandConstant('{app}');
  Args := '-NoLogo -NoProfile -File "' + Target + '\provision\Install-Host.ps1"' +
    ' -PublicHost "' + Trim(HostPage.Values[0]) + '" -Mode {#HostMode}' +
    ' -HttpsPort ' + Trim(HostPage.Values[1]) + ' -DatabasePort ' + Trim(HostPage.Values[2]) +
    ' -InstallRoot "' + Target + '" -DataRoot "' + DatabasePage.Values[0] + '"' +
    ' -CertificateFile "' + CertificatePage.Values[0] + '" -PrivateKeyFile "' + CertificatePage.Values[1] + '"';
  if not Exec(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'), Args, Target,
      SW_SHOWNORMAL, ewWaitUntilTerminated, Code) or (Code <> 0) then
    RaiseException('Host setup failed. Consult the setup log and preserve the data folder for recovery.');
#ifdef Standalone
  Origin := 'https://' + Trim(HostPage.Values[0]) + ':' + Trim(HostPage.Values[1]);
  if not SaveStringToFile(Target + '\client\host_config.json', '{"host":"' + Origin + '"}' + #13#10, False) then
    RaiseException('Could not set the Standalone client address.');
#endif
end;


procedure CurUninstallStepChanged(Step: TUninstallStep);
var
  Target, Parameters: String;
  ExitCode: Integer;
begin
  if Step = usUninstall then
  begin
    Target := ExpandConstant('{app}');
    Parameters := '-NoLogo -NoProfile -File "' + Target + '\provision\Remove-HostServices.ps1"' +
      ' -InstallRoot "' + Target + '"';
    if not Exec(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'), Parameters, Target,
        SW_HIDE, ewWaitUntilTerminated, ExitCode) or (ExitCode <> 0) then
      RaiseException('Could not safely remove the Host services.');
  end;
end;
