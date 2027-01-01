$ErrorActionPreference = "Stop"

$OutputLibraryName = "sqlite3_bridge"
$VendorLibraryName = "sqlite3"

$TargetOs = "windows"
$TargetArch = "x64"
$LibraryExtension = "dll"

$OptimizationFlag = "/O2"

$InitialLocation = Get-Location

$ProjectRoot = Resolve-Path (Join-Path $PSScriptRoot "..")
$ToolDir = Join-Path $ProjectRoot "tool"

$SrcDir = Join-Path $ProjectRoot "external"
$PrebuiltDir = Join-Path $ProjectRoot "prebuilt"

function Step([string]$Message) {
    Write-Host "`n==> $Message" -ForegroundColor Cyan
}

function Invoke-NativeCommand {
    param(
        [Parameter(Mandatory = $true)][string]$Command,
        [Parameter(Mandatory = $true)][string[]]$ArgumentList
    )

    & $Command @ArgumentList
    if ($LASTEXITCODE -ne 0) {
        $commandLine = "$Command $($ArgumentList -join ' ')"
        $message = "Command failed with exit code ${LASTEXITCODE}"
        throw "${message}: $commandLine"
    }
}

# Читает список compile-опций из tool/defines.txt.
function Read-LibraryDefines {
    param([Parameter(Mandatory = $true)][string]$DefinesFile)

    if (-not (Test-Path -Path $DefinesFile -PathType Leaf)) {
        throw "Library defines file not found: $DefinesFile"
    }

    $defines = @()
    foreach ($rawLine in Get-Content -Path $DefinesFile) {
        $line = $rawLine
        $commentIndex = $line.IndexOf('#')
        if ($commentIndex -ge 0) {
            $line = $line.Substring(0, $commentIndex)
        }

        $line = $line.Trim()
        if ($line -ne "") {
            $defines += $line
        }
    }

    if ($defines.Count -eq 0) {
        throw "No library defines found in $DefinesFile"
    }

    return $defines
}

$DefinesFile = Join-Path $ToolDir "defines.txt"
$Defines = (Read-LibraryDefines -DefinesFile $DefinesFile) -join " "

$OutputDllFileName = "$OutputLibraryName.$LibraryExtension"
$OutputLibFileName = "$OutputLibraryName.lib"
$VendorHeaderFileName = "$VendorLibraryName.h"

$WorkDir = Join-Path ([System.IO.Path]::GetTempPath()) `
    ("$OutputLibraryName_{0}" -f [System.Guid]::NewGuid().ToString("N"))

Step "Build options"
Write-Host "ProjectRoot: $ProjectRoot"
Write-Host ""
Write-Host "SrcDir: $SrcDir"
Write-Host "PrebuiltDir: $PrebuiltDir"
Write-Host "WorkDir: $WorkDir"
Write-Host ""
Write-Host "OutputLibraryName: $OutputLibraryName"
Write-Host "VendorLibraryName: $VendorLibraryName"
Write-Host "LibraryExtension: $LibraryExtension"
Write-Host ""
Write-Host "TargetOs: $TargetOs"
Write-Host "TargetArch: $TargetArch"
Write-Host ""
Write-Host "OptimizationFlag: $OptimizationFlag"
Write-Host "Defines: $Defines"

try {
    Step "Copying source tree to temporary directory..."
    # Сборка выполняется вне external, чтобы не было изменений в исходном каталоге.
    New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null
    Copy-Item -Path (Join-Path $SrcDir "*") -Destination $WorkDir `
        -Recurse -Force
    $BuildDir = $WorkDir

    $Makefile = Join-Path $BuildDir "Makefile.msc"
    if (-not (Test-Path $Makefile)) {
        throw "Makefile.msc not found in $BuildDir"
    }

    Step "Changing directory to $BuildDir..."
    Set-Location $BuildDir

    # CCOPTS и LDOPTS - переменные Makefile.msc (sqlite). Они подставляются
    # в команды компилятора и линкера. Для другой библиотеки эти имена могут
    # отличаться, при этом флаги подходят любому проекту, компилируемому
    # через msvc:
    $CCOPTS = "$OptimizationFlag /GS /guard:cf /sdl"
    $LDOPTS = "/DYNAMICBASE /NXCOMPAT /guard:cf"

    Step "Building $OutputDllFileName with nmake..."
    
    # OPT_FEATURE_FLAGS переопределяет набор возможностей по умолчанию
    # из Makefile.msc: остаются только опции из tool/defines.txt.
    #
    # SQLITE3DLL задаёт имя dll, имя lib файла и имя dll, которое хранится
    # в lib файле. Это имя использует загрузчик для поиска библиотеки.
    #
    # NO_TCL=1 отключает сборку tcl расширения sqlite, которое позволяет
    # использовать sqlite из tcl.
    Invoke-NativeCommand -Command "nmake.exe" -ArgumentList @(
        "/f", "Makefile.msc", $OutputDllFileName,
        "SQLITE3DLL=$OutputDllFileName",
        "OPT_FEATURE_FLAGS=$Defines",
        "CCOPTS=$CCOPTS",
        "LDOPTS=$LDOPTS",
        "NO_TCL=1"
    )

    $CompiledDll = Join-Path $BuildDir $OutputDllFileName
    if (-not (Test-Path $CompiledDll)) {
        throw "Build failed: $OutputDllFileName not found in $BuildDir"
    }
    $CompiledLib = Join-Path $BuildDir $OutputLibFileName
    if (-not (Test-Path $CompiledLib)) {
        throw "Build failed: $OutputLibFileName not found in $BuildDir"
    }

    $OutDir = Join-Path $PrebuiltDir "$TargetOs\$TargetArch"
    $OutDll = Join-Path $OutDir $OutputDllFileName
    $OutLib = Join-Path $OutDir $OutputLibFileName

    Step "Creating output directory..."
    if (Test-Path $OutDir) {
        Remove-Item -Recurse -Force $OutDir
    }
    New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

    Step "Copying files to output directory..."
    Copy-Item -Force $CompiledDll $OutDll
    Copy-Item -Force $CompiledLib $OutLib
    $IncludeDir = Join-Path $OutDir "include"
    New-Item -ItemType Directory -Force -Path $IncludeDir | Out-Null
    Copy-Item -Force `
        (Join-Path $BuildDir $VendorHeaderFileName) `
        (Join-Path $IncludeDir $VendorHeaderFileName)

    Step "Verifying output files..."
    if (-not (Test-Path -Path $OutDll -PathType Leaf)) {
        throw "Output DLL was not created: $OutDll"
    }
    if (-not (Test-Path -Path $OutLib -PathType Leaf)) {
        throw "Output LIB was not created: $OutLib"
    }
    $OutHeader = Join-Path $IncludeDir $VendorHeaderFileName
    if (-not (Test-Path -Path $OutHeader -PathType Leaf)) {
        throw "Header was not copied: $OutHeader"
    }

    # Импорт библиотека должна использовать OutputDllFileName как имя dll,
    # не должна применять исходное имя $VendorLibraryName.$LibraryExtension.
    $LibText = [System.Text.Encoding]::ASCII.GetString(
        [System.IO.File]::ReadAllBytes($OutLib))
    if ($LibText -notmatch [regex]::Escape($OutputDllFileName)) {
        throw "Import library $OutLib does not reference $OutputDllFileName"
    }

    Step "$OutputLibraryName build completed."
    Write-Host "Output: $OutDir"
} finally {
    Set-Location $InitialLocation
    if (Test-Path $WorkDir) {
        Remove-Item -Recurse -Force $WorkDir -ErrorAction SilentlyContinue
    }
}
