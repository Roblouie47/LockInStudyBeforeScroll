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

function Invoke-Flutter {
    param([string[]]$Arguments)

    Push-Location $workspace
    try {
        & .\scripts\flutter_ascii.cmd @Arguments
        if ($LASTEXITCODE -ne 0) {
            throw "Flutter command failed: flutter $($Arguments -join ' ')"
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
    'ADMOB_ANDROID_REWARDED_AD_UNIT_ID',
    'ADMOB_ANDROID_APP_OPEN_AD_UNIT_ID',
    'REMOVE_ADS_PRODUCT_ID',
    'BILLING_BACKEND_BASE_URL',
    'BILLING_BACKEND_SIGNING_PUBLIC_KEY_B64',
    'BILLING_BACKEND_TLS_PINS',
    'PLAY_INTEGRITY_CLOUD_PROJECT_NUMBER',
    'EXPECTED_RELEASE_SIGNING_CERT_SHA256'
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

if ($missingReleaseConfig.Count -gt 0) {
    throw "Missing required release configuration values: $($missingReleaseConfig -join ', '). Set env vars or define android/release.properties."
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
    Invoke-Flutter -Arguments @(
        'build',
        'appbundle',
        '--release',
        '--obfuscate',
        "--split-debug-info=$aabSplitPath",
        "--build-name=$($pubspecVersion.VersionName)",
        "--build-number=$($pubspecVersion.VersionCode)"
    )

    $aabOutput = Join-Path $workspace 'build\app\outputs\bundle\release\app-release.aab'
    if (-not (Test-Path $aabOutput)) {
        throw "Release AAB artifact was not generated: $aabOutput"
    }
}

if (-not $SkipApk) {
    $apkSplitPath = Join-Path $SplitDebugInfoRoot 'apk'
    Invoke-Flutter -Arguments @(
        'build',
        'apk',
        '--release',
        '--obfuscate',
        "--split-debug-info=$apkSplitPath",
        "--build-name=$($pubspecVersion.VersionName)",
        "--build-number=$($pubspecVersion.VersionCode)"
    )

    $apkOutput = Join-Path $workspace 'build\app\outputs\flutter-apk\app-release.apk'
    if (-not (Test-Path $apkOutput)) {
        throw "Release APK artifact was not generated: $apkOutput"
    }
}

Write-Host 'Release preflight and build completed successfully.'
