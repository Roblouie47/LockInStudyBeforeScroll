param(
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$FlutterArgs
)

$ErrorActionPreference = 'Stop'

$ensureScript = Join-Path $PSScriptRoot 'ensure_ascii_workspace.ps1'
$asciiWorkspace = (& $ensureScript).Trim()

$flutterBinary = 'C:\flutter\bin\flutter.bat'
if (-not (Test-Path $flutterBinary)) {
    $flutterCommand = Get-Command flutter -ErrorAction SilentlyContinue
    if (-not $flutterCommand) {
        throw 'Flutter SDK was not found at C:\flutter\bin\flutter.bat and flutter is not available on PATH.'
    }
    $flutterBinary = $flutterCommand.Source
}

Push-Location $asciiWorkspace
try {
    & $flutterBinary @FlutterArgs
    exit $LASTEXITCODE
} finally {
    Pop-Location
}
