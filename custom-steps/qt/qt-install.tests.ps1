BeforeAll {
    $script:repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
    $script:sourceRoot = $env:QT612_SOURCE_ROOT
    if (-not $script:sourceRoot) { $script:sourceRoot = Join-Path $script:repoRoot '_temp/qtbase-6.12-source' }
    if (-not (Test-Path "$script:sourceRoot/cmake/QtModuleHelpers.cmake")) {
        throw 'Set QT612_SOURCE_ROOT to a Qt v6.12.0 checkout for source-backed configure tests.'
    }
    $script:portRoot = Join-Path $TestDrive 'ports'
    foreach ($path in @('cmake/qt_install_submodule.cmake', 'cmake/qt_install_copyright.cmake', 'cmake/qt_port_details.cmake', 'port.data.cmake', 'portfile.cmake', 'qt.conf.in')) {
        $destination = Join-Path $script:portRoot "ports/qtbase/$path"
        New-Item -ItemType Directory -Path (Split-Path $destination) -Force | Out-Null
        $original = & git -C "$script:repoRoot/vcpkg" show "a8fd843b51157e24e6ced06a79ccdeb47a634527:ports/qtbase/$path"
        if ($LASTEXITCODE) { throw "Could not read pinned port file $path" }
        [IO.File]::WriteAllText($destination, ($original -join "`n") + "`n")
    }
    foreach ($patch in @('1002-tsc-qt-runtime-layout.patch')) {
        if (Test-Path "$PSScriptRoot/$patch") {
            & git -C $script:portRoot apply --unidiff-zero --ignore-whitespace "$PSScriptRoot/$patch"
            if ($LASTEXITCODE) { throw "Could not apply $patch" }
        }
    }
    $script:qtSource = Join-Path $TestDrive 'qt source'
    foreach ($path in @('cmake/QtModuleHelpers.cmake', 'src/corelib/Qt6CoreMacros.cmake')) {
        $destination = Join-Path $script:qtSource $path
        New-Item -ItemType Directory -Path (Split-Path $destination) -Force | Out-Null
        $original = & git -C $script:sourceRoot show "v6.12.0:$path"
        if ($LASTEXITCODE) { throw "Could not read exact Qt v6.12.0 source $path" }
        [IO.File]::WriteAllText($destination, ($original -join "`n") + "`n")
    }
    $sourcePatch = "$script:portRoot/ports/qtbase/1001-tsc-metatypes-layout.patch"
    if (Test-Path $sourcePatch) {
        & git -C $script:qtSource apply --unidiff-zero --ignore-whitespace $sourcePatch
        if ($LASTEXITCODE) { throw 'Could not apply Qt metatypes source patch' }
    }
    # Execute the real metatypes destination block and the real extraction/install tail.
    # Only moc generation is replaced by a prewritten JSON; no Qt compiler build needed.
    $module = Get-Content "$script:qtSource/cmake/QtModuleHelpers.cmake" -Raw
    $block = [regex]::Match($module, '(?s)    # Generate metatypes\r?\n.*?(?=    qt_internal_get_min_new_policy_cmake_version)')
    if (-not $block.Success) { throw 'Qt module metatypes block changed' }
    $macros = Get-Content "$script:qtSource/src/corelib/Qt6CoreMacros.cmake" -Raw
    $tail = [regex]::Match($macros, '(?s)    # TODO: Clean up Qt-specific installation not to happen in the public api\..*?(?=endfunction\(\))')
    if (-not $tail.Success) { throw 'Qt metatypes installation tail changed' }
    [IO.File]::WriteAllText("$script:qtSource/metatypes-block.cmake", $block.Value)
    [IO.File]::WriteAllText("$script:qtSource/metatypes-install-tail.cmake", $tail.Value)
}

