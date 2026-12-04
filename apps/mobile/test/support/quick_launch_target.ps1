param([Parameter(Mandatory)][string]$Marker, [string]$Shortcut)
$ErrorActionPreference = 'Stop'
if ($Shortcut) {
    $shell = New-Object -ComObject WScript.Shell
    $link = $shell.CreateShortcut($Shortcut)
    $link.TargetPath = Join-Path $PSHOME 'powershell.exe'
    $link.Arguments = '-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}" -Marker "{1}"' -f $PSCommandPath, $Marker
    $link.WindowStyle = 7
    $link.Save()
} else {
    Add-Content -LiteralPath $Marker -Value 'launched'
}
