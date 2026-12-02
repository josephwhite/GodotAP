<#
    .SYNOPSIS
    Runs the GUT suite against Godot 3.x releases in Docker.
    .DESCRIPTION
    Builds one image per Godot release tag (official headless Linux build) and runs the bind-mounted project inside each container.
    No local Godot engine or GUT install is needed.
    The first run per version downloads the engine and GUT into the image; later runs reuse it.
    Each version runs against a throwaway copy of the repository by default: a Godot editor import pass can rewrite
    project.godot, .import files, and .tscn/.tres ext_resource paths, and the copies also keep .import caches from
    different engine versions from contaminating each other.
    .PARAMETER Versions
    Godot release tags to test.
    Defaults to every supported 3.5.x and 3.6.x release.
    .PARAMETER InPlace
    Run against the repository instead of a throwaway copy.
    Faster, but a Godot editor import pass may rewrite tracked files.
    .PARAMETER KeepWorkDir
    Keep the throwaway copy after the run for debugging.
    A failed run keeps its copy even without this switch.
    .PARAMETER Rebuild
    Rebuild each image instead of reusing the local tag.
    .PARAMETER CleanImports
    Delete the project's .import cache before each run, forcing a re-import.
    Only applies with -InPlace; throwaway copies never include the cache.
    .PARAMETER Smoke
    Boot the project's main scene once (--quit) before running GUT, so autoload and main-scene errors fail the run.
    .EXAMPLE
    pwsh -NoProfile -File hooks/test-godot-versions.ps1
    Runs every supported 3.5.x and 3.6.x release against throwaway copies.
    .EXAMPLE
    pwsh -NoProfile -File hooks/test-godot-versions.ps1 -Versions "3.5.3"
    Runs only Godot 3.5.3.
    .EXAMPLE
    pwsh -NoProfile -File hooks/test-godot-versions.ps1 -Versions "3.6.3" -InPlace -CleanImports
    Runs Godot 3.6.3 directly in the repository with a fresh import cache.
#>

param(
    [string[]]$Versions = @(
        "3.5",
        "3.5.1",
        "3.5.2",
        "3.5.3",
        "3.6",
        "3.6.1",
        "3.6.2",
        "3.6.3"
    ),

    [switch]$InPlace,

    [switch]$KeepWorkDir,

    [switch]$Rebuild,

    [switch]$CleanImports,

    [switch]$Smoke
)

$ErrorActionPreference = "Stop"

$this_filename = $MyInvocation.MyCommand.Name
$repoRoot = Split-Path -Parent $PSScriptRoot
$dockerDir = Join-Path $repoRoot "docker"
$dockerfile = Join-Path $dockerDir "godot-test.Dockerfile"

# Work copies live outside the repository so an editor import cannot rewrite
# tracked files, and each engine version gets its own .import cache.
$workRoot = [System.IO.Path]::GetTempPath()

# Hard per-stage limits so a hung container or build fails instead of blocking.
# The first build downloads the engine and GUT, so the build limit is generous.
$runTimeoutSecs = 600
$buildTimeoutSecs = 1800

# GUT 7.4.3 is the latest Godot 3.x release and passes every supported Godot
# release, so one version covers the whole matrix. Edit this only for an exception.
$gutVersion = "7.4.3"

# Verify params
if ($Versions.Count -eq 0) {
    Write-Error "$($this_filename): no version provided"
    exit 2
}
# Reject malformed versions before they become part of a work-copy path.
foreach ($version in $Versions) {
    if ($version -notmatch '^\d+\.\d+(\.\d+)?$') {
        Write-Error "$($this_filename): invalid version '$version'; expected e.g. 3.5.3"
        exit 2
    }
}

# Verify Docker
if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
    Write-Error "$($this_filename): docker was not found on PATH"
    exit 2
}
if (-not (Test-Path -LiteralPath $dockerfile)) {
    Write-Error "$($this_filename): missing $dockerfile"
    exit 2
}
& docker ps *> $null
if ($LASTEXITCODE -ne 0) {
    Write-Error "$($this_filename): docker is not running"
    exit 2
}