Describe 'qtInstallSubmodule' {
    It 'qtFixupAndCleanup_windowsRuntimeSubtrees_copiesOnlyToolDependencies_SLOW' {
        $root = Join-Path $TestDrive 'windows assets'
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        $helper = "$script:portRoot/ports/qtbase/cmake/qt_install_submodule.cmake" -replace '\\', '/'
        $fixture = @'
cmake_minimum_required(VERSION 3.25)
set(CURRENT_PACKAGES_DIR "${CMAKE_CURRENT_LIST_DIR}/package")
set(CURRENT_INSTALLED_DIR "${CMAKE_CURRENT_LIST_DIR}/installed")
set(CURRENT_HOST_INSTALLED_DIR "${CMAKE_CURRENT_LIST_DIR}/host")
set(CURRENT_PORT_DIR "@PORTDIR@")
file(MAKE_DIRECTORY "${CURRENT_HOST_INSTALLED_DIR}/share/vcpkg-cmake" "${CURRENT_HOST_INSTALLED_DIR}/share/vcpkg-cmake-config")
file(WRITE "${CURRENT_HOST_INSTALLED_DIR}/share/vcpkg-cmake/vcpkg-port-config.cmake" "")
file(WRITE "${CURRENT_HOST_INSTALLED_DIR}/share/vcpkg-cmake-config/vcpkg-port-config.cmake" "")
include("@HELPER@")
function(vcpkg_copy_pdbs)
endfunction()
function(debug_message)
endfunction()
function(vcpkg_fixup_pkgconfig)
endfunction()
function(vcpkg_copy_tool_dependencies destination)
    file(COPY "${CURRENT_PACKAGES_DIR}/bin/needed.dll" DESTINATION "${destination}")
endfunction()
set(VCPKG_TARGET_IS_WINDOWS ON)
set(VCPKG_LIBRARY_LINKAGE dynamic)
file(MAKE_DIRECTORY "${CURRENT_PACKAGES_DIR}/bin/Qt/plugins/platforms" "${CURRENT_PACKAGES_DIR}/bin/Qt/qml/Example" "${CURRENT_PACKAGES_DIR}/tools/Qt6/bin")
file(WRITE "${CURRENT_PACKAGES_DIR}/bin/needed.dll" "dependency")
file(WRITE "${CURRENT_PACKAGES_DIR}/bin/unneeded.dll" "not a tool dependency")
file(WRITE "${CURRENT_PACKAGES_DIR}/bin/Qt/plugins/platforms/qwindows.dll" "plugin")
file(WRITE "${CURRENT_PACKAGES_DIR}/bin/Qt/qml/Example/qmldir" "module Example")
qt_fixup_and_cleanup()
if(NOT EXISTS "${CURRENT_PACKAGES_DIR}/tools/Qt6/bin/needed.dll")
    message(FATAL_ERROR "Tool dependency missing")
endif()
if(EXISTS "${CURRENT_PACKAGES_DIR}/tools/Qt6/bin/unneeded.dll" OR EXISTS "${CURRENT_PACKAGES_DIR}/tools/Qt6/bin/Qt")
    message(FATAL_ERROR "Runtime assets copied into tools")
endif()
if(NOT EXISTS "${CURRENT_PACKAGES_DIR}/bin/Qt/plugins/platforms/qwindows.dll" OR NOT EXISTS "${CURRENT_PACKAGES_DIR}/bin/Qt/qml/Example/qmldir")
    message(FATAL_ERROR "Runtime assets removed")
endif()
'@
        [IO.File]::WriteAllText("$root/check.cmake", $fixture.Replace('@HELPER@', $helper).Replace('@PORTDIR@', ("$script:portRoot/ports/qtbase" -replace '\\', '/')))
        & cmake -P "$root/check.cmake"
        $LASTEXITCODE | Should -Be 0
    }

    It 'qtExtractMetatypes_releaseAndDebugInstall_preservesFilesAndRelocatableExports_SLOW' {
        $root = Join-Path $TestDrive 'metatypes assets'
        $source = "$root/source"
        New-Item -ItemType Directory -Path $source -Force | Out-Null
        $fixture = @'
cmake_minimum_required(VERSION 3.25)
project(MetatypesFixture NONE)
set(QT_NO_CREATE_VERSIONLESS_FUNCTIONS ON)
include("@QTSOURCE@/src/corelib/Qt6CoreMacros.cmake")
function(qt6_extract_metatypes target)
    cmake_parse_arguments(arg "__QT_INTERNAL_INSTALL" "__QT_INTERNAL_INSTALL_DIR" "" ${ARGN})
    set(metatypes_file "${CMAKE_CURRENT_BINARY_DIR}/qt6fixture_metatypes.json")
    file(WRITE "${metatypes_file}" "{\"configuration\":\"${CMAKE_BUILD_TYPE}\"}")
    set_property(TARGET ${target} PROPERTY INTERFACE_QT_META_TYPES_FILE_NAME qt6fixture_metatypes.json)
    set(internal_install_option INTERNAL_INSTALL)
    include("@QTSOURCE@/metatypes-install-tail.cmake")
endfunction()
add_library(Fixture INTERFACE)
set(target Fixture)
set(target_type STATIC_LIBRARY)
set(arg_NO_GENERATE_METATYPES FALSE)
set(QT_WILL_INSTALL ON)
set(INSTALL_ARCHDATADIR .)
set(INSTALL_LIBDIR lib)
include("@QTSOURCE@/metatypes-block.cmake")
get_target_property(metadata Fixture INTERFACE_QT_META_TYPES_INSTALL_FILE)
if(NOT metadata STREQUAL "lib/Qt/metatypes/qt6fixture_metatypes.json")
    message(FATAL_ERROR "Metatypes outside published lib tree: ${metadata}")
endif()
install(TARGETS Fixture EXPORT FixtureTargets)
install(EXPORT FixtureTargets DESTINATION share/Fixture)
'@
        [IO.File]::WriteAllText("$source/CMakeLists.txt", $fixture.Replace('@QTSOURCE@', ($script:qtSource -replace '\\', '/')))
        foreach ($config in @('Release', 'Debug')) {
            & cmake -S $source -B "$root/$config" -G Ninja "-DCMAKE_BUILD_TYPE=$config"
            $LASTEXITCODE | Should -Be 0
            $prefix = if ($config -eq 'Debug') { "$root/package/debug" } else { "$root/package" }
            & cmake --install "$root/$config" --prefix $prefix
            $LASTEXITCODE | Should -Be 0
            (Get-Content "$prefix/lib/Qt/metatypes/qt6fixture_metatypes.json" -Raw) | Should -Match $config
            (Get-Content "$prefix/share/Fixture/FixtureTargets.cmake" -Raw) | Should -Match '/lib/Qt/metatypes/qt6fixture_metatypes.json'
        }
        # Run the pinned real config merger and the patched real cleanup, not a string assertion.
        $cleanup = @'
cmake_minimum_required(VERSION 3.25)
set(CURRENT_PACKAGES_DIR "@ROOT@/package")
set(CURRENT_INSTALLED_DIR "@ROOT@/installed")
set(CURRENT_HOST_INSTALLED_DIR "@ROOT@/host")
set(CURRENT_PORT_DIR "@PORTDIR@")
file(MAKE_DIRECTORY "${CURRENT_HOST_INSTALLED_DIR}/share/vcpkg-cmake" "${CURRENT_HOST_INSTALLED_DIR}/share/vcpkg-cmake-config")
file(WRITE "${CURRENT_HOST_INSTALLED_DIR}/share/vcpkg-cmake/vcpkg-port-config.cmake" "")
file(WRITE "${CURRENT_HOST_INSTALLED_DIR}/share/vcpkg-cmake-config/vcpkg-port-config.cmake" "")
include("@HELPER@")
include("@VCPKG@/ports/vcpkg-cmake-config/vcpkg_cmake_config_fixup.cmake")
include("@VCPKG@/scripts/cmake/z_vcpkg_function_arguments.cmake")
include("@VCPKG@/scripts/cmake/vcpkg_list.cmake")
function(vcpkg_copy_pdbs)
endfunction()
function(debug_message)
endfunction()
function(vcpkg_fixup_pkgconfig)
endfunction()
vcpkg_cmake_config_fixup(PACKAGE_NAME Fixture)
qt_fixup_and_cleanup()
if(EXISTS "${CURRENT_PACKAGES_DIR}/debug/share")
    message(FATAL_ERROR "Debug share was not cleaned")
endif()
foreach(config "" "debug/")
    if(NOT EXISTS "${CURRENT_PACKAGES_DIR}/${config}lib/Qt/metatypes/qt6fixture_metatypes.json")
        message(FATAL_ERROR "Metatypes lost during cleanup")
    endif()
endforeach()
'@
        $cleanup = $cleanup.Replace('@ROOT@', ($root -replace '\\', '/')).Replace('@HELPER@', ("$script:portRoot/ports/qtbase/cmake/qt_install_submodule.cmake" -replace '\\', '/')).Replace('@PORTDIR@', ("$script:portRoot/ports/qtbase" -replace '\\', '/')).Replace('@VCPKG@', ("$script:repoRoot/vcpkg" -replace '\\', '/'))
        [IO.File]::WriteAllText("$root/cleanup.cmake", $cleanup)
        & cmake -P "$root/cleanup.cmake"
        $LASTEXITCODE | Should -Be 0
        $relocated = "$root/relocated package"
        Move-Item "$root/package" $relocated
        $consumer = @'
cmake_minimum_required(VERSION 3.25)
project(ConsumeMetatypes NONE)
include("${SDK_ROOT}/share/Fixture/FixtureTargets.cmake")
add_library(Consumer INTERFACE)
set_property(TARGET Consumer PROPERTY QT_CONSUMES_METATYPES TRUE)
target_link_libraries(Consumer INTERFACE Fixture)
file(GENERATE OUTPUT "${CMAKE_BINARY_DIR}/metadata.txt" CONTENT "$<TARGET_PROPERTY:Consumer,INTERFACE_SOURCES>")
'@
        New-Item -ItemType Directory -Path "$root/consumer" -Force | Out-Null
        [IO.File]::WriteAllText("$root/consumer/CMakeLists.txt", $consumer)
        foreach ($config in @('Release', 'Debug')) {
            & cmake -S "$root/consumer" -B "$root/consumer$config" -G Ninja "-DCMAKE_BUILD_TYPE=$config" "-DSDK_ROOT=$relocated"
            $LASTEXITCODE | Should -Be 0
            $metadataPath = (Get-Content "$root/consumer$config/metadata.txt" -Raw).Trim()
            Test-Path -LiteralPath $metadataPath | Should -BeTrue
            $metadataPath | Should -BeLike "$($relocated -replace '\\', '/')/*"
        }
    }
}

