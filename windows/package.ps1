param([long]$BuildId = 0)
$ErrorActionPreference = 'Stop'
$name = 'SwiftHUD'
$version = Join-Path $PSScriptRoot 'WindowsUpdate.cs'
$source = [IO.File]::ReadAllText($version)
try {
    if (!$source.Contains('Current = 0L')) { throw 'Missing version marker' }
    [IO.File]::WriteAllText($version,$source.Replace('Current = 0L',"Current = $($BuildId)L"))
    & "$PSScriptRoot\build.ps1" -Test
} finally {
    [IO.File]::WriteAllText($version,$source)
}
$stage = Join-Path $PSScriptRoot ('build\package-'+[guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($stage) | Out-Null
foreach ($file in @("$name.exe","agent-hud-engine.exe")) {
    Copy-Item -LiteralPath "$PSScriptRoot\build\$file" -Destination $stage
}
Copy-Item "$PSScriptRoot\uninstall.ps1" $stage
$script = [IO.File]::ReadAllText("$PSScriptRoot\install.ps1")
$body = $script.Substring($script.IndexOf('$dir = Join-Path')).Replace('build\','')
$header = @'
param([switch]$Launch,[int]$WaitFor)
$ErrorActionPreference = 'Stop'
$name = 'SwiftHUD'
try {
    if ($WaitFor) {
        $old = Get-Process -Id $WaitFor -ErrorAction SilentlyContinue
        if ($old -and !$old.WaitForExit(30000)) { throw "Exit $name first." }
    }
'@
$tail = @'
} catch {
    Add-Type -AssemblyName System.Windows.Forms
    [System.Windows.Forms.MessageBox]::Show($_.Exception.Message,$name) | Out-Null
    exit 1
}
'@
[IO.File]::WriteAllText("$stage\install.ps1",($header + [Environment]::NewLine + $body + [Environment]::NewLine + $tail))
[IO.File]::WriteAllText("$stage\Install.cmd",'@powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" -Launch')
Compress-Archive -Path "$stage\*" -DestinationPath "$PSScriptRoot\build\$name-windows-x64.zip" -Force
