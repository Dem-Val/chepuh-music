$ErrorActionPreference = 'Stop'

$pubCache = if ($env:PUB_CACHE) { $env:PUB_CACHE } else { 'D:\flutter_pub_cache' }
$hostedDir = Join-Path $pubCache 'hosted'

if (-not (Test-Path $hostedDir)) {
    Write-Error "Pub cache hosted directory not found: $hostedDir. Run 'flutter pub get' first."
    exit 1
}

$dirs = Get-ChildItem -Path $hostedDir -Directory -Recurse -Filter 'audiotags-*' -ErrorAction SilentlyContinue
if (-not $dirs) {
    Write-Host "No audiotags package found under $hostedDir."
    exit 0
}

foreach ($d in $dirs) {
    $winDir = Join-Path $d.FullName 'windows'
    if (Test-Path $winDir) {
        $dll = Join-Path $winDir 'audiotags.dll'
        if (Test-Path $dll) {
            Write-Host "audiotags.dll already present in $winDir"
            continue
        }

        $ver = ($d.Name -replace '^audiotags-', '').Split('+')[0]
        $url = "https://github.com/erikas-taroza/audiotags/releases/download/v$ver/windows.tar.gz"
        $tgz = Join-Path $winDir 'windows.tar.gz'

        Write-Host "Downloading audiotags v$ver Windows binary from $url ..."
        Invoke-WebRequest -Uri $url -OutFile $tgz -UseBasicParsing
        Write-Host "Extracting $tgz into $winDir ..."
        & tar -xzf $tgz -C $winDir
        if ($LASTEXITCODE -ne 0) {
            Write-Error "tar failed with exit code $LASTEXITCODE"
            exit $LASTEXITCODE
        }
        if (-not (Test-Path $dll)) {
            Write-Error "audiotags.dll was not found after extraction in $winDir"
            exit 1
        }
        Write-Host "Successfully prepared $dll"
    }
}
