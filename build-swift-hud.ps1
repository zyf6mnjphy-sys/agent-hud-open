# Windows counterpart of build-swift-hud.sh for the personal desktop app.
param([switch]$BuildOnly, [switch]$SkipRustBuild, [switch]$Launch)
$ErrorActionPreference = 'Stop'
if ($BuildOnly) {
    & "$PSScriptRoot\windows\build.ps1" -Test -SkipRustBuild:$SkipRustBuild
} else {
    & "$PSScriptRoot\windows\install.ps1" -SkipRustBuild:$SkipRustBuild -Launch:$Launch
}
