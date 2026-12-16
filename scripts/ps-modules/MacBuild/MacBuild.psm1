function Create-UniversalBinaries {
    param(
       [string]$arm64Dir,
       [string]$x64Dir,
       [string]$universalDir,
       [string[]]$filenameFilter = @("*.dylib", "*.a")
    )

    Write-Output "Creating universal bins: $arm64Dir..."

    $arm64Dir = [System.IO.Path]::GetFullPath($arm64Dir)
    $x64Dir = [System.IO.Path]::GetFullPath($x64Dir)
    $universalDir = [System.IO.Path]::GetFullPath($universalDir)

    New-Item -Path "$universalDir" -ItemType Directory -Force | Out-Null
        
    $items = Get-ChildItem -Path "$arm64Dir" -Include $filenameFilter -Recurse -Force
    foreach ($item in $items) {
        $relativePath = $item.FullName.Substring($arm64Dir.Length).TrimStart('\', '/')
        $destDir = Join-Path $universalDir (Split-Path $relativePath -Parent)
        $fileName = $item.Name
        Write-Output "> $fileName"
 
        $srcPathArm64 = $item.FullName
        $srcPathX64 = Join-Path $x64Dir $relativePath
        $destPath = Join-Path $universalDir $relativePath 
        if ($item.PSIsContainer) {
            continue
        }

        New-Item -Path "$destDir" -ItemType Directory -Force | Out-Null
        if ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
            Copy-MacFile -SourcePath $srcPathArm64 -DestinationPath $destPath -Symlink
            continue
        }

        $arm64Type = Get-MacFileType -Path $srcPathArm64
        $x64Exists = Test-Path -LiteralPath $srcPathX64 -PathType Leaf
        $x64Type = if ($x64Exists) { Get-MacFileType -Path $srcPathX64 } else { $null }
        if ($arm64Type -eq 'Text') {
            if ($x64Exists -and $x64Type -ne 'Text') {
                throw "Binary type mismatch for '$relativePath': arm64 is '$arm64Type', x64 is '$x64Type'."
            }
            Copy-MacFile -SourcePath $srcPathArm64 -DestinationPath $destPath
            continue
        }
        if ($arm64Type -notin @('MachO', 'Archive')) {
            throw "Unsupported binary file type '$arm64Type' for '$srcPathArm64'; only Mach-O files and archives can be universalized."
        }
        if (-not $x64Exists) {
            throw "Missing x64 counterpart for binary '$srcPathArm64': '$srcPathX64'."
        }

        if ($x64Type -ne $arm64Type) {
            throw "Binary type mismatch for '$relativePath': arm64 is '$arm64Type', x64 is '$x64Type'."
        }

        Assert-MacArchitecture -Path $srcPathArm64 -ExpectedArchitecture 'arm64'
        Assert-MacArchitecture -Path $srcPathX64 -ExpectedArchitecture 'x86_64'
        Invoke-MacLipo -Arm64Path $srcPathArm64 -X64Path $srcPathX64 -DestinationPath $destPath
    }
 }

function Get-MacFileType {
    param([Parameter(Mandatory=$true)][string]$Path)

    $description = & file -b $Path
    if ($LASTEXITCODE -ne 0) {
        throw "Could not detect file type for '$Path' (file exited with $LASTEXITCODE)."
    }
    if ($description -match 'Mach-O') { return 'MachO' }
    if ($description -match '\b(ar archive|archive)\b') { return 'Archive' }
    if ($description -match '\b(text|script|empty)\b') { return 'Text' }
    return 'OtherBinary'
}

function Copy-MacFile {
    param(
        [Parameter(Mandatory=$true)][string]$SourcePath,
        [Parameter(Mandatory=$true)][string]$DestinationPath,
        [switch]$Symlink
    )

    if ($Symlink) {
        & cp -Pp $SourcePath $DestinationPath
    }
    else {
        & cp -p $SourcePath $DestinationPath
    }
    if ($LASTEXITCODE -ne 0) {
        throw "Could not copy '$SourcePath' to '$DestinationPath' (cp exited with $LASTEXITCODE)."
    }
}

function Invoke-MacLipo {
    param(
        [Parameter(Mandatory=$true)][string]$Arm64Path,
        [Parameter(Mandatory=$true)][string]$X64Path,
        [Parameter(Mandatory=$true)][string]$DestinationPath
    )

    & lipo -create -output $DestinationPath $Arm64Path $X64Path
    if ($LASTEXITCODE -ne 0) {
        throw "lipo failed for '$Arm64Path' and '$X64Path' (lipo exited with $LASTEXITCODE)."
    }
    Assert-MacArchitectures -Path $DestinationPath -ExpectedArchitectures @('arm64', 'x86_64')
}

