# Boot.ps1 - Remote launcher for Win10-Flypy-CHT-CHS
# Save as ANSI (no BOM). All messages in English to avoid codepage issues.

$ErrorActionPreference = "Stop"

$RepoZip         = "https://github.com/MaMihLaPiNaTaPaI0/Win10-Flypy-CHT-CHS/archive/refs/heads/main.zip"
$RepoZipFallback = "https://codeload.github.com/MaMihLaPiNaTaPaI0/Win10-Flypy-CHT-CHS/zip/refs/heads/main"
$MaxRetry = 3

function Write-Step([string]$msg) { Write-Host "[Boot] $msg" -ForegroundColor Cyan }
function Write-Err([string]$msg)  { Write-Host "[Boot] ERROR: $msg" -ForegroundColor Red }

# 1. Force TLS 1.2 (older Win10 may default to TLS 1.0 and fail on GitHub)
try {
    [Net.ServicePointManager]::SecurityProtocol = `
        [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
} catch { }

$tempRoot = Join-Path $env:TEMP ("Flypy_" + [guid]::NewGuid().ToString("N").Substring(0, 8))
$zipPath  = Join-Path $tempRoot "repo.zip"
$exitCode = 1

try {
    New-Item -Path $tempRoot -ItemType Directory -Force | Out-Null

    # 2. Download with retry + fallback URL
    $downloaded = $false
    $lastErr = $null
    foreach ($url in @($RepoZip, $RepoZipFallback)) {
        for ($i = 1; $i -le $MaxRetry; $i++) {
            try {
                Write-Step "Downloading (attempt $i/$MaxRetry)..."
                Invoke-WebRequest -Uri $url -OutFile $zipPath -UseBasicParsing -TimeoutSec 60
                if ((Test-Path $zipPath) -and ((Get-Item $zipPath).Length -gt 1024)) {
                    $downloaded = $true; break
                }
            } catch {
                $lastErr = $_.Exception.Message
                Start-Sleep -Seconds 2
            }
        }
        if ($downloaded) { break }
    }
    if (-not $downloaded) { throw "Download failed. Last error: $lastErr" }

    # 3. Verify zip magic bytes (PK) to reject HTML error pages
    $head = [System.IO.File]::ReadAllBytes($zipPath)[0..1]
    if ($head[0] -ne 0x50 -or $head[1] -ne 0x4B) {
        throw "Downloaded file is not a valid zip (possibly an HTML error page)."
    }

    # 4. Extract
    Write-Step "Extracting..."
    $extractDir = Join-Path $tempRoot "src"
    Expand-Archive -LiteralPath $zipPath -DestinationPath $extractDir -Force

    # 5. Locate Deploy.ps1 inside the extracted tree
    $deploy = Get-ChildItem -Path $extractDir -Recurse -Filter "Deploy.ps1" -File |
              Select-Object -First 1
    if ($null -eq $deploy) { throw "Deploy.ps1 not found inside downloaded archive." }

    # 6. Build argument list (interactive by default, silent if FLYPY_ACTION set)
    $forward = @()
    $act = $env:FLYPY_ACTION
    if (-not [string]::IsNullOrWhiteSpace($act)) {
        $forward = @("-Action", $act.Trim(), "-Silent")
        Write-Step "Silent mode: -Action $act"
    }

    $psArgs = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $deploy.FullName) + $forward

    # 7. Run Deploy.ps1 from its own directory
    Write-Step "Launching Deploy.ps1 ..."
    Push-Location $deploy.Directory.FullName
    try {
        & powershell.exe @psArgs
        $exitCode = $LASTEXITCODE
    } finally {
        Pop-Location
    }

    if ($exitCode -ne 0) { throw "Deploy.ps1 exited with code $exitCode" }
    Write-Step "Done."
}
catch {
    Write-Err $_.Exception.Message
    $exitCode = 1
}
finally {
    # 8. Best-effort cleanup
    try {
        if (Test-Path $tempRoot) {
            Remove-Item -Path $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    } catch { }
}

exit $exitCode