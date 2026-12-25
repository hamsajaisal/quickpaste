<#
  build-release.ps1

  Rebuilds the two files that people download, from the source in this folder:
    Install-QuickPaste.cmd   the one-file setup, with the script and NVDA's
                             speech library carried inside it
    QuickPaste.zip           the release zip: setup, source, launcher, README, guide

  Run it from this folder:

      powershell -ExecutionPolicy Bypass -File .\build-release.ps1

  Nothing is downloaded and nothing is compiled. The installer is the same
  source, zipped, base64'd and pasted into a batch file, so what people install
  is always exactly the QuickPaste.ps1 in this folder.
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
if (-not $root) { $root = Split-Path -Parent $MyInvocation.MyCommand.Definition }
Set-Location -LiteralPath $root

$sourceFile  = 'QuickPaste.ps1'
$dll64       = 'nvdaControllerClient-x64.dll'
$dll86       = 'nvdaControllerClient-x86.dll'
$licenceFile = 'nvdaControllerClient-LICENSE.txt'
$launcher    = 'QuickPaste.cmd'
$readmeFile  = 'README.txt'
$guideFile   = 'QuickPaste-Guide.html'
$sourcePage  = 'Source.html'
$mitFile     = 'LICENSE'
$installer   = 'Install-QuickPaste.cmd'
$releaseZip  = 'QuickPaste.zip'

foreach ($f in @($sourceFile, $dll64, $dll86, $licenceFile, $launcher, $readmeFile, $guideFile, $sourcePage, $mitFile)) {
    if (-not (Test-Path -LiteralPath $f)) {
        throw "Missing $f. Run this script in the folder that holds the source."
    }
}

try { Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop } catch { }

# where to build: TEMP on Windows, the system temp folder anywhere else
$tmpRoot = $env:TEMP
if (-not $tmpRoot) { $tmpRoot = [System.IO.Path]::GetTempPath() }

function Save-WithCrlf {
    param([string]$Path, [switch]$WithBom)
    $Path = Join-Path $root $Path
    $text = [System.IO.File]::ReadAllText($Path)
    $text = $text.Replace("`r`n", "`n").Replace("`n", "`r`n")
    $enc = New-Object System.Text.UTF8Encoding($WithBom.IsPresent)
    [System.IO.File]::WriteAllText($Path, $text, $enc)
}

# 1. one line ending everywhere, so the files look the same on any machine
Save-WithCrlf $sourceFile -WithBom      # the script keeps its byte order mark: it holds Malayalam
Save-WithCrlf $launcher
Save-WithCrlf $readmeFile
Save-WithCrlf $guideFile
Save-WithCrlf $sourcePage

# 2. the payload: the source and NVDA's speech library, zipped
$stamp = [guid]::NewGuid().ToString()
$stage = Join-Path $tmpRoot ('quickpaste-payload-' + $stamp)
$payloadZip = Join-Path $tmpRoot ('quickpaste-payload-' + $stamp + '.zip')
New-Item -ItemType Directory -Path $stage | Out-Null
try {
    Copy-Item -LiteralPath $sourceFile  -Destination $stage
    Copy-Item -LiteralPath $dll64       -Destination (Join-Path $stage 'nvdaControllerClient-x64.dll')
    Copy-Item -LiteralPath $dll86       -Destination (Join-Path $stage 'nvdaControllerClient-x86.dll')
    Copy-Item -LiteralPath $licenceFile -Destination $stage

    [System.IO.Compression.ZipFile]::CreateFromDirectory(
        $stage, $payloadZip, [System.IO.Compression.CompressionLevel]::Optimal, $false)

    $base64 = [System.Convert]::ToBase64String([System.IO.File]::ReadAllBytes($payloadZip))
    $lines = New-Object System.Collections.Generic.List[string]
    for ($i = 0; $i -lt $base64.Length; $i += 100) {
        $lines.Add($base64.Substring($i, [Math]::Min(100, $base64.Length - $i)))
    }

    # 3. the installer: a batch file that unpacks itself and runs the setup
    $preamble = @'
@echo off
rem Quick Paste setup. Double-click this file once.
rem It copies Quick Paste into your own folder, makes it start with Windows,
rem and starts it. Double-clicking it again later updates it safely.
rem Everything it needs is inside this one file, including NVDA's speech library.
setlocal
set "SELF=%~f0"
powershell -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -Command "Add-Type -AssemblyName System.IO.Compression.FileSystem; $l=[IO.File]::ReadAllLines($env:SELF); $i=[Array]::IndexOf($l,'::PAYLOAD::'); if($i -lt 0){ exit 2 }; $b=($l[($i+1)..($l.Length-1)] -join ''); $g=[guid]::NewGuid().ToString(); $z=Join-Path $env:TEMP ('QuickPaste-'+$g+'.zip'); [IO.File]::WriteAllBytes($z,[Convert]::FromBase64String($b)); $d=Join-Path $env:TEMP ('QuickPaste-Setup-'+$g); [System.IO.Compression.ZipFile]::ExtractToDirectory($z,$d); $p=Join-Path $d 'QuickPaste.ps1'; try { & $p -Install } catch { Add-Type -AssemblyName System.Windows.Forms; [void][System.Windows.Forms.MessageBox]::Show([string]$_.Exception.Message, 'Quick Paste setup failed') }; Remove-Item -LiteralPath $d -Recurse -Force -ErrorAction SilentlyContinue; Remove-Item -LiteralPath $z -Force -ErrorAction SilentlyContinue"
exit /b 0
::PAYLOAD::
'@
    $text = $preamble.Replace("`r`n", "`n").Replace("`n", "`r`n")
    if (-not $text.EndsWith("`r`n")) { $text += "`r`n" }
    $text += ($lines -join "`r`n") + "`r`n"
    [System.IO.File]::WriteAllText((Join-Path $root $installer), $text, (New-Object System.Text.ASCIIEncoding))
}
finally {
    Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $payloadZip -Force -ErrorAction SilentlyContinue
}

# 4. the release zip
$relStage = Join-Path $tmpRoot ('quickpaste-release-' + $stamp)
New-Item -ItemType Directory -Path $relStage | Out-Null
try {
    foreach ($f in @($installer, $sourceFile, $launcher, $readmeFile, $guideFile, $sourcePage, $mitFile)) {
        Copy-Item -LiteralPath $f -Destination $relStage
    }
    if (Test-Path -LiteralPath $releaseZip) { Remove-Item -LiteralPath $releaseZip -Force }
    [System.IO.Compression.ZipFile]::CreateFromDirectory(
        $relStage, (Join-Path $root $releaseZip), [System.IO.Compression.CompressionLevel]::Optimal, $false)
}
finally {
    Remove-Item -LiteralPath $relStage -Recurse -Force -ErrorAction SilentlyContinue
}

# 5. say what was made, with hashes, so two builds can be compared
foreach ($f in @($installer, $releaseZip, $sourceFile, $launcher, $readmeFile, $guideFile, $sourcePage)) {
    $full = Join-Path $root $f
    $hash = (Get-FileHash -LiteralPath $full -Algorithm SHA256).Hash.ToLower()
    $size = (Get-Item -LiteralPath $full).Length
    Write-Host ('{0,-28} {1,9} bytes  sha256 {2}' -f $f, $size, $hash.Substring(0, 16))
}
Write-Host ''
Write-Host 'Done. Upload QuickPaste.zip as the release download.'
