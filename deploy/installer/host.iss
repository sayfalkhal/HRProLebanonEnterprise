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
#define InstallerVersion "0.1.0"

[Setup]
#ifdef Standalone
AppId={{A5861279-109D-4CDA-A67E-C926550455E9}
#else
AppId={{0E0E807A-BB52-4BA4-BC28-E48E08EB7075}
#endif
AppName={#FriendlyName}
AppVersion={#InstallerVersion}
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

function DirectoryHasFiles(Path: String): Boolean;
var
  FindRec: TFindRec;
begin
  Result := False;
  if FindFirst(AddBackslash(Path) + '*', FindRec) then
  begin
    try
      repeat
        if (FindRec.Name <> '.') and (FindRec.Name <> '..') then
        begin
          Result := True;
          Exit;
        end;
      until not FindNext(FindRec);
    finally
      FindClose(FindRec);
    end;
  end;
end;

function ExistingVersionMessage(Version: String): String;
begin
  if Version = '0.1.0' then
    Result := 'A recognized HR Pro 0.1.0 installation was found. This package has no reviewed backup, migration, and restore workflow, so an upgrade is not available. Setup stopped before changing application files, services, data, configuration, or secrets. Preserve the existing data folder and use the verified upgrade workflow when it is available.'
  else
    Result := 'An unsupported or unrecognized HR Pro version was found. Setup stopped before changing application files, services, data, configuration, or secrets. Preserve the existing data folder and use the verified recovery workflow; do not reinstall over it.';
end;

function ExistingInstallBlockReason: String;
var
  Target, MarkerPath, Marker, Version, RegisteredVersion, Prefix: String;
  Separator: Integer;
begin
  Result := '';
  Target := ExpandConstant('{app}');
  MarkerPath := Target + '\hrpro-host-install.marker';
  if FileExists(MarkerPath) then
  begin
    if not LoadStringFromFile(MarkerPath, Marker) then
    begin
      Result := ExistingVersionMessage('');
      Exit;
    end;
    Marker := Trim(Marker);
    Prefix := 'HRProLebanonEnterprise|';
    if Copy(Marker, 1, Length(Prefix)) <> Prefix then
    begin
      Result := ExistingVersionMessage('');
      Exit;
    end;
    Version := Copy(Marker, Length(Prefix) + 1, Length(Marker));
    Separator := Pos('|', Version);
    if Separator > 0 then
      Version := Copy(Version, Separator + 1, Length(Version))
    else
      Version := '';
    Result := ExistingVersionMessage(Version);
    Exit;
  end;

  if RegKeyExists(HKLM,
      'Software\Microsoft\Windows\CurrentVersion\Uninstall\{0E0E807A-BB52-4BA4-BC28-E48E08EB7075}_is1') then
  begin
    if not RegQueryStringValue(HKLM,
        'Software\Microsoft\Windows\CurrentVersion\Uninstall\{0E0E807A-BB52-4BA4-BC28-E48E08EB7075}_is1',
        'DisplayVersion', RegisteredVersion) then
      RegisteredVersion := '';
    Result := ExistingVersionMessage(RegisteredVersion);
    Exit;
  end;
  if RegKeyExists(HKLM,
      'Software\Microsoft\Windows\CurrentVersion\Uninstall\{A5861279-109D-4CDA-A67E-C926550455E9}_is1') then
  begin
    if not RegQueryStringValue(HKLM,
        'Software\Microsoft\Windows\CurrentVersion\Uninstall\{A5861279-109D-4CDA-A67E-C926550455E9}_is1',
        'DisplayVersion', RegisteredVersion) then
      RegisteredVersion := '';
    Result := ExistingVersionMessage(RegisteredVersion);
    Exit;
  end;

  if DirExists(DatabasePage.Values[0]) or DirectoryHasFiles(Target) or
      RegKeyExists(HKLM, 'SYSTEM\CurrentControlSet\Services\HRProLebanon.Api') or
      RegKeyExists(HKLM, 'SYSTEM\CurrentControlSet\Services\HRProLebanon.Database') then
    Result := ExistingVersionMessage('');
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
  ExistingReason: String;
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
  else if not SafePath(CertificatePage.Values[0]) or not SafePath(CertificatePage.Values[1]) or
    not FileExists(CertificatePage.Values[0]) or not FileExists(CertificatePage.Values[1]) then
    Result := 'Select two existing local HTTPS certificate files.'
  else begin
    ExistingReason := ExistingInstallBlockReason;
    if ExistingReason <> '' then
      Result := ExistingReason;
  end;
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
    ' -InstallerVersion "{#InstallerVersion}"' +
    ' -HttpsPort ' + Trim(HostPage.Values[1]) + ' -DatabasePort ' + Trim(HostPage.Values[2]) +
    ' -InstallRoot "' + Target + '" -DataRoot "' + DatabasePage.Values[0] + '"' +
    ' -CertificateFile "' + CertificatePage.Values[0] + '" -PrivateKeyFile "' + CertificatePage.Values[1] + '"';
#ifdef Standalone
  Origin := 'https://' + Trim(HostPage.Values[0]) + ':' + Trim(HostPage.Values[1]);
  if not SaveStringToFile(Target + '\client\host_config.json', '{"host":"' + Origin + '"}' + #13#10, False) then
    RaiseException('Could not save the Standalone client address. No Host services or data were created. Preserve the installation folder and retry only after resolving the file permission issue.');
#endif
  if not Exec(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'), Args, Target,
      SW_SHOWNORMAL, ewWaitUntilTerminated, Code) or (Code <> 0) then
    RaiseException('Host setup failed. The provisioner stops and removes services registered by this attempt where possible and preserves data, configuration, and secrets. If created, read "' + DatabasePage.Values[0] + '\HRProLebanon-install-recovery.txt" and keep the setup log. Do not delete or reinstall over the data folder.');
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
