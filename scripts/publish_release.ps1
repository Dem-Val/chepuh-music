param(
    [Parameter(Mandatory = $true)]
    [string]$Version,

    [string]$Notes = "",

    [string]$Repo = "",

    [switch]$SkipFlutterBuild,

    [switch]$SkipGitHubUpload
)

$ErrorActionPreference = "Stop"

$ProjectRoot = Split-Path -Parent $PSScriptRoot
$DistDir = Join-Path $ProjectRoot "dist"
$SetupExe = Join-Path $DistDir "ChePuhMusic-Setup.exe"
$ManifestPath = Join-Path $DistDir "update.json"
$IssPath = Join-Path $PSScriptRoot "chepuh_setup.iss"
$SyncScript = Join-Path $PSScriptRoot "sync_release_build.ps1"

function Find-ToolPath([string]$Name, [string[]]$Candidates) {
    $cmd = Get-Command $Name -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    foreach ($candidate in $Candidates) {
        if (Test-Path $candidate) { return $candidate }
    }
    return $null
}

$CleanVersion = $Version.TrimStart('v', 'V').Trim()
if ([string]::IsNullOrWhiteSpace($CleanVersion)) {
    throw "Version must not be empty."
}

# Environment strictly on D: to save C: space
$env:PATH = "D:\flutter\bin;$env:PATH"
$env:PUB_CACHE = "D:\flutter_pub_cache"
$env:TEMP = "D:\temp"
$env:TMP = "D:\temp"

Write-Host "==> Preparing ChePuh Music v$CleanVersion..." -ForegroundColor Cyan

# Close running instance so files are unlocked
$running = Get-Process -Name "chepuh_launcher" -ErrorAction SilentlyContinue
if ($running) {
    Write-Host "==> Closing running chepuh_launcher.exe..." -ForegroundColor Yellow
    $running | Stop-Process -Force
    Start-Sleep -Milliseconds 600
}

if (-not $SkipFlutterBuild) {
    Write-Host "==> Building Flutter Windows Release..." -ForegroundColor Cyan
    Push-Location $ProjectRoot
    try {
        & flutter build windows --release
        if ($LASTEXITCODE -ne 0) {
            throw "flutter build windows --release failed with exit code $LASTEXITCODE"
        }
    } finally {
        Pop-Location
    }

    Write-Host "==> Syncing release folder (ChePuh Music)..." -ForegroundColor Cyan
    & powershell -ExecutionPolicy Bypass -File $SyncScript
    if ($LASTEXITCODE -ne 0) {
        throw "sync_release_build.ps1 failed with exit code $LASTEXITCODE"
    }
} else {
    Write-Host "==> Skipping Flutter build (-SkipFlutterBuild specified)." -ForegroundColor Yellow
    if (-not (Test-Path (Join-Path $ProjectRoot "ChePuh Music\chepuh_launcher.exe"))) {
        throw "ChePuh Music\chepuh_launcher.exe not found. Run without -SkipFlutterBuild first."
    }
}

$IsccPath = Find-ToolPath "ISCC" @(
    "D:\InnoSetup\ISCC.exe",
    "C:\Program Files (x86)\Inno Setup 6\ISCC.exe",
    "C:\Program Files\Inno Setup 6\ISCC.exe"
)
if (-not $IsccPath) {
    throw "ISCC.exe (Inno Setup 6) not found. Install JRSoftware.InnoSetup first."
}

New-Item -ItemType Directory -Force -Path $DistDir | Out-Null
Write-Host "==> Compiling single-file installer with Inno Setup ($IsccPath)..." -ForegroundColor Cyan
& $IsccPath "/DMyAppVersion=$CleanVersion" $IssPath
if ($LASTEXITCODE -ne 0) {
    throw "Inno Setup compilation failed with exit code $LASTEXITCODE"
}

if (-not (Test-Path $SetupExe)) {
    throw "Expected installer not found at $SetupExe"
}

$SetupItem = Get-Item $SetupExe
$Sha256 = (Get-FileHash -Path $SetupExe -Algorithm SHA256).Hash.ToLowerInvariant()
$SizeMb = [math]::Round($SetupItem.Length / 1MB, 2)
Write-Host "==> Built: $SetupExe ($SizeMb MB)" -ForegroundColor Green
Write-Host "==> SHA-256: $Sha256" -ForegroundColor Green

