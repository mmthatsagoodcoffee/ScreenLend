# Builds build\ScreenLend.exe with the C# compiler that ships with Windows (.NET Framework 4.x).
# No SDK or packages needed. The app draws its own icon, so the build runs twice:
# pass 1 produces an exe that can write the .ico, pass 2 embeds it.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$out = Join-Path $root 'build'
New-Item -ItemType Directory -Force $out | Out-Null

$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path $csc)) { throw "csc.exe not found at $csc" }
$src = Get-ChildItem (Join-Path $PSScriptRoot 'src') -Filter *.cs | ForEach-Object { $_.FullName }
$refs = '/r:System.Windows.Forms.dll', '/r:System.Drawing.dll', '/r:System.Security.dll'
$exe = Join-Path $out 'ScreenLend.exe'
$ico = Join-Path $out 'ScreenLend.ico'
$tmp = Join-Path $out 'ScreenLend-pass1.exe'

& $csc /nologo /target:winexe /optimize /platform:x64 $refs "/out:$tmp" $src
if ($LASTEXITCODE -ne 0) { throw 'compile failed (pass 1)' }
Start-Process $tmp -ArgumentList '--write-ico', "`"$ico`"" -Wait
if (-not (Test-Path $ico)) { throw 'icon was not written' }

& $csc /nologo /target:winexe /optimize /platform:x64 "/win32icon:$ico" $refs "/out:$exe" $src
if ($LASTEXITCODE -ne 0) { throw 'compile failed (pass 2)' }
Remove-Item $tmp -Force

$p = Start-Process $exe -ArgumentList '--self-test' -Wait -PassThru
if ($p.ExitCode -ne 0) { throw "self-test failed ($($p.ExitCode) checks)" }
Write-Host "Built $exe (self-test passed)"