function Get-MacArchitectures {
    param([Parameter(Mandatory=$true)][string]$Path)

    $output = & lipo -archs $Path
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0) {
        throw "Could not inspect architectures for '$Path' (lipo exited with $exitCode)."
    }

    $description = $output -join "`n"
    if ($description -match 'architecture:\s*(\S+)') {
        $architectures = @($Matches[1])
    }
    else {
        $architectures = @($description -split '\s+' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)
    }
    if ($architectures.Count -eq 0) {
        throw "No supported macOS architecture found in lipo output for '$Path': $($output -join ' ')."
    }
    return $architectures
}

function Assert-MacArchitecture {
    param(
        [Parameter(Mandatory=$true)][string]$Path,
        [Parameter(Mandatory=$true)][string]$ExpectedArchitecture
    )

    Assert-MacArchitectures -Path $Path -ExpectedArchitectures @($ExpectedArchitecture)
}

function Assert-MacArchitectures {
    param(
        [Parameter(Mandatory=$true)][string]$Path,
        [Parameter(Mandatory=$true)][string[]]$ExpectedArchitectures
    )

    $architectures = @(Get-MacArchitectures -Path $Path)
    $missing = @($ExpectedArchitectures | Where-Object { $_ -notin $architectures })
    $unexpected = @($architectures | Where-Object { $_ -notin $ExpectedArchitectures })
    if ($missing.Count -gt 0 -or $unexpected.Count -gt 0) {
        throw "Architecture mismatch for '$Path': expected exactly [$($ExpectedArchitectures -join ', ')], found [$($architectures -join ', ')]. Multi-architecture inputs are rejected to prevent overlapping slices."
    }
}

function Copy-MacTree {
    param(
        [Parameter(Mandatory=$true)][string]$SourcePath,
        [Parameter(Mandatory=$true)][string]$DestinationPath
    )

    New-Item -Path $DestinationPath -ItemType Directory -Force | Out-Null
    & cp -RPp (Join-Path $SourcePath '.') $DestinationPath
    if ($LASTEXITCODE -ne 0) {
        throw "Could not copy tools tree '$SourcePath' to '$DestinationPath' (cp exited with $LASTEXITCODE)."
    }
}

