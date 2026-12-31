param([switch]$Test,[switch]$SkipRustBuild)
$ErrorActionPreference = 'Stop'
$name = 'SwiftHUD'
$framework = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319'
$csc = Join-Path $framework 'csc.exe'
if (!(Test-Path -LiteralPath $csc)) { throw 'Requires Windows x64 with .NET Framework 4.8.' }
$out = Join-Path $PSScriptRoot 'build'
[IO.Directory]::CreateDirectory($out) | Out-Null
$exe = Join-Path $out "$name.exe"
$files = (Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.cs' -File).FullName
$refs = @('System.Windows.Forms','System.Drawing','System.Web.Extensions','System.Security','System.Net.Http','System.Management','System.IO.Compression')
$options = @($refs | ForEach-Object { "/r:$_.dll" })

$root = Split-Path -Parent $PSScriptRoot
$assets = Join-Path $root "src\packages\hud\src\assets"
Get-ChildItem -LiteralPath $assets -Filter "*.png" | ForEach-Object { $options += "/resource:$($_.FullName),$($_.Name)" }
if (!$SkipRustBuild) {
    Push-Location $root
    try {
        & cargo build --release --locked -p agent-hud-engine
        if ($LASTEXITCODE) { throw "Engine build failed" }
    } finally { Pop-Location }
}
Copy-Item -LiteralPath "$root\target\release\agent-hud-engine.exe" -Destination $out -Force

& $csc /nologo /target:winexe /platform:x64 /optimize+ /codepage:65001 "/win32icon:$PSScriptRoot\app.ico" "/out:$exe" @options @files
if ($LASTEXITCODE) { throw "Compilation failed for $name" }
if ($Test) {
    foreach ($arg in '--self-test','--smoke-test','--engine-test') {
        $p = Start-Process -FilePath $exe -ArgumentList $arg -PassThru -WindowStyle Hidden
        if (!$p.WaitForExit(60000)) { $p.Kill(); throw "$name $arg timed out" }
        if ($p.ExitCode -ne 0) { throw "$name $arg failed ($($p.ExitCode))" }
        Write-Host "$name $arg OK"
    }
}
