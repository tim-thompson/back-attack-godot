# Package script for distributing your game
# This script creates a zip file with all required files

$ExportDir = "..\back-attack-builds"
$GameName = "BackAttack"
$Version = "1.0"

# Check if export directory exists
if (-not (Test-Path $ExportDir)) {
    Write-Host "Error: Export directory not found: $ExportDir" -ForegroundColor Red
    Write-Host "Please export your game first!" -ForegroundColor Yellow
    exit 1
}

# Get the .exe file
$ExeFile = Get-ChildItem -Path $ExportDir -Filter "*.exe" | Select-Object -First 1
if (-not $ExeFile) {
    Write-Host "Error: No .exe file found in $ExportDir" -ForegroundColor Red
    exit 1
}

Write-Host "Packaging game for distribution..." -ForegroundColor Green
Write-Host "Export directory: $ExportDir" -ForegroundColor Cyan
Write-Host "Executable: $($ExeFile.Name)" -ForegroundColor Cyan

# Create a temporary folder for packaging
$PackageDir = "$ExportDir\package"
if (Test-Path $PackageDir) {
    Remove-Item -Path $PackageDir -Recurse -Force
}
New-Item -ItemType Directory -Path $PackageDir | Out-Null

# Copy the executable
Copy-Item -Path $ExeFile.FullName -Destination $PackageDir

# Copy required DLLs (Godot should have already copied these, but we'll verify)
$RequiredDlls = @(
    "libgodotsteam.windows.template_release.x86_64.dll",
    "steam_api64.dll"
)

Write-Host "`nChecking for required DLLs..." -ForegroundColor Yellow
foreach ($dll in $RequiredDlls) {
    $dllPath = Join-Path $ExportDir $dll
    if (Test-Path $dllPath) {
        Copy-Item -Path $dllPath -Destination $PackageDir
        Write-Host "  ✓ Found and copied: $dll" -ForegroundColor Green
    } else {
        Write-Host "  ✗ Missing: $dll" -ForegroundColor Red
        Write-Host "    This should have been automatically included by Godot!" -ForegroundColor Yellow
    }
}

# Copy any other DLLs that might be needed
$OtherDlls = Get-ChildItem -Path $ExportDir -Filter "*.dll"
foreach ($dll in $OtherDlls) {
    if ($dll.Name -notin $RequiredDlls) {
        Copy-Item -Path $dll.FullName -Destination $PackageDir
        Write-Host "  ✓ Copied additional DLL: $($dll.Name)" -ForegroundColor Cyan
    }
}

# Copy .pck file if it exists (if not embedded)
$PckFile = Get-ChildItem -Path $ExportDir -Filter "*.pck" | Select-Object -First 1
if ($PckFile) {
    Copy-Item -Path $PckFile.FullName -Destination $PackageDir
    Write-Host "  ✓ Copied: $($PckFile.Name)" -ForegroundColor Green
}

# Create README with instructions
$ReadmeContent = @"
BackAttack - Distribution Package
==================================

INSTALLATION:
1. Extract all files to a folder
2. Run $($ExeFile.Name)
3. Make sure Steam is running before launching the game

REQUIRED FILES:
- $($ExeFile.Name) (main executable)
- libgodotsteam.windows.template_release.x86_64.dll (Steam integration)
- steam_api64.dll (Steam API)
$(if ($PckFile) { "- $($PckFile.Name) (game data)" })

NOTES:
- All files must be in the same folder
- Steam must be running for multiplayer to work
- The game will automatically create steam_appid.txt if needed

TROUBLESHOOTING:
If the game doesn't start or Steam doesn't work:
1. Make sure Steam is running
2. Verify all DLL files are in the same folder as the .exe
3. Check Windows Defender/Antivirus isn't blocking the DLLs
4. Try running as Administrator if needed
"@

$ReadmeContent | Out-File -FilePath "$PackageDir\README.txt" -Encoding UTF8
Write-Host "  ✓ Created README.txt" -ForegroundColor Green

# Create zip file
$ZipFile = "$ExportDir\${GameName}_v${Version}_Windows.zip"
if (Test-Path $ZipFile) {
    Remove-Item -Path $ZipFile -Force
}

Write-Host "`nCreating zip file..." -ForegroundColor Yellow
Compress-Archive -Path "$PackageDir\*" -DestinationPath $ZipFile -Force

# Clean up
Remove-Item -Path $PackageDir -Recurse -Force

Write-Host "`n✓ Package created successfully!" -ForegroundColor Green
Write-Host "  Location: $ZipFile" -ForegroundColor Cyan
Write-Host "`nYou can now distribute this zip file to your friends!" -ForegroundColor Yellow

