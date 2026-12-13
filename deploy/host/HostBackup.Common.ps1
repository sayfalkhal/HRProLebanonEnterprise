Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-HostBackupContext {
  param([Parameter(Mandatory)][string]$InstallRoot,[Parameter(Mandatory)][string]$DataRoot)
  $install = [IO.Path]::GetFullPath($InstallRoot).TrimEnd('\')
  $data = [IO.Path]::GetFullPath($DataRoot).TrimEnd('\')
  if ($install -notmatch '^[A-Za-z]:\\' -or $data -notmatch '^[A-Za-z]:\\') {
    throw 'InstallRoot and DataRoot must be local absolute Windows paths.'
  }
  $install = (Get-PhysicalHostPath $install).TrimEnd('\')
  $data = (Get-PhysicalHostPath $data).TrimEnd('\')
  $markerPath = Join-Path $install 'hrpro-host-install.marker'
  $settingsPath = Join-Path $data 'api.json'
  foreach ($required in @($markerPath,$settingsPath)) {
    if (!(Test-Path -LiteralPath $required -PathType Leaf)) { throw "Required host file is missing: $required" }
  }
  $marker = [IO.File]::ReadAllText($markerPath).Trim()
  if ($marker -cnotmatch '^HRProLebanonEnterprise\|(Lan|Standalone)\|(\d+\.\d+\.\d+)$') {
    throw 'The installed host version marker is unsupported.'
  }
  $mode = $Matches[1]
  $version = $Matches[2]
  if ($version -notin @('0.1.0')) { throw "Host version '$version' has no reviewed backup/restore contract." }
  $settings = Get-Content -LiteralPath $settingsPath -Raw | ConvertFrom-Json
  $plan = & (Join-Path $PSScriptRoot 'New-HostPlan.ps1') `
    -PublicHost ([string]$settings.PublicHost) -Mode $mode `
    -HttpsPort ([int]$settings.HttpsPort) -DatabasePort ([int]$settings.DatabasePort) `
    -InstallRoot $install -DataRoot $data
  $machineId = [string](Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Cryptography' -Name MachineGuid).MachineGuid
  if ($machineId -notmatch '^[A-Fa-f0-9-]{36}$') { throw 'Windows MachineGuid is unavailable or invalid.' }
  return [pscustomobject]@{
    InstallRoot=$install; DataRoot=$data; MarkerPath=$markerPath; SettingsPath=$settingsPath
    Mode=$mode; Version=$version; MachineId=$machineId.ToLowerInvariant()
    Plan=$plan; Settings=$settings
    PgBin=(Join-Path $install 'postgres\bin')
    PgDump=(Join-Path $install 'postgres\bin\pg_dump.exe')
    PgDumpAll=(Join-Path $install 'postgres\bin\pg_dumpall.exe')
    PgRestore=(Join-Path $install 'postgres\bin\pg_restore.exe')
    Psql=(Join-Path $install 'postgres\bin\psql.exe')
  }
}

function Assert-NoReparsePointPath {
  param([Parameter(Mandatory)][string]$Path)
  $full = [IO.Path]::GetFullPath($Path)
  $current = [IO.Path]::GetPathRoot($full)
  $relative = $full.Substring($current.Length)
  foreach ($part in $relative.Split([char[]]@('\'),[StringSplitOptions]::RemoveEmptyEntries)) {
    $current = Join-Path $current $part
    if (!(Test-Path -LiteralPath $current)) { break }
    $item = Get-Item -LiteralPath $current -Force
    if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
      throw "Reparse-point paths are not permitted for host backups: $current"
    }
  }
}

function Get-PhysicalHostPath {
  param([Parameter(Mandatory)][string]$Path)
  $full = [IO.Path]::GetFullPath($Path)
  Assert-NoReparsePointPath $full
  if (Test-Path -LiteralPath $full) {
    $resolved = (Resolve-Path -LiteralPath $full -ErrorAction Stop).ProviderPath
    return [IO.Path]::GetFullPath($resolved)
  }
  return $full
}

function Assert-NoReparsePointTree {
  param([Parameter(Mandatory)][string]$Path)
  Assert-NoReparsePointPath $Path
  if (!(Test-Path -LiteralPath $Path -PathType Container)) { return }
  $pending = New-Object 'System.Collections.Generic.Stack[string]'
  $pending.Push([IO.Path]::GetFullPath($Path))
  while ($pending.Count -gt 0) {
    $directory = $pending.Pop()
    foreach ($item in Get-ChildItem -LiteralPath $directory -Force) {
      if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "Reparse-point entries are not permitted under the backup directory: $($item.FullName)"
      }
      if ($item.PSIsContainer) { $pending.Push($item.FullName) }
    }
  }
}

function Initialize-HostBackupNativeAuthentication {
  if (([System.Management.Automation.PSTypeName]'HRProHostAuthenticationNative').Type) { return }
  Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Security.Principal;
using Microsoft.Win32.SafeHandles;

public static class HRProHostAuthenticationNative
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct CREDUI_INFO
    {
        public uint cbSize;
        public IntPtr hwndParent;
        [MarshalAs(UnmanagedType.LPWStr)] public string pszMessageText;
        [MarshalAs(UnmanagedType.LPWStr)] public string pszCaptionText;
        public IntPtr hbmBanner;
    }

    private const uint CREDUIWIN_GENERIC = 0x00000001;
    private const int ERROR_INSUFFICIENT_BUFFER = 122;
    private const int TokenUser = 1;
    private const int TokenElevation = 20;
    private const int LOGON32_LOGON_INTERACTIVE = 2;
    private const int LOGON32_PROVIDER_DEFAULT = 0;

    [DllImport("credui.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern uint CredUIPromptForWindowsCredentialsW(
        ref CREDUI_INFO pUiInfo, uint dwAuthError, ref uint pulAuthPackage,
        IntPtr pvInAuthBuffer, uint ulInAuthBufferSize, out IntPtr ppvOutAuthBuffer,
        out uint pulOutAuthBufferSize, [MarshalAs(UnmanagedType.Bool)] out bool pfSave,
        uint dwFlags);

    [DllImport("credui.dll", CharSet = CharSet.Unicode, SetLastError = true, ExactSpelling = true)]
    private static extern bool CredUnPackAuthenticationBufferW(
        uint dwFlags, IntPtr pAuthBuffer, uint cbAuthBuffer, IntPtr pszUserName,
        ref uint pcchMaxUserName, IntPtr pszDomainName, ref uint pcchMaxDomainName,
        IntPtr pszPassword, ref uint pcchMaxPassword);

    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true, ExactSpelling = true)]
    private static extern bool LogonUserW(
        IntPtr lpszUsername, IntPtr lpszDomain, IntPtr lpszPassword,
        int dwLogonType, int dwLogonProvider, out SafeAccessTokenHandle phToken);

    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool GetTokenInformation(
        IntPtr TokenHandle, int TokenInformationClass, out uint TokenInformation,
        uint TokenInformationLength, out uint ReturnLength);

    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool GetTokenInformation(
        IntPtr TokenHandle, int TokenInformationClass, IntPtr TokenInformation,
        uint TokenInformationLength, out uint ReturnLength);

    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool CheckTokenMembership(
        IntPtr TokenHandle, IntPtr SidToCheck,
        [MarshalAs(UnmanagedType.Bool)] out bool IsMember);

    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true, ExactSpelling = true)]
    private static extern bool ConvertSidToStringSidW(IntPtr Sid, out IntPtr StringSid);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr LocalFree(IntPtr hMem);

    [DllImport("kernel32.dll", EntryPoint = "RtlSecureZeroMemory", SetLastError = false)]
    private static extern IntPtr RtlSecureZeroMemory(IntPtr destination, UIntPtr length);

    public static bool IsCurrentProcessElevatedAdministrator(IntPtr currentToken)
    {
        uint elevated = 0, returned = 0;
        if (currentToken == IntPtr.Zero ||
            !GetTokenInformation(currentToken, TokenElevation, out elevated, 4, out returned) ||
            elevated != 1)
            return false;
        return IsBuiltinAdministrator(currentToken);
    }

    public static bool ReauthenticateSameAdministrator(string expectedSid, string operation)
    {
        bool isBackup = String.Equals(operation, "backup", StringComparison.Ordinal);
        bool isRestore = String.Equals(operation, "restore", StringComparison.Ordinal);
        if (String.IsNullOrWhiteSpace(expectedSid) || (!isBackup && !isRestore) ||
            !Environment.UserInteractive)
            return false;

        IntPtr packed = IntPtr.Zero, user = IntPtr.Zero, domain = IntPtr.Zero, password = IntPtr.Zero;
        uint packedBytes = 0, userChars = 0, domainChars = 0, passwordChars = 0;
        uint userCapacity = 0, domainCapacity = 0, passwordCapacity = 0;
        int userBytes = 0, domainBytes = 0, passwordBytes = 0;
        SafeAccessTokenHandle token = null;
        try
        {
            CREDUI_INFO info = new CREDUI_INFO();
            info.cbSize = (uint)Marshal.SizeOf(typeof(CREDUI_INFO));
            string language = CultureInfo.CurrentUICulture.TwoLetterISOLanguageName;
            if (language == "ar")
            {
                string action = isBackup ? "إنشاء النسخة الاحتياطية" : "استعادة المضيف";
                info.pszCaptionText = "مصادقة مسؤول مضيف HR Pro";
                info.pszMessageText = "أدخل كلمة مرور مسؤول Windows المسجّل دخوله للمتابعة من أجل " + action + ". لا تُقبل الحسابات دون كلمة مرور أو التي تعتمد البطاقة الذكية فقط أو رموز الاسترداد أو حسابات أخرى.";
            }
            else if (language == "fr")
            {
                string action = isBackup ? "créer la sauvegarde hôte" : "restaurer l’hôte";
                info.pszCaptionText = "Authentification administrateur de l’hôte HR Pro";
                info.pszMessageText = "Entrez le mot de passe de l’administrateur Windows connecté pour " + action + ". Les comptes sans mot de passe, à carte à puce uniquement, les codes de récupération et les autres comptes ne sont pas acceptés.";
            }
            else
            {
                string action = isBackup ? "create the host backup" : "restore the host";
                info.pszCaptionText = "HR Pro host administrator authentication";
                info.pszMessageText = "Enter the signed-in Windows Administrator password to " + action + ". Passwordless, smart-card-only, recovery-code, and other accounts are not accepted.";
            }
            uint authPackage = 0;
            bool save = false;
            uint promptResult = CredUIPromptForWindowsCredentialsW(
                ref info, 0, ref authPackage, IntPtr.Zero, 0, out packed,
                out packedBytes, out save, CREDUIWIN_GENERIC);
            if (promptResult != 0 || save || packed == IntPtr.Zero || packedBytes == 0 || packedBytes > 1048576)
                return false;

            bool firstUnpack = CredUnPackAuthenticationBufferW(
                0, packed, packedBytes, IntPtr.Zero, ref userChars,
                IntPtr.Zero, ref domainChars, IntPtr.Zero, ref passwordChars);
            if (firstUnpack || Marshal.GetLastWin32Error() != ERROR_INSUFFICIENT_BUFFER ||
                userChars < 2 || userChars > 2048 || domainChars > 2048 ||
                passwordChars < 2 || passwordChars > 4096)
                return false;

            userCapacity = userChars;
            domainCapacity = Math.Max(domainChars, 1);
            passwordCapacity = passwordChars;
            userBytes = checked((int)userCapacity * 2);
            domainBytes = checked((int)domainCapacity * 2);
            passwordBytes = checked((int)passwordCapacity * 2);
            user = Marshal.AllocHGlobal(userBytes);
            domain = Marshal.AllocHGlobal(domainBytes);
            password = Marshal.AllocHGlobal(passwordBytes);
            if (!CredUnPackAuthenticationBufferW(
                0, packed, packedBytes, user, ref userCapacity,
                domain, ref domainCapacity, password, ref passwordCapacity))
                return false;
            if (Marshal.ReadInt16(password) == 0)
                return false;

            IntPtr logonDomain = Marshal.ReadInt16(domain) == 0 ? IntPtr.Zero : domain;
            if (!LogonUserW(user, logonDomain, password, LOGON32_LOGON_INTERACTIVE,
                LOGON32_PROVIDER_DEFAULT, out token) ||
                token == null || token.IsInvalid)
                return false;

            using (token)
            {
                string authenticatedSid = GetTokenSid(token.DangerousGetHandle());
                return !String.IsNullOrEmpty(authenticatedSid) &&
                    String.Equals(authenticatedSid, expectedSid, StringComparison.OrdinalIgnoreCase) &&
                    IsBuiltinAdministrator(token.DangerousGetHandle());
            }
        }
        catch
        {
            // Native/API failures are an authorization denial; never include credential data in errors.
            return false;
        }
        finally
        {
            bool cleanupSucceeded = true;
            if (token != null)
            {
                try { token.Dispose(); }
                catch { cleanupSucceeded = false; }
            }
            if (!TryZeroAndFreeHGlobal(ref user, userBytes)) cleanupSucceeded = false;
            if (!TryZeroAndFreeHGlobal(ref domain, domainBytes)) cleanupSucceeded = false;
            if (!TryZeroAndFreeHGlobal(ref password, passwordBytes)) cleanupSucceeded = false;
            if (!TryZeroAndFreeCoTaskMem(ref packed, packedBytes)) cleanupSucceeded = false;
            if (!cleanupSucceeded)
                throw new InvalidOperationException("Could not securely clear temporary authentication data.");
        }
    }

    private static bool IsBuiltinAdministrator(IntPtr token)
    {
        try
        {
            SecurityIdentifier administrators = new SecurityIdentifier(
                WellKnownSidType.BuiltinAdministratorsSid, null);
            byte[] sidBytes = new byte[administrators.BinaryLength];
            administrators.GetBinaryForm(sidBytes, 0);
            IntPtr sid = Marshal.AllocHGlobal(sidBytes.Length);
            try
            {
                Marshal.Copy(sidBytes, 0, sid, sidBytes.Length);
                bool isMember;
                return CheckTokenMembership(token, sid, out isMember) && isMember;
            }
            finally
            {
                ZeroNativeBuffer(sid, sidBytes.Length);
                Marshal.FreeHGlobal(sid);
                Array.Clear(sidBytes, 0, sidBytes.Length);
            }
        }
        catch { return false; }
    }

    private static string GetTokenSid(IntPtr token)
    {
        uint needed = 0, returned = 0;
        GetTokenInformation(token, TokenUser, IntPtr.Zero, 0, out needed);
        if (needed == 0 || needed > 65536) return null;
        IntPtr buffer = Marshal.AllocHGlobal((int)needed), stringSid = IntPtr.Zero;
        try
        {
            if (!GetTokenInformation(token, TokenUser, buffer, needed, out returned)) return null;
            IntPtr sid = Marshal.ReadIntPtr(buffer);
            if (sid == IntPtr.Zero || !ConvertSidToStringSidW(sid, out stringSid)) return null;
            return Marshal.PtrToStringUni(stringSid);
        }
        finally
        {
            if (stringSid != IntPtr.Zero) LocalFree(stringSid);
            ZeroNativeBuffer(buffer, (int)needed);
            Marshal.FreeHGlobal(buffer);
        }
    }

    private static void ZeroNativeBuffer(IntPtr buffer, int bytes)
    {
        if (buffer == IntPtr.Zero || bytes <= 0) return;
        RtlSecureZeroMemory(buffer, new UIntPtr((uint)bytes));
    }

    private static void ZeroNativeBuffer(IntPtr buffer, uint bytes)
    {
        if (buffer == IntPtr.Zero || bytes == 0) return;
        RtlSecureZeroMemory(buffer, new UIntPtr(bytes));
    }

    private static bool TryZeroAndFreeHGlobal(ref IntPtr buffer, int bytes)
    {
        if (buffer == IntPtr.Zero) return true;
        bool success = true;
        try { ZeroNativeBuffer(buffer, bytes); }
        catch { success = false; }
        try { Marshal.FreeHGlobal(buffer); }
        catch { success = false; }
        buffer = IntPtr.Zero;
        return success;
    }

    private static bool TryZeroAndFreeCoTaskMem(ref IntPtr buffer, uint bytes)
    {
        if (buffer == IntPtr.Zero) return true;
        bool success = true;
        try { ZeroNativeBuffer(buffer, bytes); }
        catch { success = false; }
        try { Marshal.FreeCoTaskMem(buffer); }
        catch { success = false; }
        buffer = IntPtr.Zero;
        return success;
    }
}
'@ -ErrorAction Stop
}

function Assert-HostBackupAdmin {
  Initialize-HostBackupNativeAuthentication
  $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
  try {
    $principal = [Security.Principal.WindowsPrincipal]::new($identity)
    if (!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -or
        ![HRProHostAuthenticationNative]::IsCurrentProcessElevatedAdministrator($identity.Token)) {
      throw 'Run host backup and restore from an elevated local Windows administrator session.'
    }
  } finally { $identity.Dispose() }
}

function Confirm-HostBackupReauthentication([string]$Operation) {
  Assert-HostBackupAdmin
  $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
  try {
    $expectedSid = [string]$identity.User.Value
    if (!$expectedSid -or
        ![HRProHostAuthenticationNative]::ReauthenticateSameAdministrator($expectedSid,$Operation)) {
      throw 'Fresh password-backed authentication for the same elevated Windows administrator failed. Host backup or restore was not started.'
    }
  } finally { $identity.Dispose() }
}

function Set-HostBackupAclOne {
  param([Parameter(Mandatory)][string]$Path)
  $isDirectory = Test-Path -LiteralPath $Path -PathType Container
  $acl = Get-Acl -LiteralPath $Path -ErrorAction Stop
  $descriptor = if ($isDirectory) {
    'D:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)'
  } else {
    'D:P(A;;FA;;;SY)(A;;FA;;;BA)'
  }
  $acl.SetSecurityDescriptorSddlForm($descriptor,[Security.AccessControl.AccessControlSections]::Access)
  Set-Acl -LiteralPath $Path -AclObject $acl -ErrorAction Stop
}

function Set-HostBackupAcl {
  param([Parameter(Mandatory)][string]$Path,[switch]$Recursive)
  Assert-NoReparsePointPath $Path
  if ($Recursive -and (Test-Path -LiteralPath $Path -PathType Container)) {
    Assert-NoReparsePointTree $Path
    foreach ($item in Get-ChildItem -LiteralPath $Path -Force -Recurse) {
      Set-HostBackupAclOne $item.FullName
    }
  }
  Set-HostBackupAclOne $Path
}

function Assert-LocalNtfsPath {
  param([Parameter(Mandatory)][string]$Path)
  $full = [IO.Path]::GetFullPath($Path)
  if ($full -notmatch '^[A-Za-z]:\\') { throw 'Backup paths must be on a local drive.' }
  Assert-NoReparsePointPath $full
  $volume = Get-Volume -DriveLetter $full.Substring(0,1)
  if ($volume.FileSystem -ne 'NTFS') { throw 'Host backups require a local NTFS volume.' }
}

function Get-HostBackupEntropy([string]$MachineId) {
  $inputBytes = [Text.Encoding]::UTF8.GetBytes("HRProLebanonEnterprise|host-backup-v1|$MachineId")
  $sha = [Security.Cryptography.SHA256]::Create()
  try { return $sha.ComputeHash($inputBytes) } finally { $sha.Dispose() }
}

function Get-HostBackupCanonicalHeader([object]$Header) {
  return @(
    [string]$Header.format,[string]$Header.product,[string]$Header.machineId,
    [string]$Header.mode,[string]$Header.version,[string]$Header.iv,
    [string]$Header.protectedKey,[string]$Header.cipherSha256,[string]$Header.plainSha256
  ) -join "`n"
}

function Get-FileSha256([string]$Path) {
  return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Invoke-HostChecked {
  param([Parameter(Mandatory)][string]$Program,[Parameter(Mandatory)][string[]]$Arguments)
  & $Program @Arguments | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "Host database utility failed: $([IO.Path]::GetFileName($Program)) (exit $LASTEXITCODE)." }
}

function Invoke-HostPsql {
  param([Parameter(Mandatory)][string]$Psql,[Parameter(Mandatory)][string[]]$Common,
    [Parameter(Mandatory)][string]$Database,[Parameter(Mandatory)][string]$Sql)
  Invoke-HostChecked $Psql ($Common + @('-d',$Database,'-q','-c',$Sql))
}

function Assert-HostGlobalRoleStateMatches {
  param([Parameter(Mandatory)][object]$Context,[Parameter(Mandatory)][string]$ArchivedGlobals,
    [Parameter(Mandatory)][string]$WorkDirectory)
  $currentGlobals = Join-Path $WorkDirectory ('current-globals-' + [Guid]::NewGuid().ToString('N') + '.sql')
  Invoke-HostChecked $Context.PgDumpAll @('-w','-h','127.0.0.1','-p',[string]$Context.Settings.DatabasePort,
    '-U','hrpro_owner','--globals-only','--no-password','--file',$currentGlobals)
  $currentText = [IO.File]::ReadAllText($currentGlobals)
  $archivedText = [IO.File]::ReadAllText($ArchivedGlobals)
  $restrictPattern = '(?m)^\\restrict[ \t]+([A-Za-z0-9_+/-]+={0,2})\r?$'
  $unrestrictPattern = '(?m)^\\unrestrict[ \t]+([A-Za-z0-9_+/-]+={0,2})\r?$'
  foreach ($dump in @($currentText,$archivedText)) {
    $restrict = [Regex]::Matches($dump,$restrictPattern)
    $unrestrict = [Regex]::Matches($dump,$unrestrictPattern)
    if (($restrict.Count -eq 0) -xor ($unrestrict.Count -eq 0) -or
        ($restrict.Count -gt 0 -and ($restrict.Count -ne 1 -or $unrestrict.Count -ne 1 -or $restrict[0].Groups[1].Value -cne $unrestrict[0].Groups[1].Value))) {
      throw 'The PostgreSQL globals dump has an invalid restrict-token pair.'
    }
  }
  $currentText = [Regex]::Replace($currentText,$restrictPattern,'')
  $currentText = [Regex]::Replace($currentText,$unrestrictPattern,'')
  $archivedText = [Regex]::Replace($archivedText,$restrictPattern,'')
  $archivedText = [Regex]::Replace($archivedText,$unrestrictPattern,'')
  $sha = [Security.Cryptography.SHA256]::Create()
  try {
    $currentHash = [Convert]::ToBase64String($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($currentText)))
    $archivedHash = [Convert]::ToBase64String($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($archivedText)))
  } finally { $sha.Dispose() }
  if ($currentHash -cne $archivedHash) {
    throw 'Cluster-global PostgreSQL role/password state differs from the backup; host restore is blocked to prevent credential mismatch.'
  }
}

function Assert-BackupTargetsSeparate {
  param([string]$BackupDirectory,[string]$InstallRoot,[string]$DataRoot)
  $backup = (Get-PhysicalHostPath $BackupDirectory).TrimEnd('\') + '\'
  foreach ($root in @((Get-PhysicalHostPath $InstallRoot).TrimEnd('\'),(Get-PhysicalHostPath $DataRoot).TrimEnd('\'))) {
    if ($backup.StartsWith($root + '\',[StringComparison]::OrdinalIgnoreCase) -or
        $root.StartsWith($backup,[StringComparison]::OrdinalIgnoreCase)) {
      throw 'The backup directory must be separate from the host install and data directories.'
    }
  }
}

function Write-EncryptedHostBackup {
  param([Parameter(Mandatory)][string]$PlainZip,[Parameter(Mandatory)][string]$EncryptedFile,
    [Parameter(Mandatory)][object]$Context)
  $key = $null
  $iv = $null
  $macKey = $null
  $entropy = $null
  $wrapped = $null
  $aes = $null
  try {
    $key = New-Object byte[] 32
    $iv = New-Object byte[] 16
    $macKey = New-Object byte[] 0
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($key); $rng.GetBytes($iv) } finally { $rng.Dispose() }
    $entropy = Get-HostBackupEntropy $Context.MachineId
    $wrapped = [Security.Cryptography.ProtectedData]::Protect(
      $key,$entropy,[Security.Cryptography.DataProtectionScope]::LocalMachine)
    $cipherPath = "$EncryptedFile.cipher"
    $aes = [Security.Cryptography.Aes]::Create()
    $aes.KeySize = 256; $aes.BlockSize = 128; $aes.Mode = [Security.Cryptography.CipherMode]::CBC
    $aes.Padding = [Security.Cryptography.PaddingMode]::PKCS7; $aes.Key = $key; $aes.IV = $iv
    $sourceStream = [IO.File]::OpenRead($PlainZip)
    $output = [IO.File]::Open($cipherPath,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try {
      $crypto = [Security.Cryptography.CryptoStream]::new($output,$aes.CreateEncryptor(),[Security.Cryptography.CryptoStreamMode]::Write)
      try { $sourceStream.CopyTo($crypto); $crypto.FlushFinalBlock() } finally { $crypto.Dispose() }
    } finally { $sourceStream.Dispose(); $output.Dispose() }
    $cipherHash = Get-FileSha256 $cipherPath
    $plainHash = Get-FileSha256 $PlainZip
    $header = [ordered]@{
      format='HRProHostBackup/1'; product='HRProLebanonEnterprise'; machineId=$Context.MachineId
      mode=$Context.Mode; version=$Context.Version; iv=[Convert]::ToBase64String($iv)
      protectedKey=[Convert]::ToBase64String($wrapped); cipherSha256=$cipherHash; plainSha256=$plainHash
    }
    $authKeyMac = [Security.Cryptography.HMACSHA256]::new($key)
    try { $macKey = $authKeyMac.ComputeHash([Text.Encoding]::UTF8.GetBytes('HRPro host backup authentication v1')) } finally { $authKeyMac.Dispose() }
    $hmac = [Security.Cryptography.HMACSHA256]::new($macKey)
    try {
      $canonical = [Text.Encoding]::UTF8.GetBytes((Get-HostBackupCanonicalHeader ([pscustomobject]$header)) + "`n")
      [void]$hmac.TransformBlock($canonical,0,$canonical.Length,$canonical,0)
      $stream = [IO.File]::OpenRead($cipherPath)
      try {
        $buffer = New-Object byte[] 65536
        while (($count=$stream.Read($buffer,0,$buffer.Length)) -gt 0) { [void]$hmac.TransformBlock($buffer,0,$count,$buffer,0) }
        [void]$hmac.TransformFinalBlock((New-Object byte[] 0),0,0)
      } finally { $stream.Dispose() }
      $header.authHmac = [Convert]::ToBase64String($hmac.Hash)
    } finally { $hmac.Dispose() }
    $headerBytes = [Text.Encoding]::UTF8.GetBytes(($header | ConvertTo-Json -Compress -Depth 5))
    if ($headerBytes.Length -gt 1MB) { throw 'Backup header is unexpectedly large.' }
    $output = [IO.File]::Open($EncryptedFile,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try {
      $writer = [IO.BinaryWriter]::new($output,[Text.Encoding]::UTF8,$true)
      try {
        $writer.Write([Text.Encoding]::ASCII.GetBytes('HRPROB01'))
        $writer.Write([int]$headerBytes.Length)
        $writer.Write($headerBytes)
      } finally { $writer.Dispose() }
      $cipher = [IO.File]::OpenRead($cipherPath)
      try { $cipher.CopyTo($output); $output.Flush($true) } finally { $cipher.Dispose() }
    } finally { $output.Dispose() }
  } finally {
    try { if ($null -ne $aes) { $aes.Dispose() } }
    finally {
      if ($null -ne $key) { [Array]::Clear($key,0,$key.Length) }
      if ($null -ne $iv) { [Array]::Clear($iv,0,$iv.Length) }
      if ($null -ne $entropy) { [Array]::Clear($entropy,0,$entropy.Length) }
      if ($null -ne $wrapped) { [Array]::Clear($wrapped,0,$wrapped.Length) }
      if ($null -ne $macKey) { [Array]::Clear($macKey,0,$macKey.Length) }
    }
  }
}

function Read-VerifiedHostBackup {
  param([Parameter(Mandatory)][string]$BackupFile,[Parameter(Mandatory)][string]$WorkDirectory,
    [Parameter(Mandatory)][string]$ExpectedVersion,[Parameter(Mandatory)][object]$Context)
  $sourceContainer = [IO.File]::OpenRead($BackupFile)
  try {
    $reader = [IO.BinaryReader]::new($sourceContainer,[Text.Encoding]::UTF8,$true)
    $magic = [Text.Encoding]::ASCII.GetString($reader.ReadBytes(8))
    if ($magic -cne 'HRPROB01') { throw 'Backup container signature is invalid.' }
    $headerLength = $reader.ReadInt32()
    if ($headerLength -lt 2 -or $headerLength -gt 1MB) { throw 'Backup header length is invalid.' }
    $headerBytes = $reader.ReadBytes($headerLength)
    if ($headerBytes.Length -ne $headerLength) { throw 'Backup header is truncated.' }
    $header = [Text.Encoding]::UTF8.GetString($headerBytes) | ConvertFrom-Json
    if ($header.format -cne 'HRProHostBackup/1' -or $header.product -cne 'HRProLebanonEnterprise') { throw 'Backup format or product is unsupported.' }
    if ([string]$header.machineId -cne $Context.MachineId) { throw 'Backup belongs to a different Windows host.' }
    if ([string]$header.version -cne $ExpectedVersion -or [string]$Context.Version -cne $ExpectedVersion) { throw 'Backup, expected, and installed host versions must match exactly.' }
    if ([string]$header.mode -cne $Context.Mode) { throw 'Backup installation mode does not match this host.' }
    $cipherPath = Join-Path $WorkDirectory 'payload.bin'
    $cipherOut = [IO.File]::Open($cipherPath,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try { $sourceContainer.CopyTo($cipherOut); $cipherOut.Flush($true) } finally { $cipherOut.Dispose() }
  } finally { $sourceContainer.Dispose() }
  if ((Get-FileSha256 $cipherPath) -cne ([string]$header.cipherSha256).ToLowerInvariant()) { throw 'Encrypted backup payload integrity check failed.' }
  $key = [Security.Cryptography.ProtectedData]::Unprotect(
    [Convert]::FromBase64String([string]$header.protectedKey),
    (Get-HostBackupEntropy $Context.MachineId),[Security.Cryptography.DataProtectionScope]::LocalMachine)
  if ($key.Length -ne 32) { [Array]::Clear($key,0,$key.Length); throw 'Backup key length is invalid.' }
  $macKey = $null
  try {
    $derive = [Security.Cryptography.HMACSHA256]::new($key)
    try { $macKey = $derive.ComputeHash([Text.Encoding]::UTF8.GetBytes('HRPro host backup authentication v1')) } finally { $derive.Dispose() }
    $hmac = [Security.Cryptography.HMACSHA256]::new($macKey)
    try {
      $unsigned = [ordered]@{
        format=[string]$header.format; product=[string]$header.product; machineId=[string]$header.machineId
        mode=[string]$header.mode; version=[string]$header.version; iv=[string]$header.iv
        protectedKey=[string]$header.protectedKey; cipherSha256=[string]$header.cipherSha256; plainSha256=[string]$header.plainSha256
      }
      $canonical = [Text.Encoding]::UTF8.GetBytes((Get-HostBackupCanonicalHeader ([pscustomobject]$unsigned)) + "`n")
      [void]$hmac.TransformBlock($canonical,0,$canonical.Length,$canonical,0)
      $cipher = [IO.File]::OpenRead($cipherPath)
      try {
        $buffer = New-Object byte[] 65536
        while (($count=$cipher.Read($buffer,0,$buffer.Length)) -gt 0) { [void]$hmac.TransformBlock($buffer,0,$count,$buffer,0) }
        [void]$hmac.TransformFinalBlock((New-Object byte[] 0),0,0)
      } finally { $cipher.Dispose() }
      $provided = [Convert]::FromBase64String([string]$header.authHmac)
      $expected = $hmac.Hash
      $difference = $provided.Length -bxor $expected.Length
      for ($i=0; $i -lt [Math]::Min($provided.Length,$expected.Length); $i++) {
        $difference = $difference -bor ($provided[$i] -bxor $expected[$i])
      }
      if ($difference -ne 0) {
        throw 'Backup authentication check failed.'
      }
    } finally { $hmac.Dispose() }
    $iv = [Convert]::FromBase64String([string]$header.iv)
    if ($iv.Length -ne 16) { throw 'Backup encryption IV is invalid.' }
    $zipPath = Join-Path $WorkDirectory 'payload.zip'
    $aes = [Security.Cryptography.Aes]::Create()
    $aes.KeySize=256; $aes.BlockSize=128; $aes.Mode=[Security.Cryptography.CipherMode]::CBC
    $aes.Padding=[Security.Cryptography.PaddingMode]::PKCS7; $aes.Key=$key; $aes.IV=$iv
    try {
      $source=[IO.File]::OpenRead($cipherPath)
      $target=[IO.File]::Open($zipPath,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
      try {
        $crypto=[Security.Cryptography.CryptoStream]::new($source,$aes.CreateDecryptor(),[Security.Cryptography.CryptoStreamMode]::Read)
        try { $crypto.CopyTo($target); $target.Flush($true) } finally { $crypto.Dispose() }
      } finally { $source.Dispose(); $target.Dispose() }
    } finally { $aes.Dispose() }
    if ((Get-FileSha256 $zipPath) -cne ([string]$header.plainSha256).ToLowerInvariant()) { throw 'Decrypted backup integrity check failed.' }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [IO.Compression.ZipFile]::OpenRead($zipPath)
    try {
      foreach ($entry in $archive.Entries) {
        $entryName = [string]$entry.FullName
        if ([IO.Path]::IsPathRooted($entryName) -or $entryName -match '(^|[/\\])\.\.([/\\]|$)' -or $entryName -match '^[A-Za-z]:') {
          throw 'Backup archive contains an unsafe path.'
        }
      }
    } finally { $archive.Dispose() }
    $payload = Join-Path $WorkDirectory 'payload'
    [IO.Compression.ZipFile]::ExtractToDirectory($zipPath,$payload)
    $manifestPath = Join-Path $payload 'backup-manifest.json'
    if (!(Test-Path -LiteralPath $manifestPath -PathType Leaf)) { throw 'Encrypted backup manifest is missing.' }
    $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
    if ($manifest.format -cne $header.format -or $manifest.product -cne 'HRProLebanonEnterprise' -or
        $manifest.database -cne 'hrpro' -or $manifest.machineId -cne $Context.MachineId -or
        $manifest.version -cne $ExpectedVersion -or $manifest.mode -cne $Context.Mode -or
        $manifest.installRoot -cne $Context.InstallRoot -or $manifest.dataRoot -cne $Context.DataRoot) {
      throw 'Encrypted manifest host, version, mode, or paths do not match the installed host.'
    }
    $seenPaths = @{}
    foreach ($item in $manifest.files) {
      $relative = [string]$item.path
      if ([IO.Path]::IsPathRooted($relative) -or $relative -match '(^|[\\/])\.\.([\\/]|$)') { throw 'Backup manifest contains an unsafe path.' }
      if ($seenPaths.ContainsKey($relative)) { throw 'Backup manifest contains duplicate file paths.' }
      $seenPaths[$relative] = $true
      $path = [IO.Path]::GetFullPath((Join-Path $payload $relative))
      if (!$path.StartsWith($payload + [IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase) -or
          !(Test-Path -LiteralPath $path -PathType Leaf)) { throw 'A manifest file is missing or outside the archive root.' }
      $file = Get-Item -LiteralPath $path
      if ([long]$file.Length -ne [long]$item.length -or (Get-FileSha256 $path) -cne ([string]$item.sha256).ToLowerInvariant()) {
        throw "Backup member integrity check failed: $relative"
      }
    }
    $requiredPaths = @('database/hrpro.dump','database/globals.sql','host/api.json','host/hrpro-host-install.marker',
      'host/tls/certificate.pem','host/tls/private-key.pem','host/secrets/api-password',
      'host/secrets/field-encryption-key','host/secrets/owner-password')
    $actual = @($manifest.files | ForEach-Object { [string]$_.path })
    if ($actual.Count -ne $requiredPaths.Count) { throw 'Backup manifest contains an unexpected or missing member.' }
    foreach ($required in $requiredPaths) { if ($required -notin $actual) { throw "Required backup member is absent: $required" } }
    $archive = [IO.Compression.ZipFile]::OpenRead($zipPath)
    try {
      $archiveFiles = @($archive.Entries | Where-Object { !$_.FullName.EndsWith('/') } | ForEach-Object { [string]$_.FullName })
      $expectedArchiveFiles = @($actual + 'backup-manifest.json')
      $archiveSet = (@($archiveFiles | Sort-Object) -join "`n")
      $expectedSet = (@($expectedArchiveFiles | Sort-Object) -join "`n")
      if ($archiveFiles.Count -ne $expectedArchiveFiles.Count -or
          $archiveSet -cne $expectedSet) {
        throw 'Backup archive members do not exactly match the hashed manifest.'
      }
    } finally { $archive.Dispose() }
    return [pscustomobject]@{ Header=$header; Manifest=$manifest; Payload=$payload; Cipher=$cipherPath }
  } finally {
    if ($null -ne $key) { [Array]::Clear($key,0,$key.Length) }
    if ($null -ne $macKey) { [Array]::Clear($macKey,0,$macKey.Length) }
  }
}
