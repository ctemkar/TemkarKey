param(
    [ValidateSet("win-x64", "win-arm64")]
    [string]$Runtime = "win-x64",
    [switch]$SingleFile = $true
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
$Project = Join-Path $Root "AIKeyboard.App\AIKeyboard.App.csproj"
$OutDir = Join-Path $Root "dist\$Runtime"

Write-Host "Publishing TemkarKeys ($Runtime) to $OutDir..."

$args = @(
    "publish", $Project,
    "-c", "Release",
    "-r", $Runtime,
    "--self-contained", "true",
    "-p:IncludeNativeLibrariesForSelfExtract=true",
    "-o", $OutDir
)

if ($SingleFile) {
    $args += "-p:PublishSingleFile=true"
}

& dotnet @args
if ($LASTEXITCODE -ne 0) {
    throw "dotnet publish failed with exit code $LASTEXITCODE"
}

Write-Host "Build complete: $OutDir\TemkarKeys.exe"
