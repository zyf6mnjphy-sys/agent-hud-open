param([switch]$Launch,[switch]$SkipRustBuild)
$ErrorActionPreference = 'Stop'
$name = 'SwiftHUD'
& "$PSScriptRoot\build.ps1" -Test -SkipRustBuild:$SkipRustBuild
$dir = Join-Path $env:LOCALAPPDATA "Programs\$name"
$exe = Join-Path $dir "$name.exe"
$uninstall = Join-Path $dir 'uninstall.ps1'
$key = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\PersonalTools.$name"
if ((Test-Path -LiteralPath $exe) -and !(Test-Path -LiteralPath $key)) { throw "Unmanaged installation at $exe" }
if (Get-Process -Name $name -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe }) {
    throw "Exit $name from the tray first."
}
[IO.Directory]::CreateDirectory($dir) | Out-Null
Copy-Item -LiteralPath "$PSScriptRoot\build\agent-hud-engine.exe" -Destination $dir -Force
Copy-Item -LiteralPath "$PSScriptRoot\build\$name.exe" -Destination $exe -Force
Copy-Item -LiteralPath "$PSScriptRoot\uninstall.ps1" -Destination $uninstall -Force
$programs = [Environment]::GetFolderPath('Programs')
$shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path $programs "$name.lnk"))
$shortcut.TargetPath = $exe
$shortcut.Arguments = '--show'
$shortcut.WorkingDirectory = $dir
$shortcut.Save()
New-Item -Path $key -Force | Out-Null
Set-ItemProperty -LiteralPath $key -Name DisplayName -Value $name
Set-ItemProperty -LiteralPath $key -Name DisplayIcon -Value $exe
Set-ItemProperty -LiteralPath $key -Name InstallLocation -Value $dir
Set-ItemProperty -LiteralPath $key -Name UninstallString -Value "powershell.exe -NoProfile -ExecutionPolicy Bypass -File ""$uninstall"""
Write-Host "Installed $exe"
if ($Launch) { Start-Process -FilePath $exe }
