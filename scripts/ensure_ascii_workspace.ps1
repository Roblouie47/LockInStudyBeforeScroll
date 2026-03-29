param(
    [string]$JunctionPath = 'C:\lockin'
)

$ErrorActionPreference = 'Stop'

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path

if (Test-Path $JunctionPath) {
    $item = Get-Item $JunctionPath -Force
    if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $item.Target) {
        $target = @($item.Target)[0]
        try {
            $resolvedTarget = (Resolve-Path $target).Path
            if ($resolvedTarget -ieq $repoRoot) {
                Write-Output $JunctionPath
                exit 0
            }
        } catch {
        }
    }

    throw "ASCII-safe junction path '$JunctionPath' already exists but does not point to '$repoRoot'."
}

New-Item -ItemType Junction -Path $JunctionPath -Target $repoRoot | Out-Null
Write-Output $JunctionPath