Describe 'qtNativeToolTargets' {
    It 'qtCheckIfToolsWillBeBuilt_arm64CrossBuildForceEnabled_exportsInstalledToolNames' {
        $toolHelpers = & git -C $script:sourceRoot show 'v6.12.0:cmake/QtToolHelpers.cmake'
        if ($LASTEXITCODE -ne 0) { throw 'Could not read exact Qt v6.12.0 tool helper' }
        $toolHelpersText = $toolHelpers -join "`n"
        $portHelper = Get-Content "$script:portRoot/ports/qtbase/cmake/qt_install_submodule.cmake" -Raw

        $portHelper | Should -Match '(?s)VCPKG_TARGET_IS_OSX AND VCPKG_TARGET_ARCHITECTURE STREQUAL "arm64"\).*?-DQT_FORCE_BUILD_TOOLS:BOOL=ON'
        $toolHelpersText | Should -Match 'set\(\$\{out_var\} \$\{name\}_native PARENT_SCOPE\)'
        $toolHelpersText | Should -Match 'OUTPUT_NAME \$\{name\}\s+EXPORT_NAME \$\{name\}'
        $toolHelpersText | Should -Match 'string\(REGEX REPLACE "_native\$" "" tool_name'
        $toolHelpersText | Should -Match 'qt_install\(EXPORT "\$\{export_name\}"'
        $portFile = Get-Content "$script:portRoot/ports/qtbase/portfile.cmake" -Raw
        $portFile | Should -Match 'HostData=share/Qt6'
        $portFile | Should -Match 'HostBinaries=tools/Qt6/bin'
        $portFile | Should -Match 'HostLibraries=lib'
        $portFile | Should -Match 'HostLibraryExecutables=tools/Qt6/bin'
    }
}