function Copy-NativeTools {
    param(
        [Parameter(Mandatory=$true)][string]$arm64Dir,
        [Parameter(Mandatory=$true)][string]$x64Dir,
        [Parameter(Mandatory=$true)][string]$destinationDir
    )

    $sourceDir = if (Test-Path -LiteralPath $arm64Dir -PathType Container) { $arm64Dir } elseif (Test-Path -LiteralPath $x64Dir -PathType Container) { $x64Dir } else {
        throw "Neither ARM64 nor x64 tools directory exists: '$arm64Dir', '$x64Dir'."
    }
    Write-Output "Copying native tools: $sourceDir ==> $destinationDir"
    Copy-MacTree -SourcePath $sourceDir -DestinationPath $destinationDir
    Get-ChildItem -LiteralPath $sourceDir -Recurse -File -Force | Where-Object {
        -not ($_.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -and (Get-MacFileType -Path $_.FullName) -eq 'MachO'
    } | ForEach-Object {
        Update-LibraryPath -libPath (Join-Path $destinationDir $_.FullName.Substring($sourceDir.Length).TrimStart('\', '/'))
    }
}
 

function Copy-NonLibraryFiles {
   param(
      [string]$srcDir,
      [string]$destDir
   )
   Write-Message "Copying non-library files: $srcDir ==> $destDir..."
   $srcDir = (Convert-Path -LiteralPath $srcDir)
   $destDir = (Convert-Path -LiteralPath $destDir)

   Get-ChildItem -Path $srcDir -Recurse | Where-Object { $_.Extension -notin ('.dylib', '.a') } | ForEach-Object {
      $destinationPath = Join-Path -Path $destDir -ChildPath $_.FullName.Substring($srcDir.Length)
      if(-not (Test-Path($destinationPath))) 
      {
        Copy-Item -Path $_.FullName -Destination $destinationPath
      }
   }
}

function Create-FinalizedMacBuildArtifacts {
    param (
        [string]$arm64Dir,
        [string]$x64Dir,
        [string]$universalDir,
        [string[]]$filenameFilter = @("*.dylib","*.a"),
        [ValidateSet('universal', 'arm64')][string]$toolsMode = 'universal'
    )
    Write-Banner -Level 3 -Title "Finalizing Mac artifacts"
    if ($toolsMode -eq 'arm64') {
        Copy-NativeTools -arm64Dir $arm64Dir -x64Dir $x64Dir -destinationDir $universalDir
        if (Test-Path -LiteralPath $arm64Dir) { Remove-Item -Force -Recurse -Path $arm64Dir }
        if (Test-Path -LiteralPath $x64Dir) { Remove-Item -Force -Recurse -Path $x64Dir }
        return
    }
    ConvertTo-RelativeInstallPaths -directory $arm64Dir -filenameFilter $filenameFilter
    ConvertTo-RelativeInstallPaths -directory $x64Dir -filenameFilter $filenameFilter
    Create-UniversalBinaries -arm64Dir $arm64Dir -x64Dir $x64Dir -universalDir $universalDir -filenameFilter $filenameFilter
    Copy-NonLibraryFiles -srcDir $arm64Dir -destDir $universalDir
    Remove-Item -Force -Recurse -Path $arm64Dir
    Remove-Item -Force -Recurse -Path $x64Dir
    Remove-DylibSymlinks -libDir $universalDir
    Run-CreateDysmAndStripDebugSymbols -libDir $universalDir
}

function Update-LibraryPath {
    param (
        [string]$libPath
    )

    if (-not (Test-Path $libPath -PathType Leaf) -or (Get-MacFileType -Path $libPath) -ne 'MachO') {
        return
    }

    $otoolOutput = Invoke-MacOtool -LibraryPath $libPath
    $lines = @($otoolOutput)
    foreach ($line in $lines) {
        if (-not $line.StartsWith("`t")) {
            continue
        }

        $dependencyEnd = $line.IndexOf('(')
        if ($dependencyEnd -lt 2) { continue }
        $path = $line.Substring(1, $dependencyEnd - 1).Trim()
        $dirnameMatch = [regex]::Match($path, '^(.+)/[^/]+$')
        if (-not $dirnameMatch.Success) { continue }
        $dirname = $dirnameMatch.Groups[1].Value

        if ($dirname -match "/usr/lib" -or $dirname -match "/System") {
            continue
        }

        $newPath = $path.Replace($dirname, "@rpath")
        $dylibName = [System.IO.Path]::GetFileName($libPath)

        if ([System.IO.Path]::GetFileName($path) -eq $dylibName) {
            Invoke-MacInstallNameTool -Arguments @('-id', $newPath, $libPath) -LibraryPath $libPath
        }
        else {
            Invoke-MacInstallNameTool -Arguments @('-change', $path, $newPath, $libPath) -LibraryPath $libPath
        }
    }
}

function Invoke-MacOtool {
    param([Parameter(Mandatory=$true)][string]$LibraryPath)

    $output = & otool -L $LibraryPath
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0) {
        throw "otool failed for '$LibraryPath' (otool exited with $exitCode)."
    }
    return $output
}

function Invoke-MacInstallNameTool {
    param(
        [Parameter(Mandatory=$true)][string[]]$Arguments,
        [Parameter(Mandatory=$true)][string]$LibraryPath
    )

    & install_name_tool @Arguments
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0) {
        throw "install_name_tool failed for '$LibraryPath' (install_name_tool exited with $exitCode)."
    }
}

function ConvertTo-RelativeInstallPaths {
    param (
        [string]$directory,
        [string]$extension,
        [string[]]$filenameFilter
    )

    $libFiles = Get-ChildItem -Path $directory -Include $filenameFilter -Recurse -File
    foreach ($libFile in $libFiles) {
        if ((Get-MacFileType -Path $libFile.FullName) -ne 'MachO') {
            continue
        }
        $filePath = $libFile.FullName
        $fileName = $libFile.Name
        Set-ItemProperty -Path $filePath -Name IsReadOnly -Value $false
        Update-LibraryPath -libPath $filePath
    }
}

function Debug-WriteLibraryDependencies {
   param(
      [PSObject]$files
   )
   if (-not $global:showDebug) {
      return
   }

   foreach($mainFile in $mainFiles) {
      Write-Message "> $mainFile"
      Invoke-Expression "otool -L '$mainFile' | grep '@rpath'"
   }
}

function Get-FilesAndSymlinks {
    param (
        [Parameter(Mandatory=$true)][array]$files
    )

    $filesInDir = @()
    $symlinksInDir = @()
    # Separate symlinks from physical files
    foreach($file in $files) {
        if($file.Attributes -eq 'ReparsePoint') {
            $symlinksInDir += $file
        }
        else {
            $filesInDir += $file
        }
    }

    # Populate map with physical files
    $fileAndSymlinkInfo = @()
    foreach($file in $filesInDir) {
        $fileAndSymlinkInfo += @{
            Filename = $file
            Symlinks = $null
            NewFilename = $file
        }
    }

    # Find all symlinks for each physical file
    foreach($item in $fileAndSymlinkInfo)
    {
        $symlinks = @()
        foreach($symlink in $symlinksInDir) {
            $physicalFile = Resolve-Symlink -path $symlink
            if($physicalFile -eq $item.Filename) {
                $symlinks += $symlink
            }
        }
        $item.Symlinks = $symlinks
    }

    # Choose the shortest name for each set to be the new filename
    foreach($item in $fileAndSymlinkInfo)
    {
        $possibleFilenames = @()
        if($null -ne $item.Symlinks) {
            $possibleFilenames += $item.Symlinks
        }
        $possibleFilenames += $item.Filename
        $item.NewFilename = ($possibleFilenames | Sort-Object { (Split-Path $_ -Leaf).Length })[0]
    }

    return $fileAndSymlinkInfo
}

function Remove-DylibSymlinks {
    param (
        [Parameter(Mandatory=$true)][string]$libDir
    )

    Write-Message "Consolidating libraries and symlinks..."
    Push-Location "$libDir"

    # Enumerate files
    $physicalFiles = @()
    $dylibFiles = Get-ChildItem -Path . -Filter "*.dylib"
    if($dylibFiles.Count -eq 0) {
        Write-Message "> No .dylib files found.  Skipping step."
        Pop-Location
        return
    }
    $filesAndSymlinks = Get-FilesAndSymlinks -files $dylibFiles
    foreach ($item in $filesAndSymlinks) {
        $physicalFiles += $item.Filename
    }
    Debug-WriteLibraryDependencies $physicalFiles

    $mapOldToNewDependencies = @{}
    foreach( $item in $filesAndSymlinks ) {
        $checkDependencyFilename = Split-Path $item.Filename -Leaf
        $newDependencyFilename = Split-Path $item.NewFilename -Leaf
        if($checkDependencyFilename -ne $newDependencyFilename) {
            $mapOldToNewDependencies[$checkDependencyFilename] = $newDependencyFilename
        }
        foreach( $symlink in $item.Symlinks ) {
            $checkDependencyFilename = Split-Path $symlink -Leaf
            if($checkDependencyFilename -ne $newDependencyFilename) {
                $mapOldToNewDependencies[$checkDependencyFilename] = $newDependencyFilename
            }
        }
    }

    Write-Message "Updating files..."
    foreach ($item in $filesAndSymlinks) {
        # Main file
        Write-Message "> Updating: $($item.Filename)"
        if($null -eq $item.Symlinks) {
            continue;
        }
        $newFilename = Split-Path $item.NewFilename -Leaf
        Invoke-Expression "install_name_tool -id '@rpath/$newFilename' '$($item.Filename)'"

        foreach ($checkDependencyFilename in $mapOldToNewDependencies.Keys) {
            $newDependencyFilename = $mapOldToNewDependencies[$checkDependencyFilename]
            Invoke-Expression "install_name_tool -change '@rpath/$checkDependencyFilename' '@rpath/$newDependencyFilename' '$($item.Filename)'"
        }
    }

    Debug-WriteLibraryDependencies $physicalFiles

    Write-Message "Deleting symlinks..."
    foreach ($item in $filesAndSymlinks) {
        foreach($symlink in $item.Symlinks) {
            Write-Message "> Removing: $symlink"
            Remove-Item $symlink
        }
    }
 
    Write-Message "Renaming files..."
    foreach ($item in $filesAndSymlinks) {
        Write-Message "> Renaming: $($item.Filename) ==> $($item.NewFilename)"
        Move-Item -Path "$($item.Filename)" -Destination "$($item.NewFilename)"
    }

    Pop-Location
}

function Run-CreateDysmAndStripDebugSymbols {
    param (
        [Parameter(Mandatory=$true)][string]$libDir
    )

    Push-Location "$libDir"
    $libraries = (Get-ChildItem -Path . -Filter "*.dylib")
    foreach($library in $libraries) {
        Write-Message "> Processing: $library..."
        Write-Message ">> Running dsymutil"
        $dsymFilename = $library.Name + ".dSYM"
        dsymutil $library.Name -o $dsymFilename

        Write-Message ">> Running strip"
        strip -S $library.Name
    }
    Pop-Location
}

Export-ModuleMember -Function Create-FinalizedMacBuildArtifacts
