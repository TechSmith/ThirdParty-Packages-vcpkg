BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'MacBuild.psm1') -Force -DisableNameChecking
}

Describe 'createUniversalBinaries' {
    BeforeEach {
        $script:arm64Dir = Join-Path $TestDrive 'arm64'
        $script:x64Dir = Join-Path $TestDrive 'x64'
        $script:universalDir = Join-Path $TestDrive 'universal'
        New-Item -ItemType Directory -Path $script:arm64Dir, $script:x64Dir -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $script:arm64Dir 'settings.txt'), 'arm settings')
        [System.IO.File]::WriteAllText((Join-Path $script:arm64Dir 'libfixture.a'), 'arm archive')
        [System.IO.File]::WriteAllText((Join-Path $script:x64Dir 'libfixture.a'), 'x64 archive')
    }

    It 'createUniversalBinaries_textAndArchiveInputs_copiesTextAndMergesArchive_SLOW' {
        InModuleScope MacBuild {
            $arm64Dir = Join-Path $TestDrive 'arm64'
            $x64Dir = Join-Path $TestDrive 'x64'
            $universalDir = Join-Path $TestDrive 'universal'
            New-Item -ItemType Directory -Path $arm64Dir, $x64Dir -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $arm64Dir 'settings.txt'), 'arm settings')
            [System.IO.File]::WriteAllText((Join-Path $arm64Dir 'libfixture.a'), 'arm archive')
            [System.IO.File]::WriteAllText((Join-Path $x64Dir 'libfixture.a'), 'x64 archive')
            function Get-MacFileType { param($Path) 'Text' }
            function Get-MacArchitectures { param($Path) @('arm64') }
            function Invoke-MacLipo { param($Arm64Path, $X64Path, $DestinationPath) }
            function Copy-MacFile { param($SourcePath, $DestinationPath) }
            Mock Get-MacFileType {
                if ($Path -like '*.a') { return 'Archive' }
                return 'Text'
            }
            Mock Get-MacArchitectures {
                if ($Path -like '*arm64*') { return @('arm64') }
                if ($Path -like '*x64*') { return @('x86_64') }
                return @('arm64', 'x86_64')
                }
            Mock Invoke-MacLipo {}
            Mock Copy-MacFile {}

            Create-UniversalBinaries -arm64Dir $arm64Dir -x64Dir $x64Dir -universalDir $universalDir -filenameFilter @('*')

            Should -Invoke Invoke-MacLipo -Times 1 -Exactly
            Should -Invoke Get-MacArchitectures -Times 2 -Exactly
            Should -Invoke Copy-MacFile -Times 1 -Exactly -ParameterFilter { $SourcePath -like '*settings.txt' -and $DestinationPath -like '*settings.txt' }
        }
    }

    It 'createUniversalBinaries_binaryTypeMismatch_failsWithPaths' {
        InModuleScope MacBuild {
            $arm64Dir = Join-Path $TestDrive 'mismatch-arm64'
            $x64Dir = Join-Path $TestDrive 'mismatch-x64'
            $universalDir = Join-Path $TestDrive 'mismatch-universal'
            New-Item -ItemType Directory -Path $arm64Dir, $x64Dir -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $arm64Dir 'libfixture.a'), 'arm archive')
            [System.IO.File]::WriteAllText((Join-Path $x64Dir 'libfixture.a'), 'x64 archive')
            function Get-MacFileType { param($Path) 'Text' }
            function lipo { $global:LASTEXITCODE = 0 }
            function Copy-MacFile { param($SourcePath, $DestinationPath) }
            Mock Get-MacFileType {
                if ($Path -like '*mismatch-x64*') { return 'MachO' }
                if ($Path -like '*.a') { return 'Archive' }
                return 'MachO'
            }
            Mock Copy-MacFile {}

            { Create-UniversalBinaries -arm64Dir $arm64Dir -x64Dir $x64Dir -universalDir $universalDir -filenameFilter @('*') } |
                Should -Throw '*binary type mismatch*libfixture.a*'
        }
    }

    It 'createUniversalBinaries_swappedArchitecture_failsBeforeMerge' {
        InModuleScope MacBuild {
            $arm64Dir = Join-Path $TestDrive 'swapped-arm64'
            $x64Dir = Join-Path $TestDrive 'swapped-x64'
            $universalDir = Join-Path $TestDrive 'swapped-universal'
            New-Item -ItemType Directory -Path $arm64Dir, $x64Dir -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $arm64Dir 'libfixture.dylib'), 'arm')
            [System.IO.File]::WriteAllText((Join-Path $x64Dir 'libfixture.dylib'), 'x64')
            function Get-MacFileType { param($Path) 'MachO' }
            function Get-MacArchitectures { param($Path) @('arm64') }
            function Invoke-MacLipo { param($Arm64Path, $X64Path, $DestinationPath) }
            Mock Get-MacFileType { 'MachO' }
            Mock Get-MacArchitectures {
                if ($Path -like '*swapped-arm64*') { return @('x86_64') }
                return @('arm64')
            }
            Mock Invoke-MacLipo {}

            { Create-UniversalBinaries -arm64Dir $arm64Dir -x64Dir $x64Dir -universalDir $universalDir -filenameFilter @('*.dylib') } |
                Should -Throw '*Architecture mismatch*prevent overlapping slices*'
            Should -Invoke Invoke-MacLipo -Times 0 -Exactly
        }
    }

    It 'createUniversalBinaries_universalInput_rejectsOverlappingArchitectureSlices' {
        InModuleScope MacBuild {
            $arm64Dir = Join-Path $TestDrive 'overlap-arm64'
            $x64Dir = Join-Path $TestDrive 'overlap-x64'
            $universalDir = Join-Path $TestDrive 'overlap-universal'
            New-Item -ItemType Directory -Path $arm64Dir, $x64Dir -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $arm64Dir 'libfixture.dylib'), 'universal')
            [System.IO.File]::WriteAllText((Join-Path $x64Dir 'libfixture.dylib'), 'x64')
            function Get-MacFileType { param($Path) 'MachO' }
            function Get-MacArchitectures { param($Path) @('arm64') }
            function Invoke-MacLipo { param($Arm64Path, $X64Path, $DestinationPath) }
            Mock Get-MacFileType { 'MachO' }
            Mock Get-MacArchitectures {
                if ($Path -like '*overlap-arm64*') { return @('arm64', 'x86_64') }
                return @('x86_64')
            }
            Mock Invoke-MacLipo {}

            { Create-UniversalBinaries -arm64Dir $arm64Dir -x64Dir $x64Dir -universalDir $universalDir -filenameFilter @('*.dylib') } |
                Should -Throw '*Multi-architecture inputs are rejected*'
            Should -Invoke Invoke-MacLipo -Times 0 -Exactly
        }
    }

    It 'invokeMacOtool_pathWithSpaces_passesSingleArgument' {
        InModuleScope MacBuild {
            function otool { $script:capturedOtoolArgs = @($args); $global:LASTEXITCODE = 0; "`t/opt/Qt Framework/lib/libQt Core.dylib (compatibility version 1.0.0)" }
            $libraryPath = Join-Path $TestDrive 'Qt Framework/libQt Core.dylib'
            New-Item -ItemType Directory -Path (Split-Path $libraryPath) -Force | Out-Null
            [System.IO.File]::WriteAllText($libraryPath, 'binary')
            $null = Invoke-MacOtool -LibraryPath $libraryPath
            $script:capturedOtoolArgs | Should -Be @('-L', $libraryPath)
        }
    }

    It 'invokeMacOtool_nativeFailure_throwsWithExitCode' {
        InModuleScope MacBuild {
            function otool { $global:LASTEXITCODE = 7; 'otool error' }
            { Invoke-MacOtool -LibraryPath (Join-Path $TestDrive 'bad library.dylib') } |
                Should -Throw '*otool exited with 7*'
        }
    }

    It 'getMacArchitectures_archiveSlices_parsesArchitectureTokens' {
        InModuleScope MacBuild {
            function lipo { $global:LASTEXITCODE = 0; 'arm64 x86_64' }
            Get-MacArchitectures -Path (Join-Path $TestDrive 'archive with space.a') | Should -Be @('arm64', 'x86_64')
        }
    }

    It 'getMacArchitectures_nativeFailure_throwsWithExitCode' {
        InModuleScope MacBuild {
            function lipo { $global:LASTEXITCODE = 4; 'lipo error' }
            { Get-MacArchitectures -Path (Join-Path $TestDrive 'broken.a') } | Should -Throw '*lipo exited with 4*'
        }
    }

    It 'updateLibraryPath_machOWithPathSpaces_invokesSafeNativeCommands' {
        InModuleScope MacBuild {
            $libraryPath = Join-Path $TestDrive 'Qt Framework/libQt Core.dylib'
            function Get-MacFileType { param($Path) 'MachO' }
            function Invoke-MacOtool { param($LibraryPath) @("${LibraryPath}:", "`t/opt/Qt Framework/lib/libQt Core.dylib (compatibility version 1.0.0)") }
            function Invoke-MacInstallNameTool { param($Arguments, $LibraryPath) }
            Mock Invoke-MacOtool {
                @(
                    "${LibraryPath}:",
                    "`t/opt/Qt Framework/lib/libQt Gui.dylib (compatibility version 1.0.0)"
                )
            }
            Mock Invoke-MacInstallNameTool {}

            Update-LibraryPath -libPath $libraryPath

            Should -Invoke Invoke-MacOtool -Times 1 -Exactly -ParameterFilter { $LibraryPath -eq $libraryPath }
            Should -Invoke Invoke-MacInstallNameTool -Times 1 -Exactly -ParameterFilter {
                $LibraryPath -eq $libraryPath -and $Arguments[0] -eq '-change' -and
                $Arguments[1] -eq '/opt/Qt Framework/lib/libQt Gui.dylib' -and
                $Arguments[2] -eq '@rpath/libQt Gui.dylib'
            }
        }
    }

    It 'updateLibraryPath_installNameToolFailure_propagatesNativeError' {
        InModuleScope MacBuild {
            $libraryPath = Join-Path $TestDrive 'bad library.dylib'
            [System.IO.File]::WriteAllText($libraryPath, 'binary')
            function Get-MacFileType { param($Path) 'MachO' }
            function Invoke-MacOtool { param($LibraryPath) @("${LibraryPath}:", "`t/opt/lib/libDep.dylib (compatibility version 1.0.0)") }
            function Invoke-MacInstallNameTool { param($Arguments, $LibraryPath) }
            Mock Invoke-MacOtool { @("${LibraryPath}:", "`t/opt/lib/libDep.dylib (compatibility version 1.0.0)") }
            Mock Invoke-MacInstallNameTool { throw "install_name_tool exited with 9 for '$LibraryPath'" }

            { Update-LibraryPath -libPath $libraryPath } | Should -Throw '*install_name_tool exited with 9*'
        }
    }

    It 'invokeMacInstallNameTool_pathWithSpaces_passesSingleArguments' {
        InModuleScope MacBuild {
            function install_name_tool { $script:capturedInstallArgs = @($args); $global:LASTEXITCODE = 0 }
            $oldPath = '/opt/Qt Framework/lib/libQt Core.dylib'
            $newPath = '@rpath/libQt Core.dylib'
            $libraryPath = Join-Path $TestDrive 'Qt Framework/libQt Core.dylib'
            Invoke-MacInstallNameTool -Arguments @('-change', $oldPath, $newPath, $libraryPath) -LibraryPath $libraryPath
            $script:capturedInstallArgs | Should -Be @('-change', $oldPath, $newPath, $libraryPath)
        }
    }

    It 'invokeMacInstallNameTool_nativeFailure_throwsWithExitCode' {
        InModuleScope MacBuild {
            function install_name_tool { $global:LASTEXITCODE = 9 }
            $libraryPath = Join-Path $TestDrive 'bad library.dylib'
            { Invoke-MacInstallNameTool -Arguments @('-id', '@rpath/lib.dylib', $libraryPath) -LibraryPath $libraryPath } |
                Should -Throw '*install_name_tool exited with 9*'
        }
    }
}