# Simple Write-Output with timestamp
function Write-Stage {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Message
    )

    Write-Output ("[{0}] {1}" -f (Get-Date -Format "HH:mm:ss"), $Message)
}


# Remove a work-copy tree. A malformed run can create deeply nested paths that
# Remove-Item cannot traverse, so prefer the long-path API.
function Remove-WorkDir {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    if (-not (Test-Path -LiteralPath $Path)) {
        return
    }

    try {
        [System.IO.Directory]::Delete("\\?\$Path", $true)
    } catch {
        Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction SilentlyContinue
    }
}


# Copy tracked and non-ignored files only. 
# Ignored build junk never reaches the work copy, and a work dir inside the repository cannot recurse into itself the
# way a recursive directory copy does.
function Copy-Project {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Source,

        [Parameter(Mandatory = $true)]
        [string]$Destination
    )

    $sourcePath = (Resolve-Path -LiteralPath $Source).Path.TrimEnd('\', '/')
    $destinationPath = [System.IO.Path]::GetFullPath($Destination).TrimEnd('\', '/')

    if ($destinationPath -eq $sourcePath -or
        $destinationPath.StartsWith("$sourcePath\", [System.StringComparison]::OrdinalIgnoreCase) -or
        $destinationPath.StartsWith("$sourcePath/", [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "work copy '$destinationPath' must be outside the repository '$sourcePath'"
    }

    New-Item -ItemType Directory -Path $destinationPath -Force | Out-Null

    # Tracked files plus untracked-but-not-ignored files, so a new test or tool
    # works before it is committed while ignored caches stay out.
    # -z keeps paths with spaces intact; PowerShell joins the NUL-separated blob.
    $tracked = (& git -C $sourcePath ls-files --cached --others --exclude-standard -z) -join "`n"
    if ($LASTEXITCODE -ne 0) {
        throw "git ls-files failed in $sourcePath"
    }

    foreach ($relative in ($tracked -split "`0")) {
        if ([string]::IsNullOrEmpty($relative)) {
            continue
        }

        # A stray work-copy tree must never be copied into the next work copy.
        if ($relative -match '^godotap-test-[^/]+/') {
            continue
        }

        $from = Join-Path $sourcePath $relative
        # A tracked file can be deleted in the working tree; skip it.
        if (-not (Test-Path -LiteralPath $from -PathType Leaf)) {
            continue
        }

        $to = Join-Path $destinationPath $relative
        $parent = Split-Path -Parent $to
        if (-not (Test-Path -LiteralPath $parent)) {
            New-Item -ItemType Directory -Path $parent -Force | Out-Null
        }
        Copy-Item -LiteralPath $from -Destination $to -Force
    }
}


# Start-Process joins -ArgumentList with spaces, so quote elements with spaces.
function ConvertTo-ArgumentString {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$Arguments
    )
    return ($Arguments | ForEach-Object {
        if ($_ -match '[\s"]') {
            '"' + ($_ -replace '"', '\"') + '"'
        } else {
            $_
        }
    }) -join ' '
}


# Run a process with a hard timeout so a hung container fails instead of
# blocking the whole matrix.
function Invoke-Timed {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FilePath,

        [Parameter(Mandatory = $true)]
        [string[]]$Arguments,

        [Parameter(Mandatory = $true)]
        [int]$TimeoutSecs
    )

    $process = Start-Process -FilePath $FilePath `
        -ArgumentList (ConvertTo-ArgumentString -Arguments $Arguments) `
        -NoNewWindow -PassThru

    if (-not $process.WaitForExit($TimeoutSecs * 1000)) {
        return [pscustomobject]@{ TimedOut = $true; ExitCode = $null; Process = $process }
    }

    return [pscustomobject]@{ TimedOut = $false; ExitCode = $process.ExitCode; Process = $process }
}


$results = @()

foreach ($version in $Versions) {
    $image = "godotap-test:$version"

    $buildArgs = @(
        "build",
        "--build-arg", "GODOT_VERSION=$version",
        "--build-arg", "GUT_VERSION=$gutVersion",
        "--file", $dockerfile,
        "--tag", $image,
        $dockerDir
    )

    Write-Stage "=== Godot $version ==="

    $mountDir = $repoRoot
    $workDir = $null
    $result = $null

    try {
        if (-not $InPlace) {
            $workDir = Join-Path $workRoot "godotap-test-$version"
            Remove-WorkDir -Path $workDir
            Copy-Project -Source $repoRoot -Destination $workDir
            $mountDir = (Resolve-Path -LiteralPath $workDir).Path
        }

        if ($Rebuild) {
            & docker image rm --force $image *> $null
        }

        Write-Stage "Godot ${version}: building image (limit ${buildTimeoutSecs}s)"
        $buildRun = Invoke-Timed -FilePath "docker" -Arguments $buildArgs -TimeoutSecs $buildTimeoutSecs
        if ($buildRun.TimedOut) {
            try { $buildRun.Process.Kill() } catch { }
            $result = [pscustomobject]@{ Version = $version; Build = "-"; Result = "Build Timed Out" }
            continue
        }
        if ($buildRun.ExitCode -ne 0) {
            $result = [pscustomobject]@{ Version = $version; Build = "-"; Result = "Build Failed" }
            continue
        }

        # Godot 3.5 exits 255 for `--version` even on success, so trust the output.
        $build = (& docker run --rm --entrypoint godot $image --version 2>&1 | Out-String).Trim()
        if ([string]::IsNullOrWhiteSpace($build)) {
            $build = "unknown"
        }

        if ($CleanImports -and $InPlace) {
            $importDir = Join-Path $repoRoot ".import"
            if (Test-Path -LiteralPath $importDir) {
                Remove-Item -LiteralPath $importDir -Recurse -Force
            }
        }

        # --name lets the timeout path stop the container, not just the CLI.
        $container = "godotap-test-$version"
        & docker rm --force $container *> $null

        $runArgs = @(
            "run",
            "--rm",
            "--name",
            $container
        )
        if ($Smoke) {
            $runArgs += @(
                "--env", 
                "SMOKE=1"
            )
        }
        $runArgs += @(
            "--volume",
            "${mountDir}:/project",
            "--workdir",
            "/project",
            $image
        )

        Write-Stage "Godot ${version}: running tests (limit ${runTimeoutSecs}s)"
        $testRun = Invoke-Timed -FilePath "docker" -Arguments $runArgs -TimeoutSecs $runTimeoutSecs
        if ($testRun.TimedOut) {
            Write-Stage "Godot ${version}: timed out after ${runTimeoutSecs}s, stopping container"
            & docker kill $container *> $null
            try { $testRun.Process.Kill() } catch { }
            $testRun.Process.WaitForExit()
            $result = [pscustomobject]@{ Version = $version; Build = $build; Result = "Timed Out" }
        } elseif ($testRun.ExitCode -ne 0) {
            $result = [pscustomobject]@{ Version = $version; Build = $build; Result = "Failed" }
        } else {
            $result = [pscustomobject]@{ Version = $version; Build = $build; Result = "Passed" }
        }
    } catch {
        Write-Output "$($this_filename): Godot ${version}: $($_.Exception.Message)"
        $result = [pscustomobject]@{ Version = $version; Build = "-"; Result = "Build Failed" }
    } finally {
        if ($result) {
            $results += $result
        }
        if ($workDir) {
            if ($KeepWorkDir -or ($result -and $result.Result -ne "Passed")) {
                if (Test-Path -LiteralPath $workDir) {
                    Write-Output "Work copy kept: $workDir"
                }
            } else {
                Remove-WorkDir -Path $workDir
            }
        }
    }
}

Write-Output ""
$results_table = $results | Format-Table -AutoSize
$results_table | Out-String | Write-Output

$failed = @($results | Where-Object { $_.Result -ne "Passed" })
if ($failed.Count -gt 0) {
    Write-Output "Failed: $(($failed | ForEach-Object { $_.Version }) -join ', ')"
    exit 1
}

Write-Output "All Godot versions passed."
exit 0
