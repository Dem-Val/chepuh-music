$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$src = Join-Path $repoRoot 'build\windows\x64\runner\Release'
$dst = Join-Path $repoRoot 'ChePuh Music'
$srcExe = Join-Path $src 'chepuh_launcher.exe'

if (-not (Test-Path -LiteralPath $srcExe)) {
    Write-Error "Release build not found: $srcExe"
    exit 1
}

Stop-Process -Name 'chepuh_launcher' -Force -ErrorAction SilentlyContinue
Start-Sleep -Milliseconds 500

if (-not (Test-Path -LiteralPath $dst)) {
    New-Item -ItemType Directory -Path $dst -Force | Out-Null
}

& robocopy $src $dst /MIR /NFL /NDL /NJH /NJS /NC /NS
$rc = $LASTEXITCODE
if ($rc -ge 8) {
    Write-Error "robocopy failed with exit code $rc"
    exit $rc
}

$dstExe = Join-Path $dst 'chepuh_launcher.exe'
$dstAppSo = Join-Path $dst 'data\app.so'
Write-Host "Synced release build to: $dst (robocopy exit code: $rc)"

# Remove stale Start Menu shortcut so chepuh_launcher.exe recreates it with
# the current exe path and updated embedded icon on next launch.
$startMenuLnk = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\ChePuh Launcher.lnk'
if (Test-Path -LiteralPath $startMenuLnk) {
    Remove-Item -LiteralPath $startMenuLnk -Force -ErrorAction SilentlyContinue
}

# Notify Windows Shell/Explorer to flush cached icons immediately.
try {
    $ie4u = Join-Path $env:WINDIR 'System32\ie4uinit.exe'
    if (Test-Path -LiteralPath $ie4u) {
        Start-Process -FilePath $ie4u -ArgumentList '-show' -NoNewWindow -Wait -ErrorAction SilentlyContinue
    }
    Add-Type -Namespace Win32Shell -Name Notify -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("shell32.dll")]
public static extern void SHChangeNotify(int wEventId, int uFlags, System.IntPtr dwItem1, System.IntPtr dwItem2);
'@ -ErrorAction SilentlyContinue
    [Win32Shell.Notify]::SHChangeNotify(0x08000000, 0, [System.IntPtr]::Zero, [System.IntPtr]::Zero)
} catch {}

Get-Item -LiteralPath $dstExe, $dstAppSo | Select-Object FullName, Length, LastWriteTime
