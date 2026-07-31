[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Reference,
    [Parameter(Mandatory = $true)]
    [ValidateSet("feishu_app", "feishu_user_oauth", "deepseek_api_key", "hmac_key")]
    [string]$Kind,
    [switch]$Force
)

$commonPath = Join-Path $PSScriptRoot "InternCredential.Common.ps1"
. $commonPath

if (-not (Test-InternCredentialReference $Reference)) {
    [Console]::Error.WriteLine("凭据引用名无效；只允许安全的短 ASCII 名称。")
    exit 1
}
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
    [Console]::Error.WriteLine("该初始化器仅支持 Windows 当前用户 DPAPI。")
    exit 1
}
try {
    if ([Console]::IsInputRedirected) {
        [Console]::Error.WriteLine("凭据必须在交互式终端中安全输入。")
        exit 1
    }
} catch {
    [Console]::Error.WriteLine("无法确认安全的交互式输入环境。")
    exit 1
}

Write-Warning "终端转录、系统审计或录屏仍可能捕获交互输入；请先确认当前环境符合组织安全要求。"

$primarySecret = $null
$secondarySecret = $null
$tertiarySecret = $null
$quaternarySecret = $null
$subjectSecret = $null
$tenantSecret = $null
$scopesSecret = $null
$accessTokenExpiresAt = $null
$refreshTokenExpiresAt = $null
try {
    switch ($Kind) {
        "feishu_app" {
            $primarySecret = Read-Host "请输入飞书 App ID（隐藏输入）" -AsSecureString
            $secondarySecret = Read-Host "请输入飞书 App Secret（隐藏输入）" -AsSecureString
        }
        "feishu_user_oauth" {
            $primarySecret = Read-Host "请输入飞书 Client ID（客户端标识，隐藏输入）" -AsSecureString
            $secondarySecret = Read-Host "请输入飞书 Client Secret（客户端秘密，隐藏输入）" -AsSecureString
            $tertiarySecret = Read-Host "请输入 user_access_token（用户访问令牌，隐藏输入）" -AsSecureString
            $quaternarySecret = Read-Host "请输入 refresh_token（刷新令牌，隐藏输入）" -AsSecureString
            $subjectSecret = Read-Host "请输入该授权的稳定用户 open_id（隐藏输入）" -AsSecureString
            $tenantSecret = Read-Host "请输入该授权的 tenant_key（隐藏输入）" -AsSecureString
            $scopesSecret = Read-Host "请从官方 OAuth 授权结果复制 scope（空格分隔，首次使用仍会强制刷新核验；隐藏输入）" -AsSecureString
            $accessTokenExpiresAt = Read-Host "请输入用户访问令牌到期时间（ISO 8601）"
            $refreshTokenExpiresAt = Read-Host "请输入刷新令牌到期时间（ISO 8601）"
        }
        "deepseek_api_key" {
            $primarySecret = Read-Host "请输入 DeepSeek API Key（隐藏输入）" -AsSecureString
        }
        "hmac_key" {
            $primarySecret = Read-Host "请输入 Base64 编码的 HMAC 密钥（隐藏输入）" -AsSecureString
        }
    }

    $stored = Write-InternCredentialFromSecureStrings `
        -Reference $Reference `
        -Kind $Kind `
        -PrimarySecret $primarySecret `
        -SecondarySecret $secondarySecret `
        -TertiarySecret $tertiarySecret `
        -QuaternarySecret $quaternarySecret `
        -SubjectSecret $subjectSecret `
        -TenantSecret $tenantSecret `
        -ScopesSecret $scopesSecret `
        -AccessTokenExpiresAt $accessTokenExpiresAt `
        -RefreshTokenExpiresAt $refreshTokenExpiresAt `
        -Force:$Force
    if (-not $stored) {
        throw "failed"
    }
    Write-Output "凭据已安全保存。"
} catch {
    [Console]::Error.WriteLine("凭据初始化失败；未输出任何秘密内容。")
    exit 1
} finally {
    if ($null -ne $primarySecret) {
        $primarySecret.Dispose()
    }
    if ($null -ne $secondarySecret) {
        $secondarySecret.Dispose()
    }
    if ($null -ne $tertiarySecret) { $tertiarySecret.Dispose() }
    if ($null -ne $quaternarySecret) { $quaternarySecret.Dispose() }
    if ($null -ne $subjectSecret) { $subjectSecret.Dispose() }
    if ($null -ne $tenantSecret) { $tenantSecret.Dispose() }
    if ($null -ne $scopesSecret) { $scopesSecret.Dispose() }
    $primarySecret = $null
    $secondarySecret = $null
    $tertiarySecret = $null
    $quaternarySecret = $null
    $subjectSecret = $null
    $tenantSecret = $null
    $scopesSecret = $null
    $accessTokenExpiresAt = $null
    $refreshTokenExpiresAt = $null
}
