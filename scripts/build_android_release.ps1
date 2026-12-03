param(
    [switch]$SkipAnalyze,
    [switch]$SkipTests,
    [switch]$SkipAab,
    [switch]$SkipApk,
    [string]$SplitDebugInfoRoot = "build/symbols/release"
)

$ErrorActionPreference = 'Stop'

$ensureScript = Join-Path $PSScriptRoot 'ensure_ascii_workspace.ps1'
$workspace = (& $ensureScript).Trim()

function Get-PropertiesMap {
    param([string]$Path)

    $values = @{}
    if (-not (Test-Path $Path)) {
        return $values
    }

    foreach ($line in Get-Content -Path $Path) {
        $trimmed = $line.Trim()
        if ([string]::IsNullOrWhiteSpace($trimmed)) {
            continue
        }
        if ($trimmed.StartsWith('#')) {
            continue
        }

        $separator = $trimmed.IndexOf('=')
        if ($separator -lt 1) {
            continue
        }

        $key = $trimmed.Substring(0, $separator).Trim()
        $value = $trimmed.Substring($separator + 1).Trim()
        if (-not [string]::IsNullOrWhiteSpace($key)) {
            $values[$key] = $value
        }
    }

    return $values
}

function Get-ConfiguredValue {
    param(
        [string]$Name,
        [hashtable]$FallbackMap
    )

    $envValue = [Environment]::GetEnvironmentVariable($Name)
    if (-not [string]::IsNullOrWhiteSpace($envValue)) {
        return $envValue.Trim()
    }

    if ($FallbackMap.ContainsKey($Name) -and -not [string]::IsNullOrWhiteSpace($FallbackMap[$Name])) {
        return $FallbackMap[$Name].Trim()
    }

    return ''
}

function Get-PubspecVersionInfo {
    param([string]$PubspecPath)

    if (-not (Test-Path $PubspecPath)) {
        throw "pubspec.yaml was not found at: $PubspecPath"
    }

    $versionLine = Get-Content -Path $PubspecPath |
        Where-Object { $_ -match '^\s*version\s*:\s*[^\s#]+' } |
        Select-Object -First 1

    if ([string]::IsNullOrWhiteSpace($versionLine)) {
        throw 'pubspec.yaml must define a version in the format <versionName>+<versionCode>.'
    }

    $match = [regex]::Match($versionLine, '^\s*version\s*:\s*([^\s#]+)')
    if (-not $match.Success) {
        throw 'Could not parse the version entry from pubspec.yaml.'
    }

    $rawVersion = $match.Groups[1].Value.Trim()
    $plusIndex = $rawVersion.LastIndexOf('+')
    if ($plusIndex -le 0 -or $plusIndex -ge ($rawVersion.Length - 1)) {
        throw 'pubspec.yaml version must include build number: <versionName>+<versionCode>.'
    }

    $versionName = $rawVersion.Substring(0, $plusIndex).Trim()
    $versionCodeRaw = $rawVersion.Substring($plusIndex + 1).Trim()

    $versionCode = 0L
    if (-not [long]::TryParse($versionCodeRaw, [ref]$versionCode)) {
        throw "pubspec build number must be an integer: $versionCodeRaw"
    }

    if ($versionCode -le 1) {
        throw "pubspec build number must be greater than 1 for Play upload readiness. Current value: $versionCode"
    }

    if ($versionCode -gt 2100000000) {
        throw "pubspec build number exceeds Android max versionCode (2100000000): $versionCode"
    }

    return @{
        VersionName = $versionName
        VersionCode = $versionCode.ToString()
        Raw = $rawVersion
    }
}