# Infer GitHub repo from UpdateService.githubRepo or git origin if not supplied
if ([string]::IsNullOrWhiteSpace($Repo)) {
    $updateServicePath = Join-Path $ProjectRoot "lib\core\services\update_service.dart"
    if (Test-Path $updateServicePath) {
        $match = Select-String -Path $updateServicePath -Pattern "static const String githubRepo = '([^']+)';" | Select-Object -First 1
        if ($match) {
            $Repo = $match.Matches[0].Groups[1].Value
        }
    }
}

if ([string]::IsNullOrWhiteSpace($Repo)) {
    try {
        $originUrl = (& git -C $ProjectRoot remote get-url origin 2>$null).Trim()
        if ($originUrl -match 'github\.com[:/]([^/]+/[^/.]+)(?:\.git)?$') {
            $Repo = $Matches[1]
        }
    } catch {}
}

$DownloadUrl = if (-not [string]::IsNullOrWhiteSpace($Repo)) {
    "https://github.com/$Repo/releases/download/v$CleanVersion/ChePuhMusic-Setup.exe"
} else {
    "https://github.com/<owner>/<repo>/releases/download/v$CleanVersion/ChePuhMusic-Setup.exe"
}

$ManifestObj = [ordered]@{
    version     = $CleanVersion
    publishedAt = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
    notes       = $Notes
    downloads   = [ordered]@{
        windows = [ordered]@{
            url    = $DownloadUrl
            sha256 = $Sha256
        }
    }
}

$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText(
    $ManifestPath,
    ($ManifestObj | ConvertTo-Json -Depth 5),
    $Utf8NoBom
)
Write-Host "==> Wrote manifest: $ManifestPath" -ForegroundColor Green

if ($SkipGitHubUpload) {
    Write-Host "==> Skipping GitHub upload (-SkipGitHubUpload specified)." -ForegroundColor Yellow
    exit 0
}

if ([string]::IsNullOrWhiteSpace($Repo)) {
    throw "GitHub repository (-Repo owner/repo) could not be determined."
}

$GhPath = Find-ToolPath "gh" @(
    "C:\Program Files\GitHub CLI\gh.exe",
    "C:\Program Files (x86)\GitHub CLI\gh.exe"
)
if (-not $GhPath) {
    throw "gh.exe (GitHub CLI) not found. Install GitHub.cli first."
}

$Tag = "v$CleanVersion"
Write-Host "==> Publishing release $Tag to https://github.com/$Repo ..." -ForegroundColor Cyan

$releaseExists = $false
$prevEap = $ErrorActionPreference
$ErrorActionPreference = "Continue"
& $GhPath release view $Tag --repo $Repo 2>&1 | Out-Null
$viewExit = $LASTEXITCODE
$ErrorActionPreference = $prevEap
if ($viewExit -eq 0) {
    $releaseExists = $true
}

if ($releaseExists) {
    Write-Host "==> Release $Tag already exists, uploading/overwriting assets..." -ForegroundColor Yellow
    & $GhPath release upload $Tag $SetupExe $ManifestPath --repo $Repo --clobber
    if ($LASTEXITCODE -ne 0) {
        throw "gh release upload failed with exit code $LASTEXITCODE"
    }
    if (-not [string]::IsNullOrWhiteSpace($Notes)) {
        & $GhPath release edit $Tag --repo $Repo --title "ChePuh Music $Tag" --notes $Notes
    }
} else {
    $releaseNotes = if ([string]::IsNullOrWhiteSpace($Notes)) { "ChePuh Music $Tag" } else { $Notes }
    & $GhPath release create $Tag $SetupExe $ManifestPath --repo $Repo --title "ChePuh Music $Tag" --notes $releaseNotes --latest
    if ($LASTEXITCODE -ne 0) {
        throw "gh release create failed with exit code $LASTEXITCODE"
    }
}

Write-Host "==> Done! Direct download link for friends:" -ForegroundColor Green
Write-Host "    https://github.com/$Repo/releases/latest/download/ChePuhMusic-Setup.exe" -ForegroundColor White
