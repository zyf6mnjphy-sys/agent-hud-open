$ErrorActionPreference = 'Stop'
$name = 'SwiftHUD'
$dir = Join-Path $env:LOCALAPPDATA "Programs\$name"
$exe = Join-Path $dir "$name.exe"
$key = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\PersonalTools.$name"
if (!(Test-Path -LiteralPath $key)) { throw "No registered installation for $name" }
if (Get-Process -Name $name -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe }) {
    Add-Type -AssemblyName System.Windows.Forms
    [System.Windows.Forms.MessageBox]::Show("Exit $name from the tray first.", $name) | Out-Null
    exit 1
}

$runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
if (Test-Path -LiteralPath $runKey) {
    Remove-ItemProperty -LiteralPath $runKey -Name "PersonalTools.$name" -ErrorAction SilentlyContinue
}
$link = Join-Path ([Environment]::GetFolderPath('Programs')) "$name.lnk"
foreach ($path in $exe,$link,(Join-Path $dir "agent-hud-engine.exe"),(Join-Path $dir 'uninstall.ps1')) {
    if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force }
}
if ([IO.Directory]::Exists($dir) -and ![IO.Directory]::GetFileSystemEntries($dir).Length) { [IO.Directory]::Delete($dir) }
Remove-Item -LiteralPath $key
Write-Host "Uninstalled $name. User data retained."
