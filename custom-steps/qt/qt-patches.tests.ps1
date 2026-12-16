BeforeAll {
    $script:repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
    $script:vcpkgRoot = Join-Path $script:repoRoot 'vcpkg'
    Import-Module (Join-Path $script:repoRoot 'scripts/ps-modules/Build/Build.psm1') -Force -DisableNameChecking
}

Describe 'applyQtPatches' {
    BeforeEach {
        $script:testRoot = Join-Path ([System.IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
        foreach ($manifestPath in @('ports/qt/vcpkg.json', 'ports/qtmultimedia/vcpkg.json')) {
            $destination = Join-Path $script:testRoot $manifestPath
            New-Item -ItemType Directory -Path (Split-Path $destination) -Force | Out-Null
            $original = & git -C $script:vcpkgRoot show "HEAD:$manifestPath"
            if ($LASTEXITCODE -ne 0) { throw "Could not read pinned manifest $manifestPath" }
            [System.IO.File]::WriteAllText($destination, ($original -join "`n") + "`n", [System.Text.UTF8Encoding]::new($false))
        }
    }

    AfterEach {
        Remove-Item -LiteralPath $script:testRoot -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'applyQtPatches_pinnedManifests_preservesSelection' {
        $patchFile = Join-Path $PSScriptRoot '1001-tsc-qt-module-selection.patch'
        $applied = Apply-VcpkgCorePatch -PatchFile $patchFile -WorkingDirectory $script:testRoot -Description 'Qt module selection'
        $applied | Should -BeTrue

        $qt = Get-Content -Raw (Join-Path $script:testRoot 'ports/qt/vcpkg.json') | ConvertFrom-Json -AsHashtable
        $qt.name | Should -Be 'qt'
        $qt.version | Should -Be '6.12.0'
        @($qt.dependencies | ForEach-Object name) | Should -Be @('qtbase', 'qtbase', 'qtbase', 'qtdeclarative', 'qtmultimedia', 'qtsvg')
        $qt.dependencies[0].features | Should -Be @('gui', 'widgets', 'network', 'png', 'jpeg', 'freetype', 'harfbuzz', 'doubleconversion', 'opengl')
        $qt.dependencies[1].platform | Should -Be 'windows'
        $qt.dependencies[1].features | Should -Be @('openssl', 'windeployqt')
        $qt.dependencies[2].platform | Should -Be 'osx'
        $qt.dependencies[2].features | Should -Be @('securetransport')
        $qt['default-features'] | Should -BeNullOrEmpty
        $qt.features['default-features'].dependencies | Should -BeNullOrEmpty

        $multimedia = Get-Content -Raw (Join-Path $script:testRoot 'ports/qtmultimedia/vcpkg.json') | ConvertFrom-Json -AsHashtable
        @($multimedia['default-features'] | ForEach-Object { if ($_ -is [string]) { $_ } else { $_.name } }) | Should -Not -Contain 'ffmpeg'
        $multimedia.features.ffmpeg | Should -Not -BeNullOrEmpty

        $beforeRerun = @('ports/qt/vcpkg.json', 'ports/qtmultimedia/vcpkg.json') | ForEach-Object {
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes((Join-Path $script:testRoot $_)))
        }
        (Apply-VcpkgCorePatch -PatchFile $patchFile -WorkingDirectory $script:testRoot -Description 'Qt module selection') | Should -BeTrue
        $afterRerun = @('ports/qt/vcpkg.json', 'ports/qtmultimedia/vcpkg.json') | ForEach-Object {
            [Convert]::ToBase64String([System.IO.File]::ReadAllBytes((Join-Path $script:testRoot $_)))
        }
        $afterRerun | Should -Be $beforeRerun
    }

    It 'applyQtPatches_fullSequenceTwice_preservesPatchedTree' {
        $paths = @(
            'ports/qtbase/cmake/qt_install_submodule.cmake',
            'ports/qtbase/portfile.cmake',
            'ports/qtbase/qt.conf.in'
        )
        foreach ($path in @('ports/qt/vcpkg.json', 'ports/qtmultimedia/vcpkg.json') + $paths) {
            $destination = Join-Path $script:testRoot $path
            New-Item -ItemType Directory -Path (Split-Path $destination) -Force | Out-Null
            $original = & git -C $script:vcpkgRoot show "HEAD:$path"
            if ($LASTEXITCODE -ne 0) { throw "Could not read pinned Qt file $path" }
            [System.IO.File]::WriteAllText($destination, ($original -join "`n") + "`n", [System.Text.UTF8Encoding]::new($false))
        }

        $patches = @('1001-tsc-qt-module-selection.patch', '1002-tsc-qt-runtime-layout.patch')
        foreach ($pass in 1..2) {
            foreach ($patch in $patches) {
                (Apply-VcpkgCorePatch -PatchFile (Join-Path $PSScriptRoot $patch) -WorkingDirectory $script:testRoot -Description "Qt full patch sequence $pass") | Should -BeTrue
            }
            $currentTree = @('ports/qt/vcpkg.json', 'ports/qtmultimedia/vcpkg.json') + $paths | ForEach-Object {
                [Convert]::ToBase64String([System.IO.File]::ReadAllBytes((Join-Path $script:testRoot $_)))
            }
            if ($pass -eq 1) { $script:patchedTree = $currentTree }
        }

        $currentTree | Should -Be $script:patchedTree
    }
}

Describe 'applyQtRuntimeLayoutPatch' {
    It 'applyQtRuntimeLayoutPatch_pinnedHelperPlatformPathsAndNativeTools_routesExpectedInstallLayout' {
        $patchFile = Join-Path $PSScriptRoot '1002-tsc-qt-runtime-layout.patch'
        $files = @(
            'ports/qtbase/cmake/qt_install_submodule.cmake',
            'ports/qtbase/portfile.cmake',
            'ports/qtbase/qt.conf.in'
        )
        $workingDirectory = Join-Path ([System.IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
        try {
            foreach ($path in $files) {
                $destination = Join-Path $workingDirectory $path
                New-Item -ItemType Directory -Path (Split-Path $destination) -Force | Out-Null
                $original = & git -C $script:vcpkgRoot show "HEAD:$path"
                if ($LASTEXITCODE -ne 0) { throw "Could not read pinned Qt helper $path" }
                [System.IO.File]::WriteAllText($destination, ($original -join "`n") + "`n", [System.Text.UTF8Encoding]::new($false))
            }

            (Apply-VcpkgCorePatch -PatchFile $patchFile -WorkingDirectory $workingDirectory -Description 'Qt runtime layout') | Should -BeTrue

            $installHelper = Get-Content -Raw (Join-Path $workingDirectory $files[0])
            $portfile = Get-Content -Raw (Join-Path $workingDirectory $files[1])
            $qtConf = Get-Content -Raw (Join-Path $workingDirectory $files[2])
            $installHelper | Should -Match 'set\(qt_plugindir "bin/Qt/plugins"\)'
            $installHelper | Should -Match 'set\(qt_qmldir "bin/Qt/qml"\)'
            $installHelper | Should -Match 'set\(qt_plugindir "lib/Qt/plugins"\)'
            $installHelper | Should -Match 'set\(qt_qmldir "lib/Qt/qml"\)'
            $installHelper | Should -Match '\$\{qt_qmldir\}'
            $portfile | Should -Match 'set\(QT6_PLUGINSDIR "bin/Qt/plugins"\)'
            $portfile | Should -Match 'set\(QT6_QMLDIR "bin/Qt/qml"\)'
            $portfile | Should -Match 'set\(QT6_PLUGINSDIR "lib/Qt/plugins"\)'
            $portfile | Should -Match 'set\(QT6_QMLDIR "lib/Qt/qml"\)'
            $qtConf | Should -Match '@QT6_PLUGINSDIR@'
            $qtConf | Should -Match '@QT6_QMLDIR@'
            $installHelper | Should -Match '(?s)VCPKG_TARGET_IS_OSX AND VCPKG_TARGET_ARCHITECTURE STREQUAL "arm64"\).*?-DQT_FORCE_BUILD_TOOLS:BOOL=ON'
            $portfile | Should -Match 'set\(QT6_HOST_BINDIR "tools/Qt6/bin"\)'
            $portfile | Should -Match 'HostData=share/Qt6'
            $portfile | Should -Match 'HostPrefix=\./\.\./\.\./'
            $portfile | Should -Match 'HostBinaries=tools/Qt6/bin'
            $portfile | Should -Match 'HostLibraries=lib'
            $portfile | Should -Match 'HostLibraryExecutables=tools/Qt6/bin'
        }
        finally {
            Remove-Item -LiteralPath $workingDirectory -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'getArtifactName' {
    It 'getArtifactName_emptyCustomTriplet_usesBuildType' {
        InModuleScope Build {
            Mock Get-IsOnWindowsOS { $true }
            Get-ArtifactName -packageName qt -packageAndFeatures qt -linkType dynamic -buildType release -customTriplet ''
        } | Should -Be 'qt-windows-release'
    }
}
