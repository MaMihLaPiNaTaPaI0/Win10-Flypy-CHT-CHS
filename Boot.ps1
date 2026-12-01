# Boot.ps1 - Remote launcher for Win10-Flypy-CHT-CHS
# Save as ANSI (no BOM) + CRLF. All messages in English to avoid codepage issues.
#
# Modes:
#   Default                : download repo, extract to %TEMP%, run Deploy.ps1 interactively
#   $env:FLYPY_ACTION = N  : silent deploy, passed as -Action N -Silent (N = 1..5)
#   $env:FLYPY_CLEAN  = 1  : cleanup only, delete %TEMP%\Flypy_* leftovers, no download

$ErrorActionPreference = "Stop"

$RepoZip         = "https://github.com/MaMihLaPiNaTaPaI0/Win10-Flypy-CHT-CHS/archive/refs/heads/main.zip"
$RepoZipFallback = "https://codeload.github.com/MaMihLaPiNaTaPaI0/Win10-Flypy-CHT-CHS/zip/refs/heads/main"
$MaxRetry = 3

function Write-Step([string]$msg) { Write-Host "[Boot] $msg" -ForegroundColor Cyan }
function Write-Warn([string]$msg) { Write-Host "[Boot] $msg" -ForegroundColor Yellow }
function Write-Err([string]$msg)  { Write-Host "[Boot] ERROR: $msg" -ForegroundColor Red }

# ---------------------------------------------------------------
# Cleanup-only mode: no download, just remove %TEMP%\Flypy_* leftovers
# ---------------------------------------------------------------
if ($env:FLYPY_CLEAN -eq "1") {
    try {
        $targets = Get-ChildItem -Path $env:TEMP -Filter "Flypy_*" -Directory -ErrorAction SilentlyContinue
        if (-not $targets -or @($targets).Count -eq 0) {
            Write-Step "No leftover temporary folders found."
            exit 0
        }
        $removed = 0
        $failed  = 0
        foreach ($d in @($targets)) {
            try {
                Remove-Item -LiteralPath $d.FullName -Recurse -Force -ErrorAction Stop
                Write-Step "Removed: $($d.FullName)"
                $removed++
            } catch {
                Write-Warn "Failed to remove: $($d.FullName) - $($_.Exception.Message)"
                $failed++
            }
        }
        Write-Step "Done. Removed $removed folder(s), failed $failed."
        if ($failed -gt 0) { exit 1 } else { exit 0 }
    } catch {
        Write-Err $_.Exception.Message
        exit 1
    }
}

# ---------------------------------------------------------------
# Force TLS 1.2 (older Win10 may default to TLS 1.0 and fail on GitHub)
# ---------------------------------------------------------------
try {
    [Net.ServicePointManager]::SecurityProtocol = `
        [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
} catch { }

$tempRoot = Join-Path $env:TEMP ("Flypy_" + [guid]::NewGuid().ToString("N").Substring(0, 8))
$zipPath  = Join-Path $tempRoot "repo.zip"
$exitCode = 1

try {
    New-Item -Path $tempRoot -ItemType Directory -Force | Out-Null

    # -----------------------------------------------------------
    # Download with retry + fallback URL
    # -----------------------------------------------------------
    $downloaded = $false
    $lastErr = $null
    foreach ($url in @($RepoZip, $RepoZipFallback)) {
        for ($i = 1; $i -le $MaxRetry; $i++) {
            try {
                Write-Step "Downloading (attempt $i/$MaxRetry)..."
                Invoke-WebRequest -Uri $url -OutFile $zipPath -UseBasicParsing -TimeoutSec 60
                if ((Test-Path $zipPath) -and ((Get-Item $zipPath).Length -gt 1024)) {
                    $downloaded = $true
                    break
                }
            } catch {
                $lastErr = $_.Exception.Message
                Start-Sleep -Seconds 2
            }
        }
        if ($downloaded) { break }
    }
    if (-not $downloaded) { throw "Download failed. Last error: $lastErr" }

    # -----------------------------------------------------------
    # Verify zip magic bytes (PK) to reject HTML error pages
    # -----------------------------------------------------------
    $bytes = [System.IO.File]::ReadAllBytes($zipPath)
    if ($bytes.Length -lt 2 -or $bytes[0] -ne 0x50 -or $bytes[1] -ne 0x4B) {
        throw "Downloaded file is not a valid zip (possibly an HTML error page)."
    }

    # -----------------------------------------------------------
    # Extract
    # -----------------------------------------------------------
    Write-Step "Extracting..."
    $extractDir = Join-Path $tempRoot "src"
    Expand-Archive -LiteralPath $zipPath -DestinationPath $extractDir -Force

    # -----------------------------------------------------------
    # Locate Deploy.ps1 inside the extracted tree
    # -----------------------------------------------------------
    $deploy = Get-ChildItem -Path $extractDir -Recurse -Filter "Deploy.ps1" -File |
              Select-Object -First 1
    if ($null -eq $deploy) { throw "Deploy.ps1 not found inside downloaded archive." }

    # -----------------------------------------------------------
    # Build argument list (interactive by default, silent if FLYPY_ACTION set)
    # -----------------------------------------------------------
    $forward = @()
    $act = $env:FLYPY_ACTION
    if (-not [string]::IsNullOrWhiteSpace($act)) {
        $forward = @("-Action", $act.Trim(), "-Silent")
        Write-Step "Silent mode: -Action $act"
    }

    $psArgs = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $deploy.FullName) + $forward

    # -----------------------------------------------------------
    # Run Deploy.ps1 from its own directory
    # -----------------------------------------------------------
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
    # -----------------------------------------------------------
    # Best-effort cleanup of this run's temp folder
    # -----------------------------------------------------------
    try {
        if (Test-Path $tempRoot) {
            Remove-Item -Path $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    } catch { }
}

exit $exitCode