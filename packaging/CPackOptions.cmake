# The portable archive holds native programs, so it is per processor: shrew-0.2.0-x86_64.tar.gz.
set(CPACK_PACKAGE_FILE_NAME "shrew-${CPACK_PACKAGE_VERSION}-${CPACK_SHREW_ARCH}")

if(CPACK_GENERATOR STREQUAL "DEB")
    # Without Debian's tools CPack writes a package with no architecture and no Qt dependencies, which installs but
    # can't run: build the .deb on Debian or Ubuntu.
    find_program(SHREW_DPKG_SHLIBDEPS dpkg-shlibdeps)
    if(NOT SHREW_DPKG_SHLIBDEPS)
        message(FATAL_ERROR "Build the .deb on Debian or Ubuntu: it needs dpkg-shlibdeps to list Qt's libraries")
    endif()
    set(CPACK_PACKAGING_INSTALL_PREFIX "/usr")
    set(CPACK_DEBIAN_FILE_NAME DEB-DEFAULT)
    set(CPACK_DEBIAN_PACKAGE_RELEASE 1)
    # Architecture comes from dpkg, now that Shrew is a native program.
    set(CPACK_DEBIAN_PACKAGE_SHLIBDEPS ON)  # the Qt libraries, under whatever names this release uses
    set(CPACK_DEBIAN_PACKAGE_SECTION utils)
    set(CPACK_DEBIAN_PACKAGE_DEPENDS "qml6-module-qtquick-controls, qml6-module-qtquick-layouts, qml6-module-qtquick-shapes, qml6-module-qtquick-templates, qml6-module-qtquick-window, qml6-module-qtqml-workerscript, libqt6svg6, coreutils")
    set(CPACK_DEBIAN_PACKAGE_RECOMMENDS "qt6-wayland, qml6-module-qtquick-dialogs, upower, udisks2, iproute2, iputils-ping, iw")
elseif(CPACK_GENERATOR STREQUAL "RPM")
    set(CPACK_PACKAGING_INSTALL_PREFIX "/usr")
    set(CPACK_RPM_FILE_NAME RPM-DEFAULT)
    set(CPACK_RPM_PACKAGE_LICENSE "MIT AND OFL-1.1 AND Zlib")
    set(CPACK_RPM_PACKAGE_RELOCATABLE OFF)
    set(CPACK_RPM_SPEC_MORE_DEFINE "%define _rpmformat 4\n%define _buildhost shrew")
    set(CPACK_RPM_PACKAGE_REQUIRES "qt6-qtbase >= 6.8, qt6-qtdeclarative >= 6.8, qt6-qtsvg, coreutils")
    set(CPACK_RPM_PACKAGE_RECOMMENDS "qt6-qtwayland, upower, udisks2, iproute, iputils, iw")
endif()
