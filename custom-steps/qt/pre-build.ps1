Import-Module "$PSScriptRoot/../../scripts/ps-modules/Build" -DisableNameChecking

foreach ($patch in @(
    @{ File = '1001-tsc-qt-module-selection.patch'; Description = 'Qt module selection and native multimedia defaults' },
    @{ File = '1002-tsc-qt-runtime-layout.patch'; Description = 'Qt runtime layout, metatypes, and native macOS tools' }
)) {
    $patchSuccess = Apply-VcpkgCorePatch `
        -PatchFile (Join-Path $PSScriptRoot $patch.File) `
        -Description $patch.Description
    if (-not $patchSuccess) {
        Write-Message "FATAL: Failed to apply pinned Qt patch $($patch.File)" -Error
        exit 1
    }
}
