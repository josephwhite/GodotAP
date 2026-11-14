<#
    .SYNOPSIS
    Runs the GUT suite against Godot 3.x releases in Docker.
    .DESCRIPTION
    Builds one image per Godot release tag (official headless Linux build) and runs the bind-mounted project inside each container.
    No local Godot engine or GUT install is needed.
    The first run per version downloads the engine and GUT into the image; later runs reuse it.
    .PARAMETER Versions
    Godot release tags to test.
    Defaults to every 3.6.x release.
    .PARAMETER Rebuild
    Rebuild each image instead of reusing the local tag.
    .PARAMETER CleanImports
    Delete the project's .import cache before each run, forcing a re-import.
    .EXAMPLE
    pwsh -NoProfile -File hooks/test-godot-versions.ps1
    Runs every 3.6.x release.
    .EXAMPLE
    pwsh -NoProfile -File hooks/test-godot-versions.ps1 -Versions 3.6.3
    Runs only Godot 3.6.3.
#>

param(
    [string[]]$Versions = @(
        # Godot 3.6.0's release tag is "3.6".
        "3.6",
        "3.6.1",
        "3.6.2",
        "3.6.3"
    ),

    [switch]$Rebuild,

    [switch]$CleanImports
)

$ErrorActionPreference = "Stop"

$this_filename = $MyInvocation.MyCommand.Name
$repoRoot = Split-Path -Parent $PSScriptRoot
$dockerDir = Join-Path $repoRoot "docker"
$dockerfile = Join-Path $dockerDir "godot-test.Dockerfile"

# Verify Docker
if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
    Write-Error "$($this_filename): docker was not found on PATH"
    exit 2
}
if (-not (Test-Path -LiteralPath $dockerfile)) {
    Write-Error "$($this_filename): missing $dockerfile"
    exit 2
}

$docker_status = & docker ps *> $null
if ($LASTEXITCODE -ne 0) {
    Write-Error "$($this_filename): docker is not running"
    exit 2
}

$results = @()

foreach ($version in $Versions) {
    $image = "godotap-test:$version"
    Write-Output ""
    Write-Output "=== Godot $version ==="

    if ($Rebuild) {
        & docker image rm --force $image *> $null
    }

    & docker build --build-arg "GODOT_VERSION=$version" --file $dockerfile --tag $image $dockerDir
    if ($LASTEXITCODE -ne 0) {
        $results += [pscustomobject]@{ Version = $version; Build = "-"; Result = "Build Failed" }
        continue
    }

    $build = (& docker run --rm --entrypoint godot $image --version 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($build)) {
        $build = "unknown"
    }

    if ($CleanImports) {
        $importDir = Join-Path $repoRoot ".import"
        if (Test-Path -LiteralPath $importDir) {
            Remove-Item -LiteralPath $importDir -Recurse -Force
        }
    }

    & docker run --rm --volume "${repoRoot}:/project" --workdir /project $image
    if ($LASTEXITCODE -ne 0) {
        $results += [pscustomobject]@{ Version = $version; Build = $build; Result = "Failed" }
    } else {
        $results += [pscustomobject]@{ Version = $version; Build = $build; Result = "Passed" }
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
