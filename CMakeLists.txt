cmake_minimum_required(VERSION 3.20)
project(Shrew VERSION 0.2.6 LANGUAGES CXX)

set(CMAKE_INSTALL_LIBDIR "lib" CACHE PATH "Object code libraries")
include(GNUInstallDirs)
set(SHREW_APP_ID io.github.jc372.shrew)
file(RELATIVE_PATH SHREW_DATA_FROM_BIN "${CMAKE_INSTALL_FULL_BINDIR}" "${CMAKE_INSTALL_FULL_DATADIR}/shrew")
file(RELATIVE_PATH SHREW_COLLECTORS_FROM_BIN "${CMAKE_INSTALL_FULL_BINDIR}" "${CMAKE_INSTALL_FULL_LIBEXECDIR}/shrew")
set(SHREW_PYTHON "python3" CACHE STRING "Python for a script collector put in SHREW_COLLECTORS; Shrew's own need none")

# Rust: the core every window links (core/), and the Linux collectors (collectors/). Cargo only rebuilds what changed.
find_program(CARGO cargo HINTS "$ENV{CARGO_HOME}/bin" "$ENV{HOME}/.cargo/bin" REQUIRED)
set(SHREW_CARGO_DIR "${CMAKE_CURRENT_BINARY_DIR}/cargo")
set(SHREW_BUILD_COLLECTORS "${SHREW_CARGO_DIR}/release")
if(WIN32 AND NOT MINGW)
    set(SHREW_CORE_LIB "${SHREW_CARGO_DIR}/release/shrew_core.lib")
else()
    set(SHREW_CORE_LIB "${SHREW_CARGO_DIR}/release/libshrew_core.a")
endif()
add_custom_target(shrew_core_build
    COMMAND "${CARGO}" build --release --locked --lib --manifest-path "${CMAKE_CURRENT_SOURCE_DIR}/core/Cargo.toml"
        --target-dir "${SHREW_CARGO_DIR}"
    BYPRODUCTS "${SHREW_CORE_LIB}"
    USES_TERMINAL VERBATIM)
add_library(shrew_core STATIC IMPORTED GLOBAL)
set_target_properties(shrew_core PROPERTIES IMPORTED_LOCATION "${SHREW_CORE_LIB}")
add_dependencies(shrew_core shrew_core_build)
# What Rust's standard library needs from the system (cargo rustc -- --print native-static-libs).
if(WIN32)
    set_property(TARGET shrew_core PROPERTY INTERFACE_LINK_LIBRARIES ws2_32 userenv ntdll bcrypt advapi32 kernel32)
else()
    find_package(Threads REQUIRED)
    set_property(TARGET shrew_core PROPERTY INTERFACE_LINK_LIBRARIES Threads::Threads ${CMAKE_DL_LIBS} m)
endif()

# Other systems bring their own collectors (docs/COLLECTORS.md).
if(WIN32 OR APPLE)
    set(SHREW_LINUX_COLLECTORS_DEFAULT OFF)
else()
    set(SHREW_LINUX_COLLECTORS_DEFAULT ON)
endif()
option(SHREW_LINUX_COLLECTORS "Build and install the Linux collectors" ${SHREW_LINUX_COLLECTORS_DEFAULT})
if(SHREW_LINUX_COLLECTORS)
    add_custom_target(collectors ALL
        COMMAND "${CARGO}" build --release --locked --manifest-path "${CMAKE_CURRENT_SOURCE_DIR}/collectors/Cargo.toml"
            --target-dir "${SHREW_CARGO_DIR}"
        USES_TERMINAL VERBATIM)
else()
    add_custom_target(collectors)
endif()

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
find_package(Qt6 6.8 REQUIRED COMPONENTS Gui Network Qml Quick)
find_package(Qt6 6.8 QUIET OPTIONAL_COMPONENTS DBus Test)
qt_standard_project_setup(REQUIRES 6.8)

