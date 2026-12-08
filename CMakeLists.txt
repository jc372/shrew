cmake_minimum_required(VERSION 3.20)
project(Shrew VERSION 0.1.2 LANGUAGES NONE)

set(CMAKE_INSTALL_LIBDIR "lib" CACHE PATH "Object code libraries")
include(GNUInstallDirs)
set(SHREW_APP_ID io.github.jc372.shrew)
file(RELATIVE_PATH SHREW_DATA_FROM_BIN "${CMAKE_INSTALL_FULL_BINDIR}" "${CMAKE_INSTALL_FULL_DATADIR}/shrew")
set(SHREW_PYTHON "python3" CACHE STRING "Python command the installed launcher runs")
configure_file(data/shrew.in shrew @ONLY)
configure_file(src/version.py.in version.py @ONLY)

install(PROGRAMS "${CMAKE_CURRENT_BINARY_DIR}/shrew" DESTINATION "${CMAKE_INSTALL_BINDIR}")
install(FILES src/shrew.py "${CMAKE_CURRENT_BINARY_DIR}/version.py" DESTINATION "${CMAKE_INSTALL_DATADIR}/shrew")
install(DIRECTORY src/ui src/code DESTINATION "${CMAKE_INSTALL_DATADIR}/shrew"
    FILES_MATCHING PATTERN "*.py" PATTERN "*.qml" PATTERN "*.js"
    PATTERN "__pycache__" EXCLUDE)
install(DIRECTORY src/fonts DESTINATION "${CMAKE_INSTALL_DATADIR}/shrew")
install(FILES "data/${SHREW_APP_ID}.desktop" DESTINATION "${CMAKE_INSTALL_DATADIR}/applications")
install(FILES "data/${SHREW_APP_ID}.metainfo.xml" DESTINATION "${CMAKE_INSTALL_DATADIR}/metainfo")
install(FILES "data/${SHREW_APP_ID}.svg"
    DESTINATION "${CMAKE_INSTALL_DATADIR}/icons/hicolor/scalable/apps")
install(FILES "data/${SHREW_APP_ID}.svg" DESTINATION "${CMAKE_INSTALL_DATADIR}/shrew")
install(FILES LICENSE DESTINATION "${CMAKE_INSTALL_DATADIR}/licenses/shrew")

option(SHREW_WITH_PLASMA "Bundle the Plasma 6 tray widget with Shrew" ON)
if(SHREW_WITH_PLASMA)
    configure_file(plasma/metadata.json.in plasma/metadata.json @ONLY)
    set(SHREW_PLASMOID_DIR "${CMAKE_INSTALL_DATADIR}/plasma/plasmoids/${SHREW_APP_ID}")
    install(FILES "${CMAKE_CURRENT_BINARY_DIR}/plasma/metadata.json" DESTINATION "${SHREW_PLASMOID_DIR}")
    install(DIRECTORY plasma/contents DESTINATION "${SHREW_PLASMOID_DIR}")
    install(FILES src/ui/ShrewIcon.qml DESTINATION "${SHREW_PLASMOID_DIR}/contents/ui")
endif()

include(CTest)
if(BUILD_TESTING)
    find_package(Python3 3.11 REQUIRED COMPONENTS Interpreter)
    add_test(NAME dashboard-smoke COMMAND "${Python3_EXECUTABLE}"
        "${CMAKE_CURRENT_SOURCE_DIR}/tests/smoke.py")
    add_test(NAME themes COMMAND "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_SOURCE_DIR}/tests/themes.py")
    add_test(NAME history COMMAND "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_SOURCE_DIR}/tests/history.py")
    add_test(NAME collectors COMMAND "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_SOURCE_DIR}/tests/collectors.py"
        "${CMAKE_CURRENT_BINARY_DIR}/shrew")
    set_tests_properties(dashboard-smoke themes PROPERTIES TIMEOUT 30
        ENVIRONMENT "QT_QPA_PLATFORM=offscreen;QT_QUICK_BACKEND=software;QT_FORCE_STDERR_LOGGING=1")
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
set(CPACK_PACKAGE_VENDOR jc372)
set(CPACK_PACKAGE_CONTACT "jc372 <jc372@users.noreply.github.com>")
set(CPACK_PACKAGE_DESCRIPTION_SUMMARY "Shrew Linux system monitor")
set(CPACK_PACKAGE_HOMEPAGE_URL "https://github.com/jc372/shrew")
set(CPACK_PACKAGING_INSTALL_PREFIX "")
set(CPACK_SET_DESTDIR OFF)
set(CPACK_PROJECT_CONFIG_FILE "${CMAKE_CURRENT_SOURCE_DIR}/packaging/CPackOptions.cmake")
configure_file(packaging/PKGBUILD.in PKGBUILD @ONLY)
include(CPack)
