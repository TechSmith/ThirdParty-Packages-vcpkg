vcpkg_from_github(
    OUT_SOURCE_PATH SOURCE_PATH
    REPO thorvg/thorvg
    REF "v${VERSION}"
    SHA512 daa282f68fa26d4552ee3a5f6507ef6da72a95332aac88d9ffdbdb1d3257f5323bd4054fe50fc954215a73fa3df0445560c2bfb1fae7a17534c29e9925ee41f2
    HEAD_REF master
    PATCHES
        harden-jerryscript.patch
        use-system-libwebp.patch
)

if ("tools" IN_LIST FEATURES)
    list(APPEND BUILD_OPTIONS -Dtools=all)
endif()

# Harden the bundled JerryScript used by Lottie expressions:
#   JERRY_VM_HALT=1       — compile in the VM halt callback mechanism so
#                           infinite loops can be terminated.
#   JERRY_STACK_LIMIT=96  — cap the JS native stack at 96 KB to prevent
#                           stack-overflow crashes from deeply recursive scripts.
string(APPEND JERRY_HARDENING_FLAGS " -DJERRY_VM_HALT=1 -DJERRY_STACK_LIMIT=96")

# Older Windows runtime libraries crash when initializing a std::mutex with the
# constexpr constructor optimization. Disabling it avoids the crash.
if(VCPKG_TARGET_IS_WINDOWS)
    string(APPEND JERRY_HARDENING_FLAGS " -D_DISABLE_CONSTEXPR_MUTEX_CONSTRUCTOR")
endif()

vcpkg_configure_meson(
    SOURCE_PATH "${SOURCE_PATH}"
    OPTIONS
        ${BUILD_OPTIONS}
        # see ${SOURCE_PATH}/meson_options.txt
        -Dstatic=true # Use static modules
        -Dengines=['cpu']
        -Dloaders=all
        -Dsavers=all
        -Dsimd=true
        -Dbindings=capi
        -Dtests=false
        -Dstrip=false
        -Dextra=['lottie_exp']
        -Dcpp_args=${JERRY_HARDENING_FLAGS}
    OPTIONS_DEBUG
        -Dlog=true
        -Dbindir=${CURRENT_PACKAGES_DIR}/debug/bin
    OPTIONS_RELEASE
        -Dbindir=${CURRENT_PACKAGES_DIR}/bin
)
vcpkg_install_meson()
vcpkg_fixup_pkgconfig()

if(VCPKG_LIBRARY_LINKAGE STREQUAL "static")
    vcpkg_replace_string("${CURRENT_PACKAGES_DIR}/include/thorvg-1/thorvg.h" "#ifndef TVG_STATIC" "#if 0")
else()
    vcpkg_replace_string("${CURRENT_PACKAGES_DIR}/include/thorvg-1/thorvg.h" "#ifndef TVG_STATIC" "#if 1")
endif()

if ("tools" IN_LIST FEATURES)
    vcpkg_copy_tools(TOOL_NAMES tvg-svg2png tvg-lottie2gif AUTO_CLEAN)
endif()

file(REMOVE_RECURSE "${CURRENT_PACKAGES_DIR}/debug/share")

vcpkg_install_copyright(FILE_LIST "${SOURCE_PATH}/LICENSE")