# The window: everything but main(), so the tests can drive it.
add_library(shrew_app STATIC src/app/platform.cpp src/app/dashboard.cpp src/app/graphics.cpp)
target_include_directories(shrew_app PUBLIC src/app)
target_link_libraries(shrew_app PUBLIC Qt6::Gui Qt6::Network Qt6::Qml Qt6::Quick shrew_core)
target_link_libraries(shrew_app PRIVATE ${CMAKE_DL_LIBS})  # graphics.cpp loads libvulkan at run time, if present
if(CMAKE_SYSTEM_NAME STREQUAL "Linux" AND CMAKE_CXX_COMPILER_ID MATCHES "^(GNU|Clang)$")
    # Qt on some distributions protects exported data such as staticMetaObject.
    # Compile the library and its callers as PIC to avoid ELF copy relocations.
    target_compile_options(shrew_app PUBLIC -fPIC)
endif()
target_compile_definitions(shrew_app PUBLIC
    SHREW_VERSION="${PROJECT_VERSION}"
    SHREW_DATA_FROM_BIN="${SHREW_DATA_FROM_BIN}"
    SHREW_COLLECTORS_FROM_BIN="${SHREW_COLLECTORS_FROM_BIN}"
    SHREW_BUILD_COLLECTORS="${SHREW_BUILD_COLLECTORS}"
    SHREW_SOURCE_DATA="${CMAKE_CURRENT_SOURCE_DIR}/src"
    SHREW_PYTHON="${SHREW_PYTHON}")
if(TARGET Qt6::DBus AND NOT WIN32 AND NOT APPLE)
    target_sources(shrew_app PRIVATE src/app/session.cpp)
    target_link_libraries(shrew_app PUBLIC Qt6::DBus)
    target_compile_definitions(shrew_app PUBLIC SHREW_WITH_DBUS)
endif()
if(WIN32)
    target_link_libraries(shrew_app PUBLIC iphlpapi)  # router()
endif()
if(MSVC)
    target_compile_options(shrew_app PRIVATE /W4)
else()
    target_compile_options(shrew_app PRIVATE -Wall -Wextra)
endif()

add_executable(shrew src/app/main.cpp)
target_link_libraries(shrew PRIVATE shrew_app)
add_dependencies(shrew collectors)

install(TARGETS shrew RUNTIME DESTINATION "${CMAKE_INSTALL_BINDIR}")
if(SHREW_LINUX_COLLECTORS)
    install(PROGRAMS "${SHREW_BUILD_COLLECTORS}/sample" "${SHREW_BUILD_COLLECTORS}/diskmap"
        DESTINATION "${CMAKE_INSTALL_LIBEXECDIR}/shrew")
endif()
install(DIRECTORY src/ui DESTINATION "${CMAKE_INSTALL_DATADIR}/shrew" FILES_MATCHING PATTERN "*.qml" PATTERN "*.js")
install(DIRECTORY src/fonts DESTINATION "${CMAKE_INSTALL_DATADIR}/shrew")
install(FILES "data/${SHREW_APP_ID}.desktop" DESTINATION "${CMAKE_INSTALL_DATADIR}/applications")
install(FILES "data/${SHREW_APP_ID}.metainfo.xml" DESTINATION "${CMAKE_INSTALL_DATADIR}/metainfo")
install(FILES "data/${SHREW_APP_ID}.svg"
    DESTINATION "${CMAKE_INSTALL_DATADIR}/icons/hicolor/scalable/apps")
install(FILES "data/${SHREW_APP_ID}.svg" DESTINATION "${CMAKE_INSTALL_DATADIR}/shrew")
install(FILES LICENSE THIRD-PARTY-NOTICES.md DESTINATION "${CMAKE_INSTALL_DATADIR}/licenses/shrew")
install(FILES THIRD-PARTY-NOTICES.md DESTINATION "${CMAKE_INSTALL_DATADIR}/shrew")  # About's "Licenses" opens it

