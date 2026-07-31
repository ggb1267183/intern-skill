function Test-InternCredentialReference {
    param([AllowNull()][string]$Reference)

    if ([string]::IsNullOrWhiteSpace($Reference) -or $Reference.Length -gt 64 -or
        $Reference -cnotmatch '^[A-Za-z0-9](?:[A-Za-z0-9._-]{0,62}[A-Za-z0-9])?$' -or
        $Reference.Contains("..")) {
        return $false
    }
    $baseName = $Reference.Split('.')[0]
    if ($baseName -match '^(?i:CON|PRN|AUX|NUL|CLOCK\$|COM(?:[1-9]|[¹²³])|LPT(?:[1-9]|[¹²³]))$') {
        return $false
    }
    return $true
}

function Get-InternCredentialDefaultStoreDirectory {
    if ([string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        throw "凭据存储不可用。"
    }
    return Resolve-InternCredentialStoreDirectory ([System.IO.Path]::Combine(
        [string]$env:LOCALAPPDATA,
        "intern-skill",
        "credentials"
    ))
}

function Test-InternCredentialStorePathString {
    param([AllowNull()][string]$PathValue)

    if ([string]::IsNullOrWhiteSpace($PathValue) -or
        $PathValue.Contains('%') -or $PathValue.Contains('$') -or
        $PathValue.StartsWith("\\") -or $PathValue.StartsWith("//") -or
        $PathValue.StartsWith("\\?\") -or $PathValue.StartsWith("\\.\") -or
        $PathValue -cnotmatch '^[A-Za-z]:[\\/]') {
        return $false
    }
    foreach ($segment in @($PathValue.Substring(3) -split '[\\/]')) {
        if ([string]::IsNullOrWhiteSpace($segment) -or $segment -eq "." -or $segment -eq "..") {
            return $false
        }
        if ($segment -match '[\x00-\x1F:<>|?*"]' -or $segment.EndsWith(".") -or $segment.EndsWith(" ")) {
            return $false
        }
        $baseName = $segment.Split('.')[0]
        if ($baseName -match '^(?i:CON|PRN|AUX|NUL|CLOCK\$|COM(?:[1-9]|[¹²³])|LPT(?:[1-9]|[¹²³]))$' -or
            [string]::Equals($segment, ".git", [System.StringComparison]::OrdinalIgnoreCase)) {
            return $false
        }
    }
    return $true
}

function Resolve-InternCredentialStoreDirectory {
    param([AllowNull()][string]$StoreDirectory)

    if ([string]::IsNullOrWhiteSpace($StoreDirectory)) {
        return Get-InternCredentialDefaultStoreDirectory
    }
    if (-not (Test-InternCredentialStorePathString $StoreDirectory)) {
        throw "凭据存储不可用。"
    }
    try {
        $fullPath = [System.IO.Path]::GetFullPath($StoreDirectory)
    } catch {
        throw "凭据存储不可用。"
    }
    if (-not [System.IO.Path]::IsPathRooted($fullPath)) {
        throw "凭据存储不可用。"
    }
    $root = [System.IO.Path]::GetPathRoot($fullPath)
    if ($fullPath.Equals($root, [System.StringComparison]::OrdinalIgnoreCase)) {
        return $fullPath
    }
    return $fullPath.TrimEnd('\', '/')
}

function Test-InternCredentialStoreDirectorySafety {
    param([string]$StoreDirectory)

    if (-not (Test-InternCredentialStorePathString $StoreDirectory)) {
        return $false
    }
    try {
        $fullPath = [System.IO.Path]::GetFullPath($StoreDirectory).TrimEnd('\', '/')
        $root = [System.IO.Path]::GetPathRoot($fullPath)
        $drive = New-Object System.IO.DriveInfo($root)
        if (@(
            [System.IO.DriveType]::Fixed,
            [System.IO.DriveType]::Removable,
            [System.IO.DriveType]::Ram
        ) -notcontains $drive.DriveType) {
            return $false
        }

        $safeDirectories = New-Object 'System.Collections.Generic.List[string]'
        $rootItem = Get-Item -LiteralPath $root -Force -ErrorAction Stop
        if (($rootItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0 -or
            ($rootItem.PSObject.Properties["LinkType"] -and -not [string]::IsNullOrWhiteSpace([string]$rootItem.LinkType)) -or
            -not $rootItem.PSIsContainer) {
            return $false
        }
        [void]$safeDirectories.Add($root)

        $relative = $fullPath.Substring($root.Length)
        $probe = $root
        foreach ($segment in @($relative -split '[\\/]' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })) {
            $probe = [System.IO.Path]::Combine($probe, [string]$segment)
            if (-not [System.IO.Directory]::Exists($probe) -and -not [System.IO.File]::Exists($probe)) {
                break
            }
            $item = Get-Item -LiteralPath $probe -Force -ErrorAction Stop
            if (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0 -or
                ($item.PSObject.Properties["LinkType"] -and -not [string]::IsNullOrWhiteSpace([string]$item.LinkType))) {
                return $false
            }
            if (-not $item.PSIsContainer) {
                return $false
            }
            [void]$safeDirectories.Add($item.FullName.TrimEnd('\', '/'))
        }

        # Only probe repository markers after every existing root-to-leaf component
        # has been proven to be an ordinary directory. This avoids traversing a
        # reparse-backed ancestor merely to look for a child named .git.
        foreach ($safeDirectory in $safeDirectories) {
            $gitMarker = [System.IO.Path]::Combine([string]$safeDirectory, ".git")
            if ([System.IO.Directory]::Exists($gitMarker) -or [System.IO.File]::Exists($gitMarker)) {
                return $false
            }
        }
        return $true
    } catch {
        return $false
    }
}

function Initialize-InternCredentialStoreDirectoryForWrite {
    param([AllowNull()][string]$StoreDirectory = $null)

    $directory = Resolve-InternCredentialStoreDirectory $StoreDirectory
    if (-not (Test-InternCredentialStoreDirectorySafety $directory)) {
        throw "凭据存储不可用。"
    }
    try {
        [void][System.IO.Directory]::CreateDirectory($directory)
    } catch {
        throw "凭据存储不可用。"
    }
    if (-not (Test-InternCredentialStoreDirectorySafety $directory) -or
        -not [System.IO.Directory]::Exists($directory)) {
        throw "凭据存储不可用。"
    }
    return $directory
}

function Test-InternCredentialFileSafety {
    param(
        [string]$Path,
        [string]$StoreDirectory,
        [bool]$RequireExisting = $false
    )

    if (-not (Test-InternCredentialStoreDirectorySafety $StoreDirectory)) {
        return $false
    }
    try {
        $fullPath = [System.IO.Path]::GetFullPath($Path)
        $directory = [System.IO.Path]::GetFullPath($StoreDirectory).TrimEnd('\', '/')
        if (-not $fullPath.StartsWith($directory + [System.IO.Path]::DirectorySeparatorChar, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $false
        }
        $exists = [System.IO.File]::Exists($fullPath)
        if ($RequireExisting -and -not $exists) {
            return $false
        }
        if ($exists) {
            $item = Get-Item -LiteralPath $fullPath -Force -ErrorAction Stop
            if (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0 -or
                ($item.PSObject.Properties["LinkType"] -and -not [string]::IsNullOrWhiteSpace([string]$item.LinkType))) {
                return $false
            }
        } elseif ([System.IO.Directory]::Exists($fullPath)) {
            return $false
        }
        return $true
    } catch {
        return $false
    }
}

function Get-InternCredentialFilePath {
    param(
        [Parameter(Mandatory = $true)][string]$Reference,
        [AllowNull()][string]$StoreDirectory = $null
    )

    if (-not (Test-InternCredentialReference $Reference)) {
        throw "凭据引用无效。"
    }
    $directory = Resolve-InternCredentialStoreDirectory $StoreDirectory
    return [System.IO.Path]::Combine($directory, $Reference + ".dpapi.json")
}

function Get-InternCredentialExactProperty {
    param(
        [AllowNull()]$InputObject,
        [string]$Name
    )

    if ($null -eq $InputObject -or [string]::IsNullOrWhiteSpace($Name)) {
        return [pscustomobject]@{ found = $false; value = $null }
    }
    if ($InputObject -is [System.Collections.IDictionary]) {
        foreach ($key in $InputObject.Keys) {
            if (($key -is [string]) -and [string]$key -ceq $Name) {
                return [pscustomobject]@{ found = $true; value = $InputObject[$key] }
            }
        }
        return [pscustomobject]@{ found = $false; value = $null }
    }
    foreach ($property in $InputObject.PSObject.Properties) {
        if ($property.Name -ceq $Name) {
            return [pscustomobject]@{ found = $true; value = $property.Value }
        }
    }
    return [pscustomobject]@{ found = $false; value = $null }
}

function Get-InternCredentialPropertyNames {
    param([AllowNull()]$InputObject)

    if ($null -eq $InputObject) {
        return @()
    }
    $names = New-Object System.Collections.Generic.List[string]
    if ($InputObject -is [System.Collections.IDictionary]) {
        foreach ($key in $InputObject.Keys) {
            if (-not ($key -is [string])) {
                return @()
            }
            [void]$names.Add([string]$key)
        }
        return @($names.ToArray())
    }
    foreach ($property in $InputObject.PSObject.Properties) {
        if ($property.MemberType -in @(
                [System.Management.Automation.PSMemberTypes]::NoteProperty,
                [System.Management.Automation.PSMemberTypes]::Property,
                [System.Management.Automation.PSMemberTypes]::AliasProperty,
                [System.Management.Automation.PSMemberTypes]::ScriptProperty,
                [System.Management.Automation.PSMemberTypes]::CodeProperty
            )) {
            [void]$names.Add([string]$property.Name)
        }
    }
    return @($names.ToArray())
}

function Test-InternCredentialExactProperties {
    param(
        [AllowNull()]$InputObject,
        [string[]]$Expected
    )

    if ($null -eq $InputObject -or $null -eq $Expected) {
        return $false
    }
    $actual = @(Get-InternCredentialPropertyNames $InputObject)
    if ($actual.Count -ne $Expected.Count) {
        return $false
    }
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
    foreach ($name in $actual) {
        if (-not $seen.Add($name)) {
            return $false
        }
        $matched = $false
        foreach ($expectedName in $Expected) {
            if ($name -ceq $expectedName) {
                $matched = $true
                break
            }
        }
        if (-not $matched) {
            return $false
        }
    }
    return $true
}

function Test-InternCredentialJsonObjectKeys {
    param([AllowNull()][string]$Json)

    if ([string]::IsNullOrWhiteSpace($Json)) {
        return $false
    }
    $stack = New-Object System.Collections.Generic.List[object]
    $inString = $false
    $escaped = $false
    $stringStart = -1
    $stringDepth = 0

    for ($index = 0; $index -lt $Json.Length; $index++) {
        $character = $Json[$index]
        if ($inString) {
            if ($escaped) {
                $escaped = $false
                continue
            }
            if ($character -eq '\') {
                $escaped = $true
                continue
            }
            if ($character -ne '"') {
                continue
            }
            $rawString = $Json.Substring($stringStart, $index - $stringStart)
            $inString = $false
            $lookAhead = $index + 1
            while ($lookAhead -lt $Json.Length -and [char]::IsWhiteSpace($Json[$lookAhead])) {
                $lookAhead++
            }
            if ($lookAhead -lt $Json.Length -and $Json[$lookAhead] -eq ':' -and
                $stack.Count -gt 0 -and $stringDepth -eq $stack.Count -and
                $stack[$stack.Count - 1].kind -eq "object") {
                if ($rawString.IndexOf('\') -ge 0 -or $stack[$stack.Count - 1].names.Contains($rawString)) {
                    return $false
                }
                [void]$stack[$stack.Count - 1].names.Add($rawString)
            }
            continue
        }
        switch ($character) {
            '"' {
                $inString = $true
                $escaped = $false
                $stringStart = $index + 1
                $stringDepth = $stack.Count
            }
            '{' {
                [void]$stack.Add([pscustomobject]@{
                    kind = "object"
                    names = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
                })
            }
            '[' {
                [void]$stack.Add([pscustomobject]@{ kind = "array"; names = $null })
            }
            '}' {
                if ($stack.Count -eq 0 -or $stack[$stack.Count - 1].kind -ne "object") {
                    return $false
                }
                $stack.RemoveAt($stack.Count - 1)
            }
            ']' {
                if ($stack.Count -eq 0 -or $stack[$stack.Count - 1].kind -ne "array") {
                    return $false
                }
                $stack.RemoveAt($stack.Count - 1)
            }
        }
    }
    return (-not $inString -and -not $escaped -and $stack.Count -eq 0)
}

function ConvertFrom-InternCredentialStrictJson {
    param([AllowNull()][string]$Json)

    if ([string]::IsNullOrWhiteSpace($Json) -or $Json.Length -gt 65536 -or
        -not (Test-InternCredentialJsonObjectKeys $Json)) {
        return [pscustomobject]@{ valid = $false; value = $null }
    }
    try {
        $value = $Json | ConvertFrom-Json -ErrorAction Stop
    } catch {
        return [pscustomobject]@{ valid = $false; value = $null }
    }
    if ($null -eq $value -or -not ($value -is [pscustomobject])) {
        return [pscustomobject]@{ valid = $false; value = $null }
    }
    return [pscustomobject]@{ valid = $true; value = $value }
}

function Get-InternCredentialEntropy {
    param(
        [Parameter(Mandatory = $true)][string]$Reference,
        [Parameter(Mandatory = $true)][string]$Kind,
        [Parameter(Mandatory = $true)][int]$SchemaVersion
    )
    $encoding = New-Object System.Text.UTF8Encoding($false, $true)
    return ,$encoding.GetBytes("intern-skill:v0.11.0:windows-dpapi-current-user`0$SchemaVersion`0$Kind`0$Reference")
}

function Test-InternCredentialSecretText {
    param([AllowNull()][string]$Text)

    if ([string]::IsNullOrWhiteSpace($Text) -or $Text.Length -gt 8192) {
        return $false
    }
    foreach ($character in $Text.ToCharArray()) {
        $value = [int][char]$character
        if ($value -le 32 -or ($value -ge 127 -and $value -le 159) -or
            $value -in @(0x061C, 0x200E, 0x200F, 0x2028, 0x2029, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E, 0x2066, 0x2067, 0x2068, 0x2069, 0xFEFF)) {
            return $false
        }
    }
    return $true
}

function Test-InternCredentialVisibleAsciiSecret {
    param([AllowNull()][string]$Text)

    if (-not (Test-InternCredentialSecretText $Text)) { return $false }
    foreach ($character in $Text.ToCharArray()) {
        $value = [int][char]$character
        if ($value -lt 33 -or $value -gt 126) { return $false }
    }
    return $true
}

function ConvertTo-InternCredentialScopeArray {
    param([AllowNull()][object]$Value)

    $raw = New-Object System.Collections.Generic.List[string]
    if ($Value -is [string]) {
        foreach ($item in @(([string]$Value) -split ' ')) {
            if (-not [string]::IsNullOrWhiteSpace($item)) { [void]$raw.Add($item) }
        }
    } elseif ($Value -is [System.Array]) {
        foreach ($item in @($Value)) {
            if (-not ($item -is [string]) -or [string]::IsNullOrWhiteSpace([string]$item)) { throw "invalid" }
            [void]$raw.Add([string]$item)
        }
    } else {
        throw "invalid"
    }
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
    $result = New-Object System.Collections.Generic.List[string]
    foreach ($scope in @($raw.ToArray() | Sort-Object)) {
        if ($scope -cnotmatch '^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$' -or -not $seen.Add($scope)) { throw "invalid" }
        [void]$result.Add($scope)
    }
    if ($result.Count -lt 1 -or $result.Count -gt 128) { throw "invalid" }
    return [string[]]$result.ToArray()
}

function Test-InternCredentialInstanceId {
    param([AllowNull()][object]$Value)
    if (-not ($Value -is [string])) { return $false }
    $parsed = [guid]::Empty
    return [bool]([guid]::TryParseExact([string]$Value, "N", [ref]$parsed) -and $parsed -ne [guid]::Empty)
}

function Test-InternCredentialIdentifierText {
    param([AllowNull()][object]$Value, [string]$Pattern)
    return [bool]($Value -is [string] -and -not [string]::IsNullOrWhiteSpace([string]$Value) -and
        ([string]$Value).Length -le 256 -and [string]$Value -cmatch $Pattern)
}

function Initialize-InternCredentialDpapiType {
    if ($null -ne ("System.Security.Cryptography.ProtectedData" -as [type]) -and
        $null -ne ("System.Security.Cryptography.DataProtectionScope" -as [type])) {
        return $true
    }
    try {
        Add-Type -AssemblyName System.Security -ErrorAction Stop
    } catch {
        throw "Windows 当前用户 DPAPI 不可用。"
    }
    if ($null -eq ("System.Security.Cryptography.ProtectedData" -as [type]) -or
        $null -eq ("System.Security.Cryptography.DataProtectionScope" -as [type])) {
        throw "Windows 当前用户 DPAPI 不可用。"
    }
    return $true
}

function ConvertFrom-InternCredentialSecureString {
    param([Parameter(Mandatory = $true)][System.Security.SecureString]$SecureValue)

    $bstr = [IntPtr]::Zero
    try {
        $bstr = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($SecureValue)
        return [System.Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
    } finally {
        if ($bstr -ne [IntPtr]::Zero) {
            [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
        }
    }
}

function Protect-InternCredentialPayload {
    param(
        [Parameter(Mandatory = $true)]$Payload,
        [Parameter(Mandatory = $true)][string]$Reference,
        [Parameter(Mandatory = $true)][string]$Kind,
        [int]$SchemaVersion = 2
    )

    $plainBytes = $null
    $entropy = $null
    $protectedBytes = $null
    try {
        [void](Initialize-InternCredentialDpapiType)
        $json = $Payload | ConvertTo-Json -Depth 5 -Compress
        $encoding = New-Object System.Text.UTF8Encoding($false, $true)
        $plainBytes = $encoding.GetBytes($json)
        $entropy = Get-InternCredentialEntropy -Reference $Reference -Kind $Kind -SchemaVersion $SchemaVersion
        $protectedBytes = [System.Security.Cryptography.ProtectedData]::Protect(
            $plainBytes,
            $entropy,
            [System.Security.Cryptography.DataProtectionScope]::CurrentUser
        )
        return [Convert]::ToBase64String($protectedBytes)
    } catch {
        throw "凭据保护失败。"
    } finally {
        $json = $null
        if ($null -ne $plainBytes) {
            [Array]::Clear($plainBytes, 0, $plainBytes.Length)
        }
        if ($null -ne $entropy) {
            [Array]::Clear($entropy, 0, $entropy.Length)
        }
        if ($null -ne $protectedBytes) {
            [Array]::Clear($protectedBytes, 0, $protectedBytes.Length)
        }
    }
}

function Initialize-InternCredentialAtomicMoveType {
    if ($null -ne ("InternSkillCredentialAtomicFileV011" -as [type]) -and
        $null -ne ("InternSkillCredentialAtomicHandleV011" -as [type])) {
        return $true
    }
    $typeDefinition = @"
using System;
using System.IO;
using Microsoft.Win32.SafeHandles;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;

public static class InternSkillCredentialAtomicFileV011
{
    internal const uint GenericRead = 0x80000000;
    internal const uint GenericWrite = 0x40000000;
    internal const uint DeleteAccess = 0x00010000;
    internal const uint ShareRead = 0x00000001;
    internal const uint ShareWrite = 0x00000002;
    internal const uint ShareDelete = 0x00000004;
    internal const uint CreateNew = 1;
    internal const uint OpenExisting = 3;
    internal const uint FileAttributeNormal = 0x00000080;
    internal const uint FileFlagOpenReparsePoint = 0x00200000;
    internal const uint FileFlagWriteThrough = 0x80000000;
    internal const uint ReparsePointAttribute = 0x00000400;
    internal const uint DirectoryAttribute = 0x00000010;
    internal const int FileRenameInfo = 3;
    internal const int FileDispositionInfo = 4;

    [StructLayout(LayoutKind.Sequential)]
    public struct FILETIME
    {
        public uint LowDateTime;
        public uint HighDateTime;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct BY_HANDLE_FILE_INFORMATION
    {
        public uint FileAttributes;
        public FILETIME CreationTime;
        public FILETIME LastAccessTime;
        public FILETIME LastWriteTime;
        public uint VolumeSerialNumber;
        public uint FileSizeHigh;
        public uint FileSizeLow;
        public uint NumberOfLinks;
        public uint FileIndexHigh;
        public uint FileIndexLow;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct FILE_DISPOSITION_INFO
    {
        [MarshalAs(UnmanagedType.Bool)]
        public bool DeleteFile;
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern bool MoveFileEx(string existingFileName, string newFileName, int flags);

    [DllImport("kernel32.dll", SetLastError = true)]
    internal static extern bool GetFileInformationByHandle(
        SafeFileHandle fileHandle,
        out BY_HANDLE_FILE_INFORMATION fileInformation
    );

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    internal static extern SafeFileHandle CreateFile(
        string fileName,
        uint desiredAccess,
        uint shareMode,
        IntPtr securityAttributes,
        uint creationDisposition,
        uint flagsAndAttributes,
        IntPtr templateFile
    );

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool SetFileInformationByHandle(
        SafeFileHandle fileHandle,
        int fileInformationClass,
        ref FILE_DISPOSITION_INFO fileInformation,
        uint bufferSize
    );

    [DllImport("kernel32.dll", EntryPoint = "SetFileInformationByHandle", SetLastError = true)]
    internal static extern bool SetFileInformationByHandleBuffer(
        SafeFileHandle fileHandle,
        int fileInformationClass,
        IntPtr fileInformation,
        uint bufferSize
    );

    internal static string FormatIdentity(BY_HANDLE_FILE_INFORMATION information)
    {
        ulong fileIndex = ((ulong)information.FileIndexHigh << 32) | information.FileIndexLow;
        return information.VolumeSerialNumber.ToString("X8") + ":" + fileIndex.ToString("X16");
    }

    public static string GetFileIdentity(SafeFileHandle fileHandle)
    {
        if (fileHandle == null || fileHandle.IsInvalid || fileHandle.IsClosed)
        {
            throw new InvalidOperationException("File handle is unavailable.");
        }
        BY_HANDLE_FILE_INFORMATION information;
        if (!GetFileInformationByHandle(fileHandle, out information))
        {
            throw new InvalidOperationException("File identity is unavailable.");
        }
        return FormatIdentity(information);
    }

    public static InternSkillCredentialAtomicHandleV011 CreateNewHandle(string path)
    {
        return InternSkillCredentialAtomicHandleV011.OpenCreateNew(path);
    }

    public static bool DeleteOrdinaryFileIfIdentityMatches(string path, string expectedIdentity)
    {
        const uint DELETE_ACCESS = 0x00010000;
        const uint FILE_READ_ATTRIBUTES = 0x00000080;
        const uint OPEN_EXISTING = 3;
        const uint FILE_FLAG_OPEN_REPARSE_POINT = 0x00200000;
        const uint FILE_ATTRIBUTE_REPARSE_POINT = 0x00000400;
        const int FILE_DISPOSITION_INFO_CLASS = 4;

        if (String.IsNullOrEmpty(path) || String.IsNullOrEmpty(expectedIdentity))
        {
            return false;
        }
        using (SafeFileHandle handle = CreateFile(
            path,
            DELETE_ACCESS | FILE_READ_ATTRIBUTES,
            0,
            IntPtr.Zero,
            OPEN_EXISTING,
            FILE_FLAG_OPEN_REPARSE_POINT,
            IntPtr.Zero))
        {
            if (handle == null || handle.IsInvalid)
            {
                return false;
            }
            BY_HANDLE_FILE_INFORMATION information;
            if (!GetFileInformationByHandle(handle, out information) ||
                (information.FileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) != 0 ||
                information.NumberOfLinks != 1 ||
                !String.Equals(FormatIdentity(information), expectedIdentity, StringComparison.Ordinal))
            {
                return false;
            }
            FILE_DISPOSITION_INFO disposition = new FILE_DISPOSITION_INFO();
            disposition.DeleteFile = true;
            return SetFileInformationByHandle(
                handle,
                FILE_DISPOSITION_INFO_CLASS,
                ref disposition,
                (uint)Marshal.SizeOf(typeof(FILE_DISPOSITION_INFO))
            );
        }
    }
}

public sealed class InternSkillCredentialAtomicHandleV011 : IDisposable
{
    private SafeFileHandle handle;
    private FileStream stream;
    private InternSkillCredentialAtomicFileV011.BY_HANDLE_FILE_INFORMATION originalInformation;
    private bool disposed;

    private InternSkillCredentialAtomicHandleV011(
        string path,
        SafeFileHandle safeHandle,
        FileStream fileStream,
        InternSkillCredentialAtomicFileV011.BY_HANDLE_FILE_INFORMATION information
    )
    {
        Path = path;
        handle = safeHandle;
        stream = fileStream;
        originalInformation = information;
    }

    public string Path { get; private set; }

    internal static InternSkillCredentialAtomicHandleV011 OpenCreateNew(string path)
    {
        if (String.IsNullOrWhiteSpace(path))
        {
            return null;
        }
        SafeFileHandle safeHandle = InternSkillCredentialAtomicFileV011.CreateFile(
            path,
            InternSkillCredentialAtomicFileV011.GenericRead |
                InternSkillCredentialAtomicFileV011.GenericWrite |
                InternSkillCredentialAtomicFileV011.DeleteAccess,
            InternSkillCredentialAtomicFileV011.ShareRead,
            IntPtr.Zero,
            InternSkillCredentialAtomicFileV011.CreateNew,
            InternSkillCredentialAtomicFileV011.FileAttributeNormal |
                InternSkillCredentialAtomicFileV011.FileFlagOpenReparsePoint |
                InternSkillCredentialAtomicFileV011.FileFlagWriteThrough,
            IntPtr.Zero
        );
        if (safeHandle == null || safeHandle.IsInvalid)
        {
            if (safeHandle != null) { safeHandle.Dispose(); }
            return null;
        }
        InternSkillCredentialAtomicFileV011.BY_HANDLE_FILE_INFORMATION information;
        if (!InternSkillCredentialAtomicFileV011.GetFileInformationByHandle(safeHandle, out information))
        {
            safeHandle.Dispose();
            return null;
        }
        try
        {
            FileStream fileStream = new FileStream(safeHandle, FileAccess.ReadWrite, 4096, false);
            return new InternSkillCredentialAtomicHandleV011(path, safeHandle, fileStream, information);
        }
        catch
        {
            safeHandle.Dispose();
            return null;
        }
    }

    public bool IsSafeRegularSingleLink()
    {
        if (disposed) { return false; }
        InternSkillCredentialAtomicFileV011.BY_HANDLE_FILE_INFORMATION current;
        if (!InternSkillCredentialAtomicFileV011.GetFileInformationByHandle(handle, out current))
        {
            return false;
        }
        return IsSafeInformation(current) && SameIdentity(originalInformation, current);
    }

    public string GetIdentity()
    {
        if (!IsSafeRegularSingleLink()) { return null; }
        return InternSkillCredentialAtomicFileV011.FormatIdentity(originalInformation);
    }

    public bool WriteAll(byte[] bytes)
    {
        if (disposed || bytes == null || !stream.CanWrite || !IsSafeRegularSingleLink())
        {
            return false;
        }
        try
        {
            stream.Position = 0;
            stream.SetLength(0);
            stream.Write(bytes, 0, bytes.Length);
            stream.Flush(true);
            stream.Position = 0;
            return MatchesBytes(bytes);
        }
        catch { return false; }
    }

    public bool Rename(string destinationPath, bool replaceExisting)
    {
        if (disposed || String.IsNullOrWhiteSpace(destinationPath) || !IsSafeRegularSingleLink())
        {
            return false;
        }
        byte[] nameBytes = Encoding.Unicode.GetBytes(destinationPath);
        int rootOffset = IntPtr.Size == 8 ? 8 : 4;
        int lengthOffset = rootOffset + IntPtr.Size;
        int nameOffset = lengthOffset + 4;
        int size = nameOffset + nameBytes.Length + 2;
        IntPtr buffer = Marshal.AllocHGlobal(size);
        try
        {
            for (int index = 0; index < size; index++) { Marshal.WriteByte(buffer, index, 0); }
            Marshal.WriteByte(buffer, 0, replaceExisting ? (byte)1 : (byte)0);
            Marshal.WriteIntPtr(buffer, rootOffset, IntPtr.Zero);
            Marshal.WriteInt32(buffer, lengthOffset, nameBytes.Length);
            Marshal.Copy(nameBytes, 0, IntPtr.Add(buffer, nameOffset), nameBytes.Length);
            if (!InternSkillCredentialAtomicFileV011.SetFileInformationByHandleBuffer(
                    handle,
                    InternSkillCredentialAtomicFileV011.FileRenameInfo,
                    buffer,
                    (uint)size
                ))
            {
                return false;
            }
            stream.Flush(true);
            Path = destinationPath;
            return IsSafeRegularSingleLink();
        }
        finally { Marshal.FreeHGlobal(buffer); }
    }

    public bool MatchesPath(string path)
    {
        InternSkillCredentialAtomicFileV011.BY_HANDLE_FILE_INFORMATION current;
        SafeFileHandle comparison = OpenComparison(path, out current);
        if (comparison == null) { return false; }
        try
        {
            return IsSafeInformation(current) && SameIdentity(originalInformation, current) && IsSafeRegularSingleLink();
        }
        finally { comparison.Dispose(); }
    }

    public bool MatchesPathAndBytes(string path, byte[] expected)
    {
        if (disposed || expected == null) { return false; }
        InternSkillCredentialAtomicFileV011.BY_HANDLE_FILE_INFORMATION current;
        SafeFileHandle comparison = OpenComparison(path, out current);
        if (comparison == null) { return false; }
        try
        {
            if (!IsSafeInformation(current) || !SameIdentity(originalInformation, current) || !IsSafeRegularSingleLink())
            {
                return false;
            }
            using (FileStream verification = new FileStream(comparison, FileAccess.Read, 4096, false))
            {
                comparison = null;
                return StreamMatches(verification, expected);
            }
        }
        finally { if (comparison != null) { comparison.Dispose(); } }
    }

    public bool MatchesBytes(byte[] expected)
    {
        if (disposed || expected == null || !stream.CanRead || !IsSafeRegularSingleLink())
        {
            return false;
        }
        try
        {
            bool matches = StreamMatches(stream, expected);
            stream.Position = 0;
            return matches && IsSafeRegularSingleLink();
        }
        catch { return false; }
    }

    public bool MarkDelete()
    {
        if (disposed || !IsSafeRegularSingleLink()) { return false; }
        IntPtr buffer = Marshal.AllocHGlobal(1);
        try
        {
            Marshal.WriteByte(buffer, 0, 1);
            return InternSkillCredentialAtomicFileV011.SetFileInformationByHandleBuffer(
                handle,
                InternSkillCredentialAtomicFileV011.FileDispositionInfo,
                buffer,
                1
            );
        }
        finally { Marshal.FreeHGlobal(buffer); }
    }

    public void Dispose()
    {
        if (disposed) { return; }
        disposed = true;
        if (stream != null) { stream.Dispose(); stream = null; }
        handle = null;
    }

    private SafeFileHandle OpenComparison(
        string path,
        out InternSkillCredentialAtomicFileV011.BY_HANDLE_FILE_INFORMATION information
    )
    {
        information = new InternSkillCredentialAtomicFileV011.BY_HANDLE_FILE_INFORMATION();
        if (disposed || String.IsNullOrWhiteSpace(path)) { return null; }
        SafeFileHandle comparison = InternSkillCredentialAtomicFileV011.CreateFile(
            path,
            InternSkillCredentialAtomicFileV011.GenericRead,
            InternSkillCredentialAtomicFileV011.ShareRead |
                InternSkillCredentialAtomicFileV011.ShareWrite |
                InternSkillCredentialAtomicFileV011.ShareDelete,
            IntPtr.Zero,
            InternSkillCredentialAtomicFileV011.OpenExisting,
            InternSkillCredentialAtomicFileV011.FileAttributeNormal |
                InternSkillCredentialAtomicFileV011.FileFlagOpenReparsePoint,
            IntPtr.Zero
        );
        if (comparison == null || comparison.IsInvalid)
        {
            if (comparison != null) { comparison.Dispose(); }
            return null;
        }
        if (!InternSkillCredentialAtomicFileV011.GetFileInformationByHandle(comparison, out information))
        {
            comparison.Dispose();
            return null;
        }
        return comparison;
    }

    private static bool StreamMatches(Stream source, byte[] expected)
    {
        if (source.Length != expected.Length) { return false; }
        source.Position = 0;
        using (SHA256 hash = SHA256.Create())
        {
            byte[] actualHash = hash.ComputeHash(source);
            byte[] expectedHash = hash.ComputeHash(expected);
            if (actualHash.Length != expectedHash.Length) { return false; }
            for (int index = 0; index < actualHash.Length; index++)
            {
                if (actualHash[index] != expectedHash[index]) { return false; }
            }
        }
        return true;
    }

    private static bool IsSafeInformation(InternSkillCredentialAtomicFileV011.BY_HANDLE_FILE_INFORMATION information)
    {
        return information.NumberOfLinks == 1 &&
            (information.FileAttributes & InternSkillCredentialAtomicFileV011.ReparsePointAttribute) == 0 &&
            (information.FileAttributes & InternSkillCredentialAtomicFileV011.DirectoryAttribute) == 0;
    }

    private static bool SameIdentity(
        InternSkillCredentialAtomicFileV011.BY_HANDLE_FILE_INFORMATION left,
        InternSkillCredentialAtomicFileV011.BY_HANDLE_FILE_INFORMATION right
    )
    {
        return left.VolumeSerialNumber == right.VolumeSerialNumber &&
            left.FileIndexHigh == right.FileIndexHigh &&
            left.FileIndexLow == right.FileIndexLow;
    }
}
"@
    try {
        Add-Type -TypeDefinition $typeDefinition -ErrorAction Stop
    } catch {
        throw "凭据原子写入不可用。"
    }
    if ($null -eq ("InternSkillCredentialAtomicFileV011" -as [type]) -or
        $null -eq ("InternSkillCredentialAtomicHandleV011" -as [type])) {
        throw "凭据原子写入不可用。"
    }
    return $true
}

function Move-InternCredentialFileAtomic {
    param(
        [Parameter(Mandatory = $true)][string]$SourcePath,
        [Parameter(Mandatory = $true)][string]$DestinationPath,
        [switch]$ReplaceExisting
    )

    [void](Initialize-InternCredentialAtomicMoveType)
    if ($null -ne $script:InternCredentialAtomicWriteHandle) {
        try {
            if (-not [string]::Equals(
                    [string]$script:InternCredentialAtomicWriteHandle.Path,
                    $SourcePath,
                    [System.StringComparison]::OrdinalIgnoreCase
                ) -or
                -not [bool]$script:InternCredentialAtomicWriteHandle.Rename(
                $DestinationPath,
                [bool]$ReplaceExisting
            )) {
                throw "invalid"
            }
            return $true
        } catch {
            throw "凭据原子写入失败。"
        }
    }
    $flags = 8
    if ($ReplaceExisting) {
        $flags = $flags -bor 1
    }
    try {
        $moved = [InternSkillCredentialAtomicFileV011]::MoveFileEx(
            $SourcePath,
            $DestinationPath,
            $flags
        )
    } catch {
        throw "凭据原子写入失败。"
    }
    if (-not $moved) {
        throw "凭据原子写入失败。"
    }
    return $true
}

function Open-InternCredentialAtomicWriteHandle {
    param([Parameter(Mandatory = $true)][string]$Path)

    [void](Initialize-InternCredentialAtomicMoveType)
    try {
        return [InternSkillCredentialAtomicFileV011]::CreateNewHandle($Path)
    } catch {
        return $null
    }
}

function Get-InternCredentialByteHash {
    param([Parameter(Mandatory = $true)][byte[]]$Bytes)

    $algorithm = $null
    $hashBytes = $null
    try {
        $algorithm = [System.Security.Cryptography.SHA256]::Create()
        $hashBytes = $algorithm.ComputeHash($Bytes)
        return [System.BitConverter]::ToString($hashBytes).Replace("-", "")
    } finally {
        if ($null -ne $hashBytes) {
            [Array]::Clear($hashBytes, 0, $hashBytes.Length)
        }
        if ($null -ne $algorithm) {
            $algorithm.Dispose()
        }
    }
}

function Get-InternCredentialOpenFileEvidence {
    param([Parameter(Mandatory = $true)][System.IO.FileStream]$Stream)

    $algorithm = $null
    $hashBytes = $null
    try {
        [void](Initialize-InternCredentialAtomicMoveType)
        $identity = [InternSkillCredentialAtomicFileV011]::GetFileIdentity($Stream.SafeFileHandle)
        $length = [long]$Stream.Length
        $Stream.Position = 0
        $algorithm = [System.Security.Cryptography.SHA256]::Create()
        $hashBytes = $algorithm.ComputeHash($Stream)
        return [pscustomobject][ordered]@{
            identity = $identity
            length = $length
            sha256 = [System.BitConverter]::ToString($hashBytes).Replace("-", "")
        }
    } finally {
        if ($null -ne $hashBytes) {
            [Array]::Clear($hashBytes, 0, $hashBytes.Length)
        }
        if ($null -ne $algorithm) {
            $algorithm.Dispose()
        }
    }
}

function Get-InternCredentialFileEvidence {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$StoreDirectory
    )

    $evidenceStream = $null
    try {
        if (-not (Test-InternCredentialFileSafety $Path $StoreDirectory $true)) {
            throw "invalid"
        }
        $evidenceStream = New-Object System.IO.FileStream(
            $Path,
            [System.IO.FileMode]::Open,
            [System.IO.FileAccess]::Read,
            [System.IO.FileShare]::None
        )
        if (-not (Test-InternCredentialFileSafety $Path $StoreDirectory $true)) {
            throw "invalid"
        }
        return Get-InternCredentialOpenFileEvidence $evidenceStream
    } finally {
        if ($null -ne $evidenceStream) {
            $evidenceStream.Dispose()
        }
    }
}

function Test-InternCredentialFileEvidenceMatch {
    param(
        [AllowNull()]$Expected,
        [AllowNull()]$Actual
    )

    if ($null -eq $Expected -or $null -eq $Actual) {
        return $false
    }
    return (
        [string]::Equals([string]$Expected.identity, [string]$Actual.identity, [System.StringComparison]::Ordinal) -and
        [long]$Expected.length -eq [long]$Actual.length -and
        [string]::Equals([string]$Expected.sha256, [string]$Actual.sha256, [System.StringComparison]::Ordinal)
    )
}

function Remove-InternCredentialOrdinaryFileByEvidence {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$StoreDirectory,
        [AllowNull()]$Evidence
    )

    try {
        [void](Initialize-InternCredentialAtomicMoveType)
        if (-not [System.IO.File]::Exists($Path)) {
            return $true
        }
        if ($null -eq $Evidence -or
            -not (Test-InternCredentialFileSafety $Path $StoreDirectory $true)) {
            return $false
        }
        $current = Get-InternCredentialFileEvidence -Path $Path -StoreDirectory $StoreDirectory
        if (-not (Test-InternCredentialFileEvidenceMatch $Evidence $current)) {
            return $false
        }
        if (-not [InternSkillCredentialAtomicFileV011]::DeleteOrdinaryFileIfIdentityMatches(
            $Path,
            [string]$current.identity
        )) {
            return $false
        }
        return -not [System.IO.File]::Exists($Path)
    } catch {
        return $false
    }
}

function Write-InternCredentialEnvelopeAtomic {
    param(
        [Parameter(Mandatory = $true)][string]$Reference,
        [Parameter(Mandatory = $true)][ValidateSet("feishu_app", "feishu_user_oauth", "deepseek_api_key", "hmac_key", "local_policy_assertion")][string]$Kind,
        [Parameter(Mandatory = $true)][string]$ProtectedPayload,
        [switch]$Force,
        [AllowNull()][string]$StoreDirectory = $null
    )

    if (-not (Test-InternCredentialReference $Reference) -or [string]::IsNullOrWhiteSpace($ProtectedPayload)) {
        throw "凭据写入失败。"
    }
    $directory = Resolve-InternCredentialStoreDirectory $StoreDirectory
    $targetPath = Get-InternCredentialFilePath -Reference $Reference -StoreDirectory $directory
    $temporaryPath = $null
    $handle = $null
    $envelopeBytes = $null
    $expectedEvidence = $null
    $targetEvidenceBefore = $null
    $writeCompleted = $false
    try {
        if (-not (Test-InternCredentialStoreDirectorySafety $directory) -or
            -not (Test-InternCredentialFileSafety $targetPath $directory)) {
            throw "invalid"
        }
        [void][System.IO.Directory]::CreateDirectory($directory)
        if (-not (Test-InternCredentialStoreDirectorySafety $directory) -or
            -not (Test-InternCredentialFileSafety $targetPath $directory)) {
            throw "invalid"
        }
        if ([System.IO.File]::Exists($targetPath)) {
            if (-not $Force) {
                throw "exists"
            }
            $targetEvidenceBefore = Get-InternCredentialFileEvidence -Path $targetPath -StoreDirectory $directory
        }
        if ([System.IO.Directory]::Exists($targetPath)) {
            throw "invalid"
        }
        $temporaryPath = [System.IO.Path]::Combine(
            $directory,
            ".intern-credential-" + [guid]::NewGuid().ToString("N") + ".tmp"
        )
        if (-not (Test-InternCredentialFileSafety $temporaryPath $directory)) {
            throw "invalid"
        }
        $envelope = [pscustomobject][ordered]@{
            schemaVersion = 2
            provider = "windows_dpapi_current_user"
            kind = $Kind
            protectedPayload = $ProtectedPayload
        }
        $json = $envelope | ConvertTo-Json -Depth 4 -Compress
        $encoding = New-Object System.Text.UTF8Encoding($false, $true)
        $envelopeBytes = $encoding.GetBytes($json)
        $handle = Open-InternCredentialAtomicWriteHandle $temporaryPath
        if ($null -eq $handle -or -not [bool]$handle.IsSafeRegularSingleLink()) {
            throw "invalid"
        }
        $temporaryMatches = $false
        for ($matchAttempt = 0; $matchAttempt -lt 50; $matchAttempt++) {
            if ([bool]$handle.MatchesPath($temporaryPath)) {
                $temporaryMatches = $true
                break
            }
            [System.Threading.Thread]::Sleep(1)
        }
        if (-not $temporaryMatches -or
            -not (Test-InternCredentialStoreDirectorySafety $directory) -or
            -not (Test-InternCredentialFileSafety $temporaryPath $directory $true)) {
            throw "invalid"
        }
        $expectedEvidence = [pscustomobject][ordered]@{
            identity = [string]$handle.GetIdentity()
            length = [long]$envelopeBytes.Length
            sha256 = Get-InternCredentialByteHash $envelopeBytes
        }
        if ([string]::IsNullOrWhiteSpace([string]$expectedEvidence.identity) -or
            -not [bool]$handle.WriteAll($envelopeBytes) -or
            -not [bool]$handle.MatchesBytes($envelopeBytes) -or
            -not [bool]$handle.MatchesPathAndBytes($temporaryPath, $envelopeBytes)) {
            throw "invalid"
        }
        if (-not (Test-InternCredentialStoreDirectorySafety $directory) -or
            -not (Test-InternCredentialFileSafety $temporaryPath $directory $true) -or
            -not (Test-InternCredentialFileSafety $targetPath $directory)) {
            throw "invalid"
        }
        if ($null -ne $targetEvidenceBefore) {
            $currentTargetEvidence = Get-InternCredentialFileEvidence -Path $targetPath -StoreDirectory $directory
            if (-not (Test-InternCredentialFileEvidenceMatch $targetEvidenceBefore $currentTargetEvidence)) {
                throw "invalid"
            }
        }

        $script:InternCredentialAtomicWriteHandle = $handle
        try {
            [void](Move-InternCredentialFileAtomic `
                -SourcePath $temporaryPath `
                -DestinationPath $targetPath `
                -ReplaceExisting:$Force)
        } finally {
            $script:InternCredentialAtomicWriteHandle = $null
        }
        $targetMatches = $false
        for ($matchAttempt = 0; $matchAttempt -lt 50; $matchAttempt++) {
            if ([bool]$handle.MatchesPathAndBytes($targetPath, $envelopeBytes)) {
                $targetMatches = $true
                break
            }
            [System.Threading.Thread]::Sleep(1)
        }
        if (-not $targetMatches -or -not [bool]$handle.MatchesBytes($envelopeBytes) -or
            -not (Test-InternCredentialStoreDirectorySafety $directory) -or
            -not (Test-InternCredentialFileSafety $targetPath $directory $true)) {
            throw "invalid"
        }
        $writeCompleted = $true
        $temporaryPath = $null
        return $true
    } catch {
        throw "凭据写入失败。"
    } finally {
        $json = $null
        $ProtectedPayload = $null
        if ($null -ne $envelopeBytes) {
            [Array]::Clear($envelopeBytes, 0, $envelopeBytes.Length)
        }
        $script:InternCredentialAtomicWriteHandle = $null
        if ($null -ne $handle) {
            try {
                if (-not $writeCompleted) {
                    [void]$handle.MarkDelete()
                }
            } catch {
            } finally {
                $handle.Dispose()
            }
        }
    }
}

function New-InternCredentialHmacPayload {
    $bytes = New-Object byte[] 32
    $random = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $random.GetBytes($bytes)
        return [pscustomobject][ordered]@{
            kind = "hmac_key"
            credentialInstanceId = [guid]::NewGuid().ToString("N")
            keyBase64 = [Convert]::ToBase64String($bytes)
        }
    } finally {
        $random.Dispose()
        [Array]::Clear($bytes, 0, $bytes.Length)
    }
}

function Write-InternCredentialFromSecureStrings {
    param(
        [Parameter(Mandatory = $true)][string]$Reference,
        [Parameter(Mandatory = $true)][ValidateSet("feishu_app", "feishu_user_oauth", "deepseek_api_key", "hmac_key")][string]$Kind,
        [Parameter(Mandatory = $true)][System.Security.SecureString]$PrimarySecret,
        [AllowNull()][System.Security.SecureString]$SecondarySecret = $null,
        [AllowNull()][System.Security.SecureString]$TertiarySecret = $null,
        [AllowNull()][System.Security.SecureString]$QuaternarySecret = $null,
        [AllowNull()][System.Security.SecureString]$SubjectSecret = $null,
        [AllowNull()][System.Security.SecureString]$TenantSecret = $null,
        [AllowNull()][System.Security.SecureString]$ScopesSecret = $null,
        [AllowNull()][string]$AccessTokenExpiresAt = $null,
        [AllowNull()][string]$RefreshTokenExpiresAt = $null,
        [switch]$Force,
        [AllowNull()][string]$StoreDirectory = $null
    )

    if (-not (Test-InternCredentialReference $Reference)) {
        throw "凭据引用无效。"
    }
    $primaryPlain = $null
    $secondaryPlain = $null
    $tertiaryPlain = $null
    $quaternaryPlain = $null
    $subjectPlain = $null
    $tenantPlain = $null
    $scopesPlain = $null
    $hmacBytes = $null
    $credentialLock = $null
    $oauthExpected = $null
    try {
        $primaryPlain = ConvertFrom-InternCredentialSecureString $PrimarySecret
        if (-not (Test-InternCredentialSecretText $primaryPlain)) {
            throw "invalid"
        }
        switch ($Kind) {
            "feishu_app" {
                if ($null -eq $SecondarySecret) {
                    throw "invalid"
                }
                $secondaryPlain = ConvertFrom-InternCredentialSecureString $SecondarySecret
                if (-not (Test-InternCredentialVisibleAsciiSecret $secondaryPlain)) {
                    throw "invalid"
                }
                $payload = [pscustomobject][ordered]@{
                    kind = "feishu_app"
                    appId = $primaryPlain
                    appSecret = $secondaryPlain
                }
            }
            "feishu_user_oauth" {
                if ($null -eq $SecondarySecret -or $null -eq $TertiarySecret -or $null -eq $QuaternarySecret -or
                    $null -eq $SubjectSecret -or $null -eq $TenantSecret -or $null -eq $ScopesSecret) { throw "invalid" }
                $secondaryPlain = ConvertFrom-InternCredentialSecureString $SecondarySecret
                $tertiaryPlain = ConvertFrom-InternCredentialSecureString $TertiarySecret
                $quaternaryPlain = ConvertFrom-InternCredentialSecureString $QuaternarySecret
                $subjectPlain = ConvertFrom-InternCredentialSecureString $SubjectSecret
                $tenantPlain = ConvertFrom-InternCredentialSecureString $TenantSecret
                $scopesPlain = ConvertFrom-InternCredentialSecureString $ScopesSecret
                if (-not (Test-InternCredentialVisibleAsciiSecret $secondaryPlain)) { throw "invalid" }
                foreach ($value in @($tertiaryPlain, $quaternaryPlain)) {
                    if (-not (Test-InternCredentialSecretText $value)) { throw "invalid" }
                }
                if (-not (Test-InternCredentialIdentifierText $primaryPlain '^cli_[A-Za-z0-9_-]{4,128}$') -or
                    -not (Test-InternCredentialIdentifierText $subjectPlain '^ou_[A-Za-z0-9_-]{4,128}$') -or
                    -not (Test-InternCredentialIdentifierText $tenantPlain '^[A-Za-z0-9_-]{4,128}$')) { throw "invalid" }
                $actualScopes = ConvertTo-InternCredentialScopeArray $scopesPlain
                if ($actualScopes -cnotcontains "offline_access") { throw "invalid" }
                $accessDate = [DateTimeOffset]::MinValue
                $refreshDate = [DateTimeOffset]::MinValue
                if (-not [DateTimeOffset]::TryParseExact($AccessTokenExpiresAt, "o", [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$accessDate) -or
                    -not [DateTimeOffset]::TryParseExact($RefreshTokenExpiresAt, "o", [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$refreshDate) -or
                    $refreshDate -le $accessDate) { throw "invalid" }
                $payload = [pscustomobject][ordered]@{
                    kind = "feishu_user_oauth"
                    credentialInstanceId = [guid]::NewGuid().ToString("N")
                    generation = 0
                    clientId = $primaryPlain
                    clientSecret = $secondaryPlain
                    userOpenId = $subjectPlain
                    tenantKey = $tenantPlain
                    scopes = [string[]]$actualScopes
                    accessToken = $tertiaryPlain
                    refreshToken = $quaternaryPlain
                    accessTokenExpiresAt = $accessDate.ToString("o", [Globalization.CultureInfo]::InvariantCulture)
                    refreshTokenExpiresAt = $refreshDate.ToString("o", [Globalization.CultureInfo]::InvariantCulture)
                }
            }
            "deepseek_api_key" {
                if ($null -ne $SecondarySecret -or $null -ne $TertiarySecret -or
                    $null -ne $QuaternarySecret -or $null -ne $SubjectSecret -or
                    $null -ne $TenantSecret -or $null -ne $ScopesSecret -or
                    -not [string]::IsNullOrEmpty($AccessTokenExpiresAt) -or
                    -not [string]::IsNullOrEmpty($RefreshTokenExpiresAt)) {
                    throw "invalid"
                }
                $payload = [pscustomobject][ordered]@{
                    kind = "deepseek_api_key"
                    credentialInstanceId = [guid]::NewGuid().ToString("N")
                    apiKey = $primaryPlain
                }
            }
            "hmac_key" {
                if ($null -ne $SecondarySecret) {
                    throw "invalid"
                }
                try {
                    $hmacBytes = [Convert]::FromBase64String($primaryPlain)
                } catch {
                    throw "invalid"
                }
                if ($hmacBytes.Length -lt 32 -or $hmacBytes.Length -gt 128 -or
                    [Convert]::ToBase64String($hmacBytes) -cne $primaryPlain) {
                    throw "invalid"
                }
                $payload = [pscustomobject][ordered]@{
                    kind = "hmac_key"
                    credentialInstanceId = [guid]::NewGuid().ToString("N")
                    keyBase64 = [Convert]::ToBase64String($hmacBytes)
                }
            }
        }
        if ($Kind -ceq "feishu_user_oauth") {
            $writeDirectory = Initialize-InternCredentialStoreDirectoryForWrite -StoreDirectory $StoreDirectory
            $credentialLock = Open-InternCredentialRefreshLock -Reference $Reference -StoreDirectory $writeDirectory
            try { $oauthExpected = Get-InternCredential -Reference $Reference -StoreDirectory $writeDirectory } catch { $oauthExpected = $null }
        }
        $protectedPayload = Protect-InternCredentialPayload -Payload $payload -Reference $Reference -Kind $Kind -SchemaVersion 2
        if ($Kind -ceq "feishu_user_oauth") {
            try { $oauthLatest = Get-InternCredential -Reference $Reference -StoreDirectory $writeDirectory } catch { $oauthLatest = $null }
            if (($null -eq $oauthExpected) -ne ($null -eq $oauthLatest) -or
                ($null -ne $oauthExpected -and
                 ([string]$oauthExpected.credentialInstanceId -cne [string]$oauthLatest.credentialInstanceId -or
                  [int]$oauthExpected.generation -ne [int]$oauthLatest.generation))) {
                throw "invalid"
            }
        }
        return Write-InternCredentialEnvelopeAtomic -Reference $Reference -Kind $Kind -ProtectedPayload $protectedPayload -Force:$Force -StoreDirectory $StoreDirectory
    } catch {
        throw "凭据写入失败。"
    } finally {
        $payload = $null
        $protectedPayload = $null
        $primaryPlain = $null
        $secondaryPlain = $null
        $tertiaryPlain = $null
        $quaternaryPlain = $null
        $subjectPlain = $null
        $tenantPlain = $null
        $scopesPlain = $null
        if ($null -ne $hmacBytes) {
            [Array]::Clear($hmacBytes, 0, $hmacBytes.Length)
        }
        if ($null -ne $credentialLock) { $credentialLock.Dispose() }
    }
}

function Write-InternCredentialPayloadObject {
    param(
        [Parameter(Mandatory = $true)][string]$Reference,
        [Parameter(Mandatory = $true)][ValidateSet("feishu_user_oauth", "hmac_key", "local_policy_assertion")][string]$Kind,
        [Parameter(Mandatory = $true)][pscustomobject]$Payload,
        [switch]$Force,
        [AllowNull()][string]$StoreDirectory = $null,
        [switch]$CredentialLockHeld
    )

    $protectedPayload = $null
    $credentialLock = $null
    $payloadHmacBytes = $null
    try {
        if (-not (Test-InternCredentialReference $Reference) -or
            -not ($Payload.kind -is [string]) -or [string]$Payload.kind -cne $Kind) {
            throw "invalid"
        }
        if ($Kind -ceq "hmac_key") {
            if (-not (Test-InternCredentialExactProperties $Payload @("kind", "credentialInstanceId", "keyBase64")) -or
                -not (Test-InternCredentialInstanceId $Payload.credentialInstanceId) -or
                -not ($Payload.keyBase64 -is [string])) {
                throw "invalid"
            }
            try { $payloadHmacBytes = [Convert]::FromBase64String([string]$Payload.keyBase64) } catch { throw "invalid" }
            if ($payloadHmacBytes.Length -lt 32 -or $payloadHmacBytes.Length -gt 128 -or
                [Convert]::ToBase64String($payloadHmacBytes) -cne [string]$Payload.keyBase64) {
                throw "invalid"
            }
        }
        if ($Kind -ceq "feishu_user_oauth" -and -not $CredentialLockHeld) {
            $writeDirectory = Initialize-InternCredentialStoreDirectoryForWrite -StoreDirectory $StoreDirectory
            $credentialLock = Open-InternCredentialRefreshLock -Reference $Reference -StoreDirectory $writeDirectory
            try { $expected = Get-InternCredential -Reference $Reference -StoreDirectory $writeDirectory } catch { $expected = $null }
            try { $latest = Get-InternCredential -Reference $Reference -StoreDirectory $writeDirectory } catch { $latest = $null }
            if (($null -eq $expected) -ne ($null -eq $latest) -or
                ($null -ne $expected -and
                 ([string]$expected.credentialInstanceId -cne [string]$latest.credentialInstanceId -or
                  [int]$expected.generation -ne [int]$latest.generation))) {
                throw "invalid"
            }
        }
        $protectedPayload = Protect-InternCredentialPayload -Payload $Payload -Reference $Reference -Kind $Kind -SchemaVersion 2
        return Write-InternCredentialEnvelopeAtomic -Reference $Reference -Kind $Kind -ProtectedPayload $protectedPayload -Force:$Force -StoreDirectory $StoreDirectory
    } catch {
        throw "凭据写入失败。"
    } finally {
        $protectedPayload = $null
        if ($null -ne $payloadHmacBytes) { [Array]::Clear($payloadHmacBytes, 0, $payloadHmacBytes.Length) }
        if ($null -ne $credentialLock) { $credentialLock.Dispose() }
    }
}

function Open-InternCredentialRefreshLock {
    param(
        [Parameter(Mandatory = $true)][string]$Reference,
        [AllowNull()][string]$StoreDirectory = $null,
        [int]$TimeoutMilliseconds = 90000000
    )

    if (-not (Test-InternCredentialReference $Reference) -or $TimeoutMilliseconds -lt 1 -or $TimeoutMilliseconds -gt 90000000) {
        throw "凭据锁不可用。"
    }
    $directory = Resolve-InternCredentialStoreDirectory $StoreDirectory
    $path = [System.IO.Path]::Combine($directory, ".intern-credential-" + $Reference + ".refresh.lock")
    $watch = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        while ($watch.ElapsedMilliseconds -lt $TimeoutMilliseconds) {
            try {
                if (-not (Test-InternCredentialStoreDirectorySafety $directory)) { throw "invalid" }
                $stream = [System.IO.File]::Open($path, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
                if (-not (Test-InternCredentialStoreDirectorySafety $directory) -or
                    -not (Test-InternCredentialFileSafety $path $directory $true)) {
                    $stream.Dispose()
                    throw "invalid"
                }
                return $stream
            } catch [System.IO.IOException] {
                [System.Threading.Thread]::Sleep(25)
            }
        }
    } finally {
        $watch.Stop()
    }
    throw "凭据锁不可用。"
}

function Invoke-InternCredentialUserOAuthTransaction {
    param(
        [Parameter(Mandatory = $true)][string]$Reference,
        [Parameter(Mandatory = $true)][scriptblock]$Action,
        [AllowNull()][string]$StoreDirectory = $null,
        [int]$LockTimeoutMilliseconds = 90000000
    )

    $lock = $null
    try {
        $lock = Open-InternCredentialRefreshLock -Reference $Reference -StoreDirectory $StoreDirectory -TimeoutMilliseconds $LockTimeoutMilliseconds
        $current = Get-InternCredential -Reference $Reference -StoreDirectory $StoreDirectory
        if ([string]$current.kind -cne "feishu_user_oauth") { throw "invalid" }
        $values = @(& $Action $current)
        if ($values.Count -ne 1 -or $null -eq $values[0] -or
            -not (Test-InternCredentialExactProperties $values[0] @("commit", "credential", "result")) -or
            -not ($values[0].commit -is [bool])) { throw "invalid" }
        if (-not [bool]$values[0].commit) { return $values[0].result }
        $updated = $values[0].credential
        if (-not (Test-InternCredentialExactProperties $updated @(
            "kind", "credentialInstanceId", "generation", "clientId", "clientSecret",
            "userOpenId", "tenantKey", "scopes", "accessToken", "refreshToken",
            "accessTokenExpiresAt", "refreshTokenExpiresAt"
        )) -or [string]$updated.kind -cne "feishu_user_oauth" -or
            [string]$updated.credentialInstanceId -cne [string]$current.credentialInstanceId -or
            -not ($updated.generation -is [int]) -or [int]$updated.generation -ne ([int]$current.generation + 1) -or
            [string]$updated.clientId -cne [string]$current.clientId -or
            [string]$updated.userOpenId -cne [string]$current.userOpenId -or
            [string]$updated.tenantKey -cne [string]$current.tenantKey) { throw "invalid" }
        [void](ConvertTo-InternCredentialScopeArray $updated.scopes)
        $latest = Get-InternCredential -Reference $Reference -StoreDirectory $StoreDirectory
        if ([string]$latest.credentialInstanceId -cne [string]$current.credentialInstanceId -or
            [int]$latest.generation -ne [int]$current.generation) { throw "invalid" }
        if (-not (Write-InternCredentialPayloadObject -Reference $Reference -Kind "feishu_user_oauth" -Payload $updated -Force -StoreDirectory $StoreDirectory -CredentialLockHeld)) {
            throw "invalid"
        }
        return $values[0].result
    } catch {
        throw "凭据事务失败。"
    } finally {
        if ($null -ne $lock) { $lock.Dispose() }
    }
}

function Update-InternCredentialUserOAuth {
    param(
        [Parameter(Mandatory = $true)][string]$Reference,
        [Parameter(Mandatory = $true)][pscustomobject]$Credential,
        [AllowNull()][string]$StoreDirectory = $null
    )

    if (-not (Test-InternCredentialExactProperties $Credential @(
        "kind", "credentialInstanceId", "generation", "clientId", "clientSecret",
        "userOpenId", "tenantKey", "scopes", "accessToken", "refreshToken",
        "accessTokenExpiresAt", "refreshTokenExpiresAt"
    )) -or [string]$Credential.kind -cne "feishu_user_oauth" -or
        -not (Test-InternCredentialInstanceId $Credential.credentialInstanceId) -or
        -not ($Credential.generation -is [int]) -or [int]$Credential.generation -lt 1) {
        return $false
    }
    try {
        $candidate = $Credential
        $action = {
            param($Current)
            if ([string]$Current.credentialInstanceId -cne [string]$candidate.credentialInstanceId -or
                [int]$candidate.generation -ne ([int]$Current.generation + 1)) {
                return [pscustomobject]@{ commit = $false; credential = $null; result = $false }
            }
            return [pscustomobject]@{ commit = $true; credential = $candidate; result = $true }
        }.GetNewClosure()
        return [bool](Invoke-InternCredentialUserOAuthTransaction -Reference $Reference -Action $action -StoreDirectory $StoreDirectory)
    } catch {
        return $false
    }
}

function Read-InternCredentialEnvelope {
    param(
        [Parameter(Mandatory = $true)][string]$Reference,
        [AllowNull()][string]$StoreDirectory = $null
    )

    if (-not (Test-InternCredentialReference $Reference)) {
        throw "凭据不可用。"
    }
    $stream = $null
    try {
        $directory = Resolve-InternCredentialStoreDirectory $StoreDirectory
        $path = Get-InternCredentialFilePath -Reference $Reference -StoreDirectory $StoreDirectory
        if (-not (Test-InternCredentialFileSafety $path $directory $true)) {
            throw "invalid"
        }
        $stream = [System.IO.File]::Open(
            $path,
            [System.IO.FileMode]::Open,
            [System.IO.FileAccess]::Read,
            [System.IO.FileShare]::Read
        )
        if (-not (Test-InternCredentialFileSafety $path $directory $true) -or
            $stream.Length -lt 2 -or $stream.Length -gt 65536) {
            throw "invalid"
        }
        $bytes = New-Object byte[] ([int]$stream.Length)
        $offset = 0
        while ($offset -lt $bytes.Length) {
            $readCount = $stream.Read($bytes, $offset, $bytes.Length - $offset)
            if ($readCount -le 0) { throw "invalid" }
            $offset += $readCount
        }
        if ($bytes.Length -lt 2 -or
            ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)) {
            throw "invalid"
        }
        $encoding = New-Object System.Text.UTF8Encoding($false, $true)
        $json = $encoding.GetString($bytes)
        $parsed = ConvertFrom-InternCredentialStrictJson $json
        if (-not $parsed.valid -or
            -not (Test-InternCredentialExactProperties $parsed.value @("schemaVersion", "provider", "kind", "protectedPayload"))) {
            throw "invalid"
        }
        $schemaVersion = (Get-InternCredentialExactProperty $parsed.value "schemaVersion").value
        $provider = (Get-InternCredentialExactProperty $parsed.value "provider").value
        $kind = (Get-InternCredentialExactProperty $parsed.value "kind").value
        $protectedPayload = (Get-InternCredentialExactProperty $parsed.value "protectedPayload").value
        if (-not ($schemaVersion -is [int]) -or $schemaVersion -ne 2 -or
            -not ($provider -is [string]) -or $provider -cne "windows_dpapi_current_user" -or
            -not ($kind -is [string]) -or $kind -cnotin @("feishu_app", "feishu_user_oauth", "deepseek_api_key", "hmac_key", "local_policy_assertion") -or
            -not ($protectedPayload -is [string]) -or [string]::IsNullOrWhiteSpace($protectedPayload)) {
            throw "invalid"
        }
        return [pscustomobject]@{
            schemaVersion = [int]$schemaVersion
            kind = [string]$kind
            protectedPayload = [string]$protectedPayload
        }
    } catch {
        throw "凭据不可用。"
    } finally {
        if ($null -ne $stream) {
            $stream.Dispose()
        }
        $path = $null
        $directory = $null
        $bytes = $null
        $json = $null
    }
}

function Get-InternCredential {
    param(
        [Parameter(Mandatory = $true)][string]$Reference,
        [AllowNull()][string]$StoreDirectory = $null
    )

    $protectedBytes = $null
    $plainBytes = $null
    $entropy = $null
    $hmacBytes = $null
    try {
        [void](Initialize-InternCredentialDpapiType)
        $envelope = Read-InternCredentialEnvelope -Reference $Reference -StoreDirectory $StoreDirectory
        $protectedBytes = [Convert]::FromBase64String($envelope.protectedPayload)
        $entropy = Get-InternCredentialEntropy -Reference $Reference -Kind ([string]$envelope.kind) -SchemaVersion ([int]$envelope.schemaVersion)
        $plainBytes = [System.Security.Cryptography.ProtectedData]::Unprotect(
            $protectedBytes,
            $entropy,
            [System.Security.Cryptography.DataProtectionScope]::CurrentUser
        )
        $encoding = New-Object System.Text.UTF8Encoding($false, $true)
        $json = $encoding.GetString($plainBytes)
        $parsed = ConvertFrom-InternCredentialStrictJson $json
        if (-not $parsed.valid) {
            throw "invalid"
        }
        $kind = $envelope.kind
        switch ($kind) {
            "feishu_app" {
                if (-not (Test-InternCredentialExactProperties $parsed.value @("kind", "appId", "appSecret"))) {
                    throw "invalid"
                }
                $payloadKind = (Get-InternCredentialExactProperty $parsed.value "kind").value
                $appId = (Get-InternCredentialExactProperty $parsed.value "appId").value
                $appSecret = (Get-InternCredentialExactProperty $parsed.value "appSecret").value
                if ($payloadKind -cne "feishu_app" -or -not ($appId -is [string]) -or
                    -not (Test-InternCredentialSecretText $appId) -or -not ($appSecret -is [string]) -or
                    -not (Test-InternCredentialVisibleAsciiSecret $appSecret)) {
                    throw "invalid"
                }
                return [pscustomobject][ordered]@{
                    kind = "feishu_app"
                    appId = [string]$appId
                    appSecret = [string]$appSecret
                }
            }
            "feishu_user_oauth" {
                if (-not (Test-InternCredentialExactProperties $parsed.value @(
                    "kind", "credentialInstanceId", "generation", "clientId", "clientSecret",
                    "userOpenId", "tenantKey", "scopes", "accessToken", "refreshToken",
                    "accessTokenExpiresAt", "refreshTokenExpiresAt"
                ))) { throw "invalid" }
                foreach ($name in @("clientId", "accessToken", "refreshToken")) {
                    $value = (Get-InternCredentialExactProperty $parsed.value $name).value
                    if (-not ($value -is [string]) -or -not (Test-InternCredentialSecretText $value)) { throw "invalid" }
                }
                $clientSecret = (Get-InternCredentialExactProperty $parsed.value "clientSecret").value
                if (-not ($clientSecret -is [string]) -or -not (Test-InternCredentialVisibleAsciiSecret $clientSecret)) { throw "invalid" }
                $accessExpires = (Get-InternCredentialExactProperty $parsed.value "accessTokenExpiresAt").value
                $refreshExpires = (Get-InternCredentialExactProperty $parsed.value "refreshTokenExpiresAt").value
                $accessDate = [DateTimeOffset]::MinValue
                $refreshDate = [DateTimeOffset]::MinValue
                $instanceId = (Get-InternCredentialExactProperty $parsed.value "credentialInstanceId").value
                $generation = (Get-InternCredentialExactProperty $parsed.value "generation").value
                $userOpenId = (Get-InternCredentialExactProperty $parsed.value "userOpenId").value
                $tenantKey = (Get-InternCredentialExactProperty $parsed.value "tenantKey").value
                $scopes = ConvertTo-InternCredentialScopeArray ((Get-InternCredentialExactProperty $parsed.value "scopes").value)
                if ((Get-InternCredentialExactProperty $parsed.value "kind").value -cne "feishu_user_oauth" -or
                    -not (Test-InternCredentialInstanceId $instanceId) -or
                    -not ($generation -is [int]) -or [int]$generation -lt 0 -or
                    -not (Test-InternCredentialIdentifierText $parsed.value.clientId '^cli_[A-Za-z0-9_-]{4,128}$') -or
                    -not (Test-InternCredentialIdentifierText $userOpenId '^ou_[A-Za-z0-9_-]{4,128}$') -or
                    -not (Test-InternCredentialIdentifierText $tenantKey '^[A-Za-z0-9_-]{4,128}$') -or
                    $scopes -cnotcontains "offline_access" -or
                    -not ($accessExpires -is [string]) -or -not ($refreshExpires -is [string]) -or
                    -not [DateTimeOffset]::TryParseExact([string]$accessExpires, "o", [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$accessDate) -or
                    -not [DateTimeOffset]::TryParseExact([string]$refreshExpires, "o", [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$refreshDate) -or
                    $refreshDate -le $accessDate) { throw "invalid" }
                return [pscustomobject][ordered]@{
                    kind = "feishu_user_oauth"
                    credentialInstanceId = [string]$instanceId
                    generation = [int]$generation
                    clientId = [string]$parsed.value.clientId
                    clientSecret = [string]$parsed.value.clientSecret
                    userOpenId = [string]$userOpenId
                    tenantKey = [string]$tenantKey
                    scopes = [string[]]$scopes
                    accessToken = [string]$parsed.value.accessToken
                    refreshToken = [string]$parsed.value.refreshToken
                    accessTokenExpiresAt = [string]$accessExpires
                    refreshTokenExpiresAt = [string]$refreshExpires
                }
            }
            "deepseek_api_key" {
                if (-not (Test-InternCredentialExactProperties $parsed.value @("kind", "credentialInstanceId", "apiKey"))) {
                    throw "invalid"
                }
                $payloadKind = (Get-InternCredentialExactProperty $parsed.value "kind").value
                $instanceId = (Get-InternCredentialExactProperty $parsed.value "credentialInstanceId").value
                $apiKey = (Get-InternCredentialExactProperty $parsed.value "apiKey").value
                if ($payloadKind -cne "deepseek_api_key" -or -not ($apiKey -is [string]) -or
                    -not (Test-InternCredentialSecretText $apiKey) -or
                    -not (Test-InternCredentialInstanceId $instanceId)) {
                    throw "invalid"
                }
                return [pscustomobject][ordered]@{
                    kind = "deepseek_api_key"
                    credentialInstanceId = [string]$instanceId
                    apiKey = [string]$apiKey
                }
            }
            "hmac_key" {
                if (-not (Test-InternCredentialExactProperties $parsed.value @("kind", "credentialInstanceId", "keyBase64"))) {
                    throw "invalid"
                }
                $payloadKind = (Get-InternCredentialExactProperty $parsed.value "kind").value
                $instanceId = (Get-InternCredentialExactProperty $parsed.value "credentialInstanceId").value
                $keyBase64 = (Get-InternCredentialExactProperty $parsed.value "keyBase64").value
                if ($payloadKind -cne "hmac_key" -or
                    -not (Test-InternCredentialInstanceId $instanceId) -or
                    -not ($keyBase64 -is [string])) {
                    throw "invalid"
                }
                $hmacBytes = [Convert]::FromBase64String([string]$keyBase64)
                if ($hmacBytes.Length -lt 32 -or $hmacBytes.Length -gt 128 -or
                    [Convert]::ToBase64String($hmacBytes) -cne [string]$keyBase64) {
                    throw "invalid"
                }
                $returnBytes = New-Object byte[] $hmacBytes.Length
                [Array]::Copy($hmacBytes, $returnBytes, $hmacBytes.Length)
                return [pscustomobject][ordered]@{
                    kind = "hmac_key"
                    credentialInstanceId = [string]$instanceId
                    key = $returnBytes
                }
            }
            "local_policy_assertion" {
                $assertionType = (Get-InternCredentialExactProperty $parsed.value "assertionType").value
                $common = @(
                    "kind", "schemaVersion", "assertionType", "authority", "issuer", "source", "integrity",
                    "assertionId", "configHash", "issuedAt", "validFrom", "validUntil"
                )
                $expected = $(if ($assertionType -ceq "message_history") {
                    $common + @("feishuCredentialInstanceId", "feishuUserOpenId", "feishuTenantKey", "feishuAppId", "scopeHash", "permissionScope")
                } elseif ($assertionType -ceq "model_data_policy") {
                    $common + @(
                        "modelCredentialInstanceId", "provider", "model", "dataPolicyMode",
                        "jsonOutputSupported", "strictSchemaValidatedLocally", "toolsDisabled",
                        "thinkingDisabled", "streamDisabled", "contextCachingAccepted",
                        "exactRetentionUnknownAccepted", "noStoreUnavailableAccepted", "capabilityEvidence"
                    )
                } else { @() })
                if ($expected.Count -eq 0 -or -not (Test-InternCredentialExactProperties $parsed.value $expected) -or
                    (Get-InternCredentialExactProperty $parsed.value "kind").value -cne "local_policy_assertion" -or
                    -not ((Get-InternCredentialExactProperty $parsed.value "schemaVersion").value -is [int]) -or
                    [int](Get-InternCredentialExactProperty $parsed.value "schemaVersion").value -ne 2) {
                    throw "invalid"
                }
                return $parsed.value
            }
        }
        throw "invalid"
    } catch {
        throw "凭据不可用。"
    } finally {
        $envelope = $null
        $json = $null
        if ($null -ne $protectedBytes) {
            [Array]::Clear($protectedBytes, 0, $protectedBytes.Length)
        }
        if ($null -ne $plainBytes) {
            [Array]::Clear($plainBytes, 0, $plainBytes.Length)
        }
        if ($null -ne $entropy) {
            [Array]::Clear($entropy, 0, $entropy.Length)
        }
        if ($null -ne $hmacBytes) {
            [Array]::Clear($hmacBytes, 0, $hmacBytes.Length)
        }
    }
}

function Test-InternCredentialAvailable {
    param(
        [Parameter(Mandatory = $true)][string]$Reference,
        [AllowNull()][string]$StoreDirectory = $null
    )

    if (-not (Test-InternCredentialReference $Reference)) {
        return $false
    }
    $credential = $null
    try {
        $credential = Get-InternCredential -Reference $Reference -StoreDirectory $StoreDirectory
        return $null -ne $credential
    } catch {
        return $false
    } finally {
        if ($null -ne $credential -and $credential.kind -ceq "hmac_key" -and $credential.key -is [byte[]]) {
            [Array]::Clear($credential.key, 0, $credential.key.Length)
        }
        $credential = $null
    }
}