function Test-ValidHttpsUrl {
    param([string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return $false
    }

    $uri = $null
    if (-not [Uri]::TryCreate($Value.Trim(), [UriKind]::Absolute, [ref]$uri)) {
        return $false
    }

    return $uri.Scheme -ieq 'https' -and -not [string]::IsNullOrWhiteSpace($uri.Host)
}

function Test-ValidBooleanString {
    param([string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return $false
    }

    $normalized = $Value.Trim().ToLowerInvariant()
    return $normalized -eq 'true' -or $normalized -eq 'false'
}

function Test-ValidLoopbackHttpUrl {
    param([string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return $false
    }

    $uri = $null
    if (-not [Uri]::TryCreate($Value.Trim(), [UriKind]::Absolute, [ref]$uri)) {
        return $false
    }

    if ($uri.Scheme -ine 'http' -and $uri.Scheme -ine 'https') {
        return $false
    }

    if ([string]::IsNullOrWhiteSpace($uri.Host)) {
        return $false
    }

    $normalizedHost = $uri.Host.Trim().ToLowerInvariant()
    return $normalizedHost -eq '127.0.0.1' -or $normalizedHost -eq 'localhost' -or $normalizedHost -eq '::1'
}

function Test-ValidHostname {
    param([string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return $false
    }

    $normalized = $Value.Trim().ToLowerInvariant()
    if (
        $normalized.Contains('://') -or
        $normalized.Contains('/') -or
        $normalized.Contains(':') -or
        $normalized.Contains('?') -or
        $normalized.Contains('#')
    ) {
        return $false
    }

    if ($normalized.Length -gt 253) {
        return $false
    }

    if ($normalized.StartsWith('.') -or $normalized.EndsWith('.') -or $normalized.Contains('..')) {
        return $false
    }

    $labels = $normalized -split '\.'
    if ($labels.Count -lt 2) {
        return $false
    }

    foreach ($label in $labels) {
        if ([string]::IsNullOrWhiteSpace($label) -or $label.Length -gt 63) {
            return $false
        }

        if ($label -notmatch '^[a-z0-9-]+$') {
            return $false
        }

        if ($label.StartsWith('-') -or $label.EndsWith('-')) {
            return $false
        }
    }

    return $true
}

function Test-ValidHttpsUrlList {
    param([string]$Value)

    $tokens = @()
    if (-not [string]::IsNullOrWhiteSpace($Value)) {
        $tokens = $Value -split '[\s,;]+' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    }

    if ($tokens.Count -eq 0) {
        return $false
    }

    foreach ($token in $tokens) {
        if (-not (Test-ValidHttpsUrl -Value $token)) {
            return $false
        }
    }

    return $true
}

function Test-SameHttpsOrigin {
    param(
        [string]$Left,
        [string]$Right
    )

    $leftRaw = if ($null -eq $Left) { '' } else { $Left }
    $rightRaw = if ($null -eq $Right) { '' } else { $Right }

    $leftUri = $null
    $rightUri = $null
    if (-not [Uri]::TryCreate($leftRaw.Trim(), [UriKind]::Absolute, [ref]$leftUri)) {
        return $false
    }
    if (-not [Uri]::TryCreate($rightRaw.Trim(), [UriKind]::Absolute, [ref]$rightUri)) {
        return $false
    }

    if ($leftUri.Scheme -ine 'https' -or $rightUri.Scheme -ine 'https') {
        return $false
    }

    if (-not $leftUri.Host.Equals($rightUri.Host, [System.StringComparison]::OrdinalIgnoreCase)) {
        return $false
    }

    $leftPort = if ($leftUri.IsDefaultPort) { 443 } else { $leftUri.Port }
    $rightPort = if ($rightUri.IsDefaultPort) { 443 } else { $rightUri.Port }
    return $leftPort -eq $rightPort
}

function Test-ValidBase64 {
    param([string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return $false
    }

    try {
        [Convert]::FromBase64String($Value.Trim()) | Out-Null
        return $true
    } catch {
        return $false
    }
}

function Test-ValidPinToken {
    param([string]$Token)

    if ([string]::IsNullOrWhiteSpace($Token)) {
        return $false
    }

    $normalized = $Token.Trim().Replace('"', '').Replace("'", '')
    if ($normalized.StartsWith('sha256/', [System.StringComparison]::OrdinalIgnoreCase)) {
        $normalized = $normalized.Substring(7).Trim()
    }

    $compactHex = $normalized.Replace(':', '')
    if ($compactHex -match '^[0-9a-fA-F]{64}$') {
        return $true
    }

    try {
        $decoded = [Convert]::FromBase64String($normalized)
        return $decoded.Length -eq 32
    } catch {
        return $false
    }
}

function Test-ValidPinSet {
    param([string]$Pins)

    $tokens = @()
    if (-not [string]::IsNullOrWhiteSpace($Pins)) {
        $tokens = $Pins -split '[\s,;]+' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    }

    if ($tokens.Count -eq 0) {
        return $false
    }

    foreach ($token in $tokens) {
        if (-not (Test-ValidPinToken -Token $token)) {
            return $false
        }
    }

    return $true
}

function Test-ValidAdmobAppId {
    param([string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return $false
    }

    return $Value.Trim() -match '^ca-app-pub-[0-9]{16}~[0-9]{10}$'
}

function Test-ValidAdmobAdUnitId {
    param([string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return $false
    }

    return $Value.Trim() -match '^ca-app-pub-[0-9]{16}/[0-9]{10}$'
}

function Test-IsGoogleSampleAdmobValue {
    param([string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return $false
    }

    $normalized = $Value.Trim()
    $googleTestPublisher = 'ca-app-pub-3940256099942544'
    $knownGoogleSampleValues = @(
        'ca-app-pub-3940256099942544~3347511713',
        'ca-app-pub-3940256099942544/6300978111',
        'ca-app-pub-3940256099942544/5224354917',
        'ca-app-pub-3940256099942544/9257395921'
    )

    if ($knownGoogleSampleValues -contains $normalized) {
        return $true
    }

    return $normalized.StartsWith("$googleTestPublisher~", [System.StringComparison]::Ordinal) -or
        $normalized.StartsWith("$googleTestPublisher/", [System.StringComparison]::Ordinal)
}

function Invoke-Flutter {
    param([string[]]$Arguments)

    Push-Location $workspace
    try {
        & .\scripts\flutter_ascii.cmd @Arguments
        if ($LASTEXITCODE -ne 0) {
            throw "Flutter command failed: flutter $($Arguments[0])"
        }
    } finally {
        Pop-Location
    }
}

$androidDir = Join-Path $workspace 'android'
$releaseProperties = Get-PropertiesMap -Path (Join-Path $androidDir 'release.properties')
$keyProperties = Get-PropertiesMap -Path (Join-Path $androidDir 'key.properties')
$localProperties = Get-PropertiesMap -Path (Join-Path $androidDir 'local.properties')
$pubspecVersion = Get-PubspecVersionInfo -PubspecPath (Join-Path $workspace 'pubspec.yaml')

$localVersionName = (Get-ConfiguredValue -Name 'flutter.versionName' -FallbackMap $localProperties)
$localVersionCode = (Get-ConfiguredValue -Name 'flutter.versionCode' -FallbackMap $localProperties)

if (-not [string]::IsNullOrWhiteSpace($localVersionName) -and $localVersionName -ne $pubspecVersion.VersionName) {
    throw "Version mismatch: local.properties flutter.versionName=$localVersionName but pubspec versionName=$($pubspecVersion.VersionName)."
}

if (-not [string]::IsNullOrWhiteSpace($localVersionCode) -and $localVersionCode -ne $pubspecVersion.VersionCode) {
    throw "Version mismatch: local.properties flutter.versionCode=$localVersionCode but pubspec versionCode=$($pubspecVersion.VersionCode)."
}

Write-Host "Resolved release versionName=$($pubspecVersion.VersionName), versionCode=$($pubspecVersion.VersionCode) from pubspec.yaml"

$requiredReleaseKeys = @(
    'ADMOB_ANDROID_APP_ID',
    'ADMOB_ANDROID_BANNER_AD_UNIT_ID',
    'ADMOB_ANDROID_REWARDED_AD_UNIT_ID',
    'ADMOB_ANDROID_APP_OPEN_AD_UNIT_ID',
    'REMOVE_ADS_PRODUCT_ID',
    'BILLING_BACKEND_BASE_URL',
    'BILLING_BACKEND_SIGNING_PUBLIC_KEY_B64',
    'BILLING_BACKEND_TLS_PINS',
    'PLAY_INTEGRITY_CLOUD_PROJECT_NUMBER',
    'EXPECTED_RELEASE_SIGNING_CERT_SHA256',
    'PRIVACY_POLICY_URL'
)

$optionalReleaseKeys = @(
    'REFERRAL_DEEP_LINK_HOST',
    'REFERRAL_BACKEND_BASE_URL',
    'REFERRAL_BACKEND_TLS_PINS',
    'GOOGLE_SIGN_IN_SERVER_CLIENT_ID',
    'ACCOUNT_DELETION_URL',
    'ISSUE_REPORT_ENDPOINT',
    'ISSUE_REPORT_AUTH_SESSION_ENDPOINT',
    'ISSUE_REPORT_TLS_PINS',
    'SYNC_ENDPOINT',
    'SYNC_AUTH_SESSION_ENDPOINT',
    'SYNC_ALLOWED_ENDPOINTS',
    'SYNC_TLS_PINS',
    'LOCKIN_LOCAL_AI_ENDPOINT',
    'LOCKIN_ALLOW_LOCAL_AI_LOOPBACK_IN_PROD',
    'LOCKIN_LOCAL_AI_TRUST_TOKEN'
)

$resolvedReleaseConfig = @{}
$missingReleaseConfig = @()
foreach ($key in $requiredReleaseKeys) {
    $value = Get-ConfiguredValue -Name $key -FallbackMap $releaseProperties
    if ([string]::IsNullOrWhiteSpace($value)) {
        $missingReleaseConfig += $key
    }
    $resolvedReleaseConfig[$key] = $value
}

foreach ($key in $optionalReleaseKeys) {
    $resolvedReleaseConfig[$key] = Get-ConfiguredValue -Name $key -FallbackMap $releaseProperties
}

if ($missingReleaseConfig.Count -gt 0) {
    throw "Missing required release configuration values: $($missingReleaseConfig -join ', '). Set env vars or define android/release.properties."
}

$admobAppId = $resolvedReleaseConfig['ADMOB_ANDROID_APP_ID']
$bannerAdUnitId = $resolvedReleaseConfig['ADMOB_ANDROID_BANNER_AD_UNIT_ID']
$rewardedAdUnitId = $resolvedReleaseConfig['ADMOB_ANDROID_REWARDED_AD_UNIT_ID']
$appOpenAdUnitId = $resolvedReleaseConfig['ADMOB_ANDROID_APP_OPEN_AD_UNIT_ID']

if (-not (Test-ValidAdmobAppId -Value $admobAppId)) {
    throw 'ADMOB_ANDROID_APP_ID must match ca-app-pub-<publisherId>~<appId>.'
}

if (-not (Test-ValidAdmobAdUnitId -Value $bannerAdUnitId)) {
    throw 'ADMOB_ANDROID_BANNER_AD_UNIT_ID must match ca-app-pub-<publisherId>/<adUnitId>.'
}

if (-not (Test-ValidAdmobAdUnitId -Value $rewardedAdUnitId)) {
    throw 'ADMOB_ANDROID_REWARDED_AD_UNIT_ID must match ca-app-pub-<publisherId>/<adUnitId>.'
}

if (-not (Test-ValidAdmobAdUnitId -Value $appOpenAdUnitId)) {
    throw 'ADMOB_ANDROID_APP_OPEN_AD_UNIT_ID must match ca-app-pub-<publisherId>/<adUnitId>.'
}

$googleSampleAdKeys = @()
foreach ($key in @(
    'ADMOB_ANDROID_APP_ID',
    'ADMOB_ANDROID_BANNER_AD_UNIT_ID',
    'ADMOB_ANDROID_REWARDED_AD_UNIT_ID',
    'ADMOB_ANDROID_APP_OPEN_AD_UNIT_ID'
)) {
    if (Test-IsGoogleSampleAdmobValue -Value $resolvedReleaseConfig[$key]) {
        $googleSampleAdKeys += $key
    }
}

if ($googleSampleAdKeys.Count -gt 0) {
    throw "Google sample AdMob values are not allowed for release builds: $($googleSampleAdKeys -join ', ')."
}

if (-not (Test-ValidHttpsUrl -Value $resolvedReleaseConfig['BILLING_BACKEND_BASE_URL'])) {
    throw 'BILLING_BACKEND_BASE_URL must be a valid HTTPS URL.'
}

if (-not (Test-ValidBase64 -Value $resolvedReleaseConfig['BILLING_BACKEND_SIGNING_PUBLIC_KEY_B64'])) {
    throw 'BILLING_BACKEND_SIGNING_PUBLIC_KEY_B64 must be valid Base64.'
}

if (-not (Test-ValidPinSet -Pins $resolvedReleaseConfig['BILLING_BACKEND_TLS_PINS'])) {
    throw 'BILLING_BACKEND_TLS_PINS must contain valid SHA-256 pins (sha256/<base64>, raw base64, or 64-char hex).'
}

$projectNumberRaw = $resolvedReleaseConfig['PLAY_INTEGRITY_CLOUD_PROJECT_NUMBER']
$projectNumber = 0L
if (-not [long]::TryParse($projectNumberRaw, [ref]$projectNumber) -or $projectNumber -le 0) {
    throw 'PLAY_INTEGRITY_CLOUD_PROJECT_NUMBER must be a positive integer.'
}

$normalizedSigningDigest = $resolvedReleaseConfig['EXPECTED_RELEASE_SIGNING_CERT_SHA256'].Replace(':', '').Trim().ToLowerInvariant()
if ($normalizedSigningDigest -notmatch '^[0-9a-f]{64}$') {
    throw 'EXPECTED_RELEASE_SIGNING_CERT_SHA256 must be a 64-character SHA-256 hex digest.'
}

$issueReportEndpoint = $resolvedReleaseConfig['ISSUE_REPORT_ENDPOINT']
$issueReportAuthSessionEndpoint = $resolvedReleaseConfig['ISSUE_REPORT_AUTH_SESSION_ENDPOINT']
$issueReportTlsPins = $resolvedReleaseConfig['ISSUE_REPORT_TLS_PINS']

if (-not [string]::IsNullOrWhiteSpace($issueReportEndpoint)) {
    if (-not (Test-ValidHttpsUrl -Value $issueReportEndpoint)) {
        throw 'ISSUE_REPORT_ENDPOINT must be a valid HTTPS URL when configured.'
    }

    if (-not (Test-ValidPinSet -Pins $issueReportTlsPins)) {
        throw 'ISSUE_REPORT_TLS_PINS must contain valid SHA-256 pins when ISSUE_REPORT_ENDPOINT is configured.'
    }

    if (-not [string]::IsNullOrWhiteSpace($issueReportAuthSessionEndpoint)) {
        if (-not (Test-ValidHttpsUrl -Value $issueReportAuthSessionEndpoint)) {
            throw 'ISSUE_REPORT_AUTH_SESSION_ENDPOINT must be a valid HTTPS URL when configured.'
        }

        if (-not (Test-SameHttpsOrigin -Left $issueReportEndpoint -Right $issueReportAuthSessionEndpoint)) {
            throw 'ISSUE_REPORT_AUTH_SESSION_ENDPOINT must use the same HTTPS host and port as ISSUE_REPORT_ENDPOINT.'
        }
    }
} elseif (-not [string]::IsNullOrWhiteSpace($issueReportAuthSessionEndpoint) -or -not [string]::IsNullOrWhiteSpace($issueReportTlsPins)) {
    throw 'ISSUE_REPORT_ENDPOINT must be set when ISSUE_REPORT_AUTH_SESSION_ENDPOINT or ISSUE_REPORT_TLS_PINS is provided.'
}

$syncEndpoint = $resolvedReleaseConfig['SYNC_ENDPOINT']
$syncAuthSessionEndpoint = $resolvedReleaseConfig['SYNC_AUTH_SESSION_ENDPOINT']
$syncAllowedEndpoints = $resolvedReleaseConfig['SYNC_ALLOWED_ENDPOINTS']
$syncTlsPins = $resolvedReleaseConfig['SYNC_TLS_PINS']

if (-not [string]::IsNullOrWhiteSpace($syncEndpoint)) {
    if (-not (Test-ValidHttpsUrl -Value $syncEndpoint)) {
        throw 'SYNC_ENDPOINT must be a valid HTTPS URL when configured.'
    }

    if (-not (Test-ValidPinSet -Pins $syncTlsPins)) {
        throw 'SYNC_TLS_PINS must contain valid SHA-256 pins when SYNC_ENDPOINT is configured.'
    }

    if (-not [string]::IsNullOrWhiteSpace($syncAuthSessionEndpoint)) {
        if (-not (Test-ValidHttpsUrl -Value $syncAuthSessionEndpoint)) {
            throw 'SYNC_AUTH_SESSION_ENDPOINT must be a valid HTTPS URL when configured.'
        }

        if (-not (Test-SameHttpsOrigin -Left $syncEndpoint -Right $syncAuthSessionEndpoint)) {
            throw 'SYNC_AUTH_SESSION_ENDPOINT must use the same HTTPS host and port as SYNC_ENDPOINT.'
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($syncAllowedEndpoints) -and -not (Test-ValidHttpsUrlList -Value $syncAllowedEndpoints)) {
        throw 'SYNC_ALLOWED_ENDPOINTS must contain valid HTTPS URLs when configured.'
    }
} elseif (
    -not [string]::IsNullOrWhiteSpace($syncAuthSessionEndpoint) -or
    -not [string]::IsNullOrWhiteSpace($syncAllowedEndpoints) -or
    -not [string]::IsNullOrWhiteSpace($syncTlsPins)
) {
    throw 'SYNC_ENDPOINT must be set when SYNC_AUTH_SESSION_ENDPOINT, SYNC_ALLOWED_ENDPOINTS, or SYNC_TLS_PINS is provided.'
}

$allowLocalAiLoopbackInProd = $resolvedReleaseConfig['LOCKIN_ALLOW_LOCAL_AI_LOOPBACK_IN_PROD']
$localAiEndpoint = $resolvedReleaseConfig['LOCKIN_LOCAL_AI_ENDPOINT']
$localAiTrustToken = $resolvedReleaseConfig['LOCKIN_LOCAL_AI_TRUST_TOKEN']

if (-not [string]::IsNullOrWhiteSpace($allowLocalAiLoopbackInProd) -and -not (Test-ValidBooleanString -Value $allowLocalAiLoopbackInProd)) {
    throw 'LOCKIN_ALLOW_LOCAL_AI_LOOPBACK_IN_PROD must be true or false when configured.'
}

$localAiLoopbackEnabled =
    -not [string]::IsNullOrWhiteSpace($allowLocalAiLoopbackInProd) -and
    $allowLocalAiLoopbackInProd.Trim().ToLowerInvariant() -eq 'true'

if ($localAiLoopbackEnabled) {
    if (-not (Test-ValidLoopbackHttpUrl -Value $localAiEndpoint)) {
        throw 'LOCKIN_LOCAL_AI_ENDPOINT must be an absolute http/https loopback URL when LOCKIN_ALLOW_LOCAL_AI_LOOPBACK_IN_PROD is true.'
    }

    if ([string]::IsNullOrWhiteSpace($localAiTrustToken) -or $localAiTrustToken.Trim().Length -lt 20) {
        throw 'LOCKIN_LOCAL_AI_TRUST_TOKEN must be at least 20 characters when LOCKIN_ALLOW_LOCAL_AI_LOOPBACK_IN_PROD is true.'
    }
}

if (-not (Test-ValidHttpsUrl -Value $resolvedReleaseConfig['PRIVACY_POLICY_URL'])) {
    throw 'PRIVACY_POLICY_URL must be a public HTTPS URL.'
}

$referralDeepLinkHost = $resolvedReleaseConfig['REFERRAL_DEEP_LINK_HOST']
if (-not [string]::IsNullOrWhiteSpace($referralDeepLinkHost)) {
    $normalizedReferralDeepLinkHost = $referralDeepLinkHost.Trim().ToLowerInvariant()
    if (-not (Test-ValidHostname -Value $normalizedReferralDeepLinkHost)) {
        throw 'REFERRAL_DEEP_LINK_HOST must be a valid hostname without scheme, path, or port when configured.'
    }

    $resolvedReleaseConfig['REFERRAL_DEEP_LINK_HOST'] = $normalizedReferralDeepLinkHost
}

$dartDefineKeys = @(
    'REFERRAL_DEEP_LINK_HOST',
    'REFERRAL_BACKEND_BASE_URL',
    'REFERRAL_BACKEND_TLS_PINS',
    'GOOGLE_SIGN_IN_SERVER_CLIENT_ID',
    'ACCOUNT_DELETION_URL',
    'PRIVACY_POLICY_URL',
    'ISSUE_REPORT_ENDPOINT',
    'ISSUE_REPORT_AUTH_SESSION_ENDPOINT',
    'ISSUE_REPORT_TLS_PINS',
    'SYNC_ENDPOINT',
    'SYNC_AUTH_SESSION_ENDPOINT',
    'SYNC_ALLOWED_ENDPOINTS',
    'SYNC_TLS_PINS',
    'LOCKIN_LOCAL_AI_ENDPOINT',
    'LOCKIN_ALLOW_LOCAL_AI_LOOPBACK_IN_PROD',
    'LOCKIN_LOCAL_AI_TRUST_TOKEN'
)

$dartDefineArgs = @()
$appliedDartDefineKeys = @()
foreach ($key in $dartDefineKeys) {
    $value = $resolvedReleaseConfig[$key]
    if (-not [string]::IsNullOrWhiteSpace($value)) {
        $dartDefineArgs += "--dart-define=$key=$value"
        $appliedDartDefineKeys += $key
    }
}

if ($appliedDartDefineKeys.Count -gt 0) {
    Write-Host "Applying release Dart defines for: $($appliedDartDefineKeys -join ', ')"
}

function Resolve-SigningValue {
    param(
        [string]$PropertyName,
        [string[]]$EnvNames
    )

    foreach ($envName in $EnvNames) {
        $envValue = [Environment]::GetEnvironmentVariable($envName)
        if (-not [string]::IsNullOrWhiteSpace($envValue)) {
            return $envValue.Trim()
        }
    }

    if ($keyProperties.ContainsKey($PropertyName) -and -not [string]::IsNullOrWhiteSpace($keyProperties[$PropertyName])) {
        return $keyProperties[$PropertyName].Trim()
    }

    return ''
}

$storeFilePath = Resolve-SigningValue -PropertyName 'storeFile' -EnvNames @('ANDROID_KEYSTORE_PATH', 'ANDROID_KEYSTORE_FILE')
$storePassword = Resolve-SigningValue -PropertyName 'storePassword' -EnvNames @('ANDROID_KEYSTORE_PASSWORD')
$keyAlias = Resolve-SigningValue -PropertyName 'keyAlias' -EnvNames @('ANDROID_KEY_ALIAS')
$keyPassword = Resolve-SigningValue -PropertyName 'keyPassword' -EnvNames @('ANDROID_KEY_PASSWORD')

$missingSigning = @()
if ([string]::IsNullOrWhiteSpace($storeFilePath)) { $missingSigning += 'storeFile/ANDROID_KEYSTORE_PATH' }
if ([string]::IsNullOrWhiteSpace($storePassword)) { $missingSigning += 'storePassword/ANDROID_KEYSTORE_PASSWORD' }
if ([string]::IsNullOrWhiteSpace($keyAlias)) { $missingSigning += 'keyAlias/ANDROID_KEY_ALIAS' }
if ([string]::IsNullOrWhiteSpace($keyPassword)) { $missingSigning += 'keyPassword/ANDROID_KEY_PASSWORD' }

if ($missingSigning.Count -gt 0) {
    throw "Release signing configuration is incomplete: $($missingSigning -join ', ')."
}

$storeFileAbsolute = if ([System.IO.Path]::IsPathRooted($storeFilePath)) {
    $storeFilePath
} else {
    Join-Path $androidDir $storeFilePath
}

if (-not (Test-Path $storeFileAbsolute)) {
    throw "Release keystore file does not exist: $storeFileAbsolute"
}

if ((Get-Item $storeFileAbsolute).PSIsContainer) {
    throw "Release keystore path is invalid: $storeFileAbsolute"
}

$flutterVersion = (Invoke-Flutter -Arguments @('--version', '--machine') | Out-String) | ConvertFrom-Json
if ($flutterVersion.frameworkVersion -ne '3.41.4') {
    throw "Use Flutter 3.41.4 for release builds. Found $($flutterVersion.frameworkVersion)."
}

Invoke-Flutter -Arguments @('pub', 'get', '--enforce-lockfile')

if (-not $SkipAnalyze) {
    Invoke-Flutter -Arguments @('analyze')
}

if (-not $SkipTests) {
    $nativeAssetsManifest = Join-Path $workspace 'build\unit_test_assets\NativeAssetsManifest.json'
    if (Test-Path $nativeAssetsManifest) {
        Remove-Item -Path $nativeAssetsManifest -Force
    }
    Invoke-Flutter -Arguments @('test', '--no-pub')
}

if (-not $SkipAab -or -not $SkipApk) {
    $splitRootAbsolute = Join-Path $workspace $SplitDebugInfoRoot
    New-Item -Path $splitRootAbsolute -ItemType Directory -Force | Out-Null
}

if (-not $SkipAab) {
    $aabSplitPath = Join-Path $SplitDebugInfoRoot 'aab'
    $aabBuildArgs = @(
        'build',
        'appbundle',
        '--release',
        '--obfuscate',
        "--split-debug-info=$aabSplitPath",
        "--build-name=$($pubspecVersion.VersionName)",
        "--build-number=$($pubspecVersion.VersionCode)"
    ) + $dartDefineArgs
    Invoke-Flutter -Arguments $aabBuildArgs

    $aabOutput = Join-Path $workspace 'build\app\outputs\bundle\release\app-release.aab'
    if (-not (Test-Path $aabOutput)) {
        throw "Release AAB artifact was not generated: $aabOutput"
    }
}

if (-not $SkipApk) {
    $apkSplitPath = Join-Path $SplitDebugInfoRoot 'apk'
    $apkBuildArgs = @(
        'build',
        'apk',
        '--release',
        '--obfuscate',
        "--split-debug-info=$apkSplitPath",
        "--build-name=$($pubspecVersion.VersionName)",
        "--build-number=$($pubspecVersion.VersionCode)"
    ) + $dartDefineArgs
    Invoke-Flutter -Arguments $apkBuildArgs

    $apkOutput = Join-Path $workspace 'build\app\outputs\flutter-apk\app-release.apk'
    if (-not (Test-Path $apkOutput)) {
        throw "Release APK artifact was not generated: $apkOutput"
    }
}

Write-Host 'Release preflight and build completed successfully.'