option(SHREW_WITH_PLASMA "Bundle the Plasma 6 tray widget with Shrew" ON)
if(SHREW_WITH_PLASMA)
    configure_file(plasma/metadata.json.in plasma/metadata.json @ONLY)
    set(SHREW_PLASMOID_DIR "${CMAKE_INSTALL_DATADIR}/plasma/plasmoids/${SHREW_APP_ID}")
    install(FILES "${CMAKE_CURRENT_BINARY_DIR}/plasma/metadata.json" DESTINATION "${SHREW_PLASMOID_DIR}")
    install(DIRECTORY plasma/contents DESTINATION "${SHREW_PLASMOID_DIR}")
    install(FILES src/ui/ShrewIcon.qml src/ui/RunningShrew.qml DESTINATION "${SHREW_PLASMOID_DIR}/contents/ui")
endif()

include(CTest)
if(BUILD_TESTING)
    if(NOT TARGET Qt6::Test)
        message(FATAL_ERROR "The tests need Qt Test")
    endif()
    foreach(name smoke themes platform)
        add_executable(test_${name} tests/app/${name}.cpp)
        target_link_libraries(test_${name} PRIVATE shrew_app Qt6::Test)
        add_dependencies(test_${name} collectors)
    endforeach()
    add_test(NAME dashboard-smoke COMMAND test_smoke)
    add_test(NAME themes COMMAND test_themes)
    add_test(NAME platform COMMAND test_platform)
    if(SHREW_LINUX_COLLECTORS)
        add_test(NAME collectors COMMAND "${CARGO}" test --release --locked --quiet
            --manifest-path "${CMAKE_CURRENT_SOURCE_DIR}/collectors/Cargo.toml" --target-dir "${SHREW_CARGO_DIR}")
    endif()
    add_test(NAME core COMMAND "${CARGO}" test --release --locked --quiet
        --manifest-path "${CMAKE_CURRENT_SOURCE_DIR}/core/Cargo.toml" --target-dir "${SHREW_CARGO_DIR}")
    set_tests_properties(dashboard-smoke themes platform PROPERTIES TIMEOUT 30
        ENVIRONMENT "QT_QPA_PLATFORM=offscreen;QT_QUICK_BACKEND=software;QT_FORCE_STDERR_LOGGING=1")
    # The Rust crates' licenses must match Cargo.lock. Skipped without Python.
    find_package(Python3 COMPONENTS Interpreter)
    if(Python3_FOUND)
        add_test(NAME third-party-notices COMMAND "${Python3_EXECUTABLE}"
            "${CMAKE_CURRENT_SOURCE_DIR}/packaging/third-party-notices.py" --check)
    endif()
    find_program(DBUS_DAEMON dbus-daemon)
    find_program(BUSCTL busctl)
    if(TARGET Qt6::DBus AND DBUS_DAEMON AND BUSCTL AND NOT WIN32 AND NOT APPLE)
        add_test(NAME tray-exit COMMAND "${CMAKE_CURRENT_SOURCE_DIR}/tests/app/quit.sh" $<TARGET_FILE:shrew>)
        set_tests_properties(tray-exit PROPERTIES TIMEOUT 30
            ENVIRONMENT "QT_QPA_PLATFORM=offscreen;QT_QUICK_BACKEND=software;QT_FORCE_STDERR_LOGGING=1")
    endif()
    find_program(DESKTOP_FILE_VALIDATE desktop-file-validate)
    if(DESKTOP_FILE_VALIDATE)
        add_test(NAME desktop-entry COMMAND "${DESKTOP_FILE_VALIDATE}"
            "${CMAKE_CURRENT_SOURCE_DIR}/data/${SHREW_APP_ID}.desktop")
    endif()
    find_program(APPSTREAMCLI appstreamcli)
    if(APPSTREAMCLI)
        add_test(NAME appstream COMMAND "${APPSTREAMCLI}" validate --strict --no-net
            "${CMAKE_CURRENT_SOURCE_DIR}/data/${SHREW_APP_ID}.metainfo.xml")
    endif()