Describe 'copyNativeTools' {
    It 'copyNativeTools_arm64TreePresent_copiesArmTreeAndRelocatesMachOOnly' {
        InModuleScope MacBuild {
            function Get-MacFileType { param($Path) 'Text' }
            function Copy-MacTree { param($SourcePath, $DestinationPath) }
            function Update-LibraryPath { param($libPath) }
            $arm64Dir = Join-Path $TestDrive 'tool-arm64'
            $x64Dir = Join-Path $TestDrive 'tool-x64'
            $destinationDir = Join-Path $TestDrive 'tools'
            New-Item -ItemType Directory -Path $arm64Dir -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $arm64Dir 'native-tool'), 'binary')
            [System.IO.File]::WriteAllText((Join-Path $arm64Dir 'tool.conf'), 'config')

            Mock Get-MacFileType {
                if ($Path -like '*native-tool') { return 'MachO' }
                return 'Text'
            }
            Mock Copy-MacTree {}
            Mock Update-LibraryPath {}

            Copy-NativeTools -arm64Dir $arm64Dir -x64Dir $x64Dir -destinationDir $destinationDir

            Should -Invoke Copy-MacTree -Times 1 -Exactly -ParameterFilter { $SourcePath -eq $arm64Dir -and $DestinationPath -eq $destinationDir }
            Should -Invoke Update-LibraryPath -Times 1 -Exactly -ParameterFilter { $libPath -like '*native-tool' }
        }
    }

    It 'copyNativeTools_arm64Missing_usesX64Fallback' {
        InModuleScope MacBuild {
            $x64Dir = Join-Path $TestDrive 'fallback-x64'
            $destinationDir = Join-Path $TestDrive 'fallback-tools'
            New-Item -ItemType Directory -Path $x64Dir -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $x64Dir 'tool.conf'), 'config')
            function Get-MacFileType { param($Path) 'Text' }
            function Copy-MacTree { param($SourcePath, $DestinationPath) }
            function Update-LibraryPath { param($libPath) }
            Mock Copy-MacTree {}
            Mock Update-LibraryPath {}

            Copy-NativeTools -arm64Dir (Join-Path $TestDrive 'missing-arm64') -x64Dir $x64Dir -destinationDir $destinationDir

            Should -Invoke Copy-MacTree -Times 1 -Exactly -ParameterFilter { $SourcePath -eq $x64Dir -and $DestinationPath -eq $destinationDir }
        }
    }
}
