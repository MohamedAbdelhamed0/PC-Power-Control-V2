$ErrorActionPreference = 'Stop'
$workspace = Split-Path -Parent $PSScriptRoot
$crate = Join-Path $workspace 'apps/desktop/rust_host'
$hostForTest = Join-Path $crate 'target/debug/pc_power_host.exe'
$previousHost = $env:PC_POWER_HOST_TEST_EXE

function Invoke-Check {
    param([string]$Command, [string[]]$Arguments)
    & $Command @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "$Command $($Arguments -join ' ') exited with $LASTEXITCODE."
    }
}

Push-Location $workspace
try {
    Invoke-Check flutter @('pub', 'get')
    Invoke-Check cargo @('fmt', '--check', '--manifest-path', "$crate/Cargo.toml")
    Invoke-Check cargo @('test', '--locked', '--manifest-path', "$crate/Cargo.toml")
    if ($env:OS -eq 'Windows_NT') {
        Invoke-Check cargo @('build', '--locked', '--manifest-path', "$crate/Cargo.toml", '--target-dir', "$crate/target")
        $env:PC_POWER_HOST_TEST_EXE = $hostForTest
    }
    foreach ($package in @('packages/pc_power_ui', 'apps/mobile', 'apps/desktop')) {
        Push-Location $package
        try {
            Invoke-Check flutter @('analyze', '--no-pub')
            Invoke-Check flutter @('test', '--no-pub')
        } finally {
            Pop-Location
        }
    }
} finally {
    $env:PC_POWER_HOST_TEST_EXE = $previousHost
    Pop-Location
}