endif()

set(CPACK_GENERATOR TGZ)
set(CPACK_PACKAGE_NAME shrew)
set(CPACK_SHREW_ARCH "${CMAKE_SYSTEM_PROCESSOR}")   # for the portable archive's name
set(CPACK_PACKAGE_VENDOR thinhammer)
set(CPACK_PACKAGE_CONTACT "thinhammer <jc372@users.noreply.github.com>")
set(CPACK_PACKAGE_DESCRIPTION_SUMMARY "Shrew Linux system monitor")
set(CPACK_PACKAGE_HOMEPAGE_URL "https://github.com/thinhammer/shrew")
set(CPACK_PACKAGING_INSTALL_PREFIX "")
set(CPACK_SET_DESTDIR OFF)
set(CPACK_PROJECT_CONFIG_FILE "${CMAKE_CURRENT_SOURCE_DIR}/packaging/CPackOptions.cmake")
# After installing, upgrading or removing: close a Shrew running from the old files and restart Plasma's shell, so
# the tray shows the new widget. One script (packaging/refresh-session.sh) for every package format.
file(READ packaging/refresh-session.sh SHREW_REFRESH)
file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/shrew.install"
    "${SHREW_REFRESH}\npost_install() { shrew_refresh_sessions; }\npost_upgrade() { shrew_refresh_sessions; }\n"
    "post_remove() { shrew_refresh_sessions; }\n")
file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/package-scripts/postinst"
    "#!/bin/sh\n${SHREW_REFRESH}\n[ \"$1\" = configure ] && shrew_refresh_sessions\nexit 0\n")
file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/package-scripts/postrm"
    "#!/bin/sh\n${SHREW_REFRESH}\n[ \"$1\" = remove ] && shrew_refresh_sessions\nexit 0\n")
# RPM passes the number of Shrew packages left: 0 after removal, 1 or more during an upgrade, where post already ran.
file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/package-scripts/rpm-post" "${SHREW_REFRESH}\nshrew_refresh_sessions\nexit 0\n")
file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/package-scripts/rpm-postun"
    "${SHREW_REFRESH}\n[ \"$1\" = 0 ] && shrew_refresh_sessions\nexit 0\n")
file(CHMOD "${CMAKE_CURRENT_BINARY_DIR}/package-scripts/postinst" "${CMAKE_CURRENT_BINARY_DIR}/package-scripts/postrm"
    FILE_PERMISSIONS OWNER_READ OWNER_WRITE OWNER_EXECUTE GROUP_READ GROUP_EXECUTE WORLD_READ WORLD_EXECUTE)
set(CPACK_DEBIAN_PACKAGE_CONTROL_EXTRA
    "${CMAKE_CURRENT_BINARY_DIR}/package-scripts/postinst;${CMAKE_CURRENT_BINARY_DIR}/package-scripts/postrm")
set(CPACK_RPM_POST_INSTALL_SCRIPT_FILE "${CMAKE_CURRENT_BINARY_DIR}/package-scripts/rpm-post")
set(CPACK_RPM_POST_UNINSTALL_SCRIPT_FILE "${CMAKE_CURRENT_BINARY_DIR}/package-scripts/rpm-postun")
# A plain `cmake --install` does the same at its end. Packaging installs into a staging folder and skips it.
install(CODE "
    if(\"\$ENV{DESTDIR}\" STREQUAL \"\" AND NOT CMAKE_INSTALL_PREFIX MATCHES \"_CPack_Packages\")
        execute_process(COMMAND sh -c \". '${CMAKE_CURRENT_SOURCE_DIR}/packaging/refresh-session.sh' && shrew_refresh_sessions\")
    endif()")
configure_file(packaging/PKGBUILD.in PKGBUILD @ONLY)
include(CPack)
