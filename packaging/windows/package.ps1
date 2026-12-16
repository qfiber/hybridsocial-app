# Packs the Windows release build as an installer and a portable zip, in build/dist/.
#
#   flutter build windows --release; packaging/windows/package.ps1
#
# Needs Visual Studio (for its C++ runtime) and Inno Setup 6.
$ErrorActionPreference = 'Stop'
Set-Location "$PSScriptRoot/../.."

$version = (Select-String -Path pubspec.yaml -Pattern '^version: *([^+\s]+)').Matches[0].Groups[1].Value
$app = 'build/windows/x64/runner/Release'
$out = 'build/dist'
New-Item -ItemType Directory -Force $out | Out-Null

# The C++ runtime beside the app, so that nothing needs installing first.
$vs = & "${env:ProgramFiles(x86)}/Microsoft Visual Studio/Installer/vswhere.exe" -latest -property installationPath
$crt = Get-ChildItem "$vs/VC/Redist/MSVC/*/x64/Microsoft.VC*.CRT" -Directory | Sort-Object FullName | Select-Object -Last 1
if (-not $crt) { throw 'No C++ runtime found in Visual Studio' }
Copy-Item "$crt/msvcp140.dll", "$crt/vcruntime140.dll", "$crt/vcruntime140_1.dll" $app
Copy-Item LICENSE "$app/LICENSE.txt"

Compress-Archive -Force "$app/*" "$out/HybridSocial-$version-windows-x64.zip"

$iscc = "${env:ProgramFiles(x86)}/Inno Setup 6/ISCC.exe"
if (-not (Test-Path $iscc)) { choco install innosetup --no-progress -y; if ($LASTEXITCODE) { throw 'Inno Setup did not install' } }
& $iscc /Q "/DVersion=$version" packaging/windows/hybridsocial.iss
if ($LASTEXITCODE) { throw "Inno Setup: $LASTEXITCODE" }
Get-ChildItem $out
