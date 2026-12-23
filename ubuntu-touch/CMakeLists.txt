cmake_minimum_required(VERSION 3.10)
project(youvegotmail VERSION 1.0.0 LANGUAGES CXX)
set(APP_VERSION ${PROJECT_VERSION})
# CI only: a build that can be driven by tests/driver.cpp and trusts the test server's own root certificate.
option(MAIL_TEST_DRIVER "Build in the on-screen test" OFF)
set(CMAKE_CXX_STANDARD 14)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)
set(CMAKE_INCLUDE_CURRENT_DIR ON)
# Debug symbols are two thirds of the program and no use on a phone.
set(CMAKE_EXE_LINKER_FLAGS_RELEASE "${CMAKE_EXE_LINKER_FLAGS_RELEASE} -s")

find_package(Qt5 REQUIRED COMPONENTS Core Gui Qml Quick Svg)

# ---- the Rust core (core/) as a static library -------------------------------------------------
# Clickable builds arm64/armhf in an x86-64 container with a cross g++ (aarch64-linux-gnu-g++), NOT an emulated arm
# userland, so cargo must cross-compile for the same target the C++ is built for. The Rust target is installed by
# image_setup in clickable.yaml. amd64 builds with the native toolchain and passes no --target.
# Release profile: size-optimised, LTO.
find_program(CARGO cargo HINTS "$ENV{HOME}/.cargo/bin" "$ENV{CARGO_HOME}/bin" REQUIRED)
set(CORE_DIR ${CMAKE_CURRENT_SOURCE_DIR}/core)
file(GLOB CORE_SOURCES ${CORE_DIR}/src/*.rs)
set(CORE_TARGET_DIR ${CMAKE_CURRENT_BINARY_DIR}/cargo)
set(CARGO_CROSS_ARGS "")
if(MAIL_TEST_DRIVER)
  set(CARGO_FEATURES --features test-root)
endif()
set(CARGO_CROSS_ENV "")
set(CORE_LIB_SUBDIR release)
if(CMAKE_CXX_COMPILER MATCHES "aarch64-linux-gnu")
  set(RUST_TARGET aarch64-unknown-linux-gnu)
  set(RUST_TARGET_ENV AARCH64_UNKNOWN_LINUX_GNU)
  set(RUST_CC aarch64-linux-gnu-gcc)
elseif(CMAKE_CXX_COMPILER MATCHES "arm-linux-gnueabihf")
  set(RUST_TARGET armv7-unknown-linux-gnueabihf)
  set(RUST_TARGET_ENV ARMV7_UNKNOWN_LINUX_GNUEABIHF)
  set(RUST_CC arm-linux-gnueabihf-gcc)
endif()
if(RUST_TARGET)
  string(TOLOWER "${RUST_TARGET_ENV}" RUST_TARGET_ENV_LC)
  set(CARGO_CROSS_ARGS --target ${RUST_TARGET})
  set(CARGO_CROSS_ENV CARGO_TARGET_${RUST_TARGET_ENV}_LINKER=${RUST_CC} CC_${RUST_TARGET_ENV_LC}=${RUST_CC})
  set(CORE_LIB_SUBDIR ${RUST_TARGET}/release)
endif()
set(CORE_LIB ${CORE_TARGET_DIR}/${CORE_LIB_SUBDIR}/libmailcore.a)
add_custom_command(
    OUTPUT ${CORE_LIB}
    COMMAND ${CMAKE_COMMAND} -E env CARGO_TARGET_DIR=${CORE_TARGET_DIR} CARGO_HOME=${CMAKE_CURRENT_BINARY_DIR}/cargo-home ${CARGO_CROSS_ENV}
            ${CARGO} build --release --locked ${CARGO_FEATURES} ${CARGO_CROSS_ARGS}
            --manifest-path ${CORE_DIR}/Cargo.toml
    DEPENDS ${CORE_DIR}/Cargo.toml ${CORE_DIR}/Cargo.lock ${CORE_SOURCES}
    COMMENT "cargo build (mailcore) ${RUST_TARGET}" VERBATIM)
add_custom_target(mailcore_build DEPENDS ${CORE_LIB})
add_library(mailcore STATIC IMPORTED GLOBAL)
set_target_properties(mailcore PROPERTIES IMPORTED_LOCATION ${CORE_LIB})
add_dependencies(mailcore mailcore_build)

# ---- the Qt shell -------------------------------------------------------------------------------
qt5_add_resources(QML_RES qml.qrc)
set(SHELL_SOURCES cpp/main.cpp cpp/mailbackend.cpp cpp/mailbackend.h)
if(MAIL_TEST_DRIVER)
  find_package(Qt5 REQUIRED COMPONENTS Test)
  list(APPEND SHELL_SOURCES tests/driver.cpp)
endif()
add_executable(youvegotmail ${SHELL_SOURCES} ${QML_RES})
target_compile_definitions(youvegotmail PRIVATE APP_VERSION="${APP_VERSION}")
# SQLite goes in with the app where the build image has it as an archive, so the phone's own version doesn't matter.
find_library(SQLITE_ARCHIVE NAMES libsqlite3.a)
if(SQLITE_ARCHIVE)
  set(SQLITE ${SQLITE_ARCHIVE})
else()
  set(SQLITE sqlite3)
endif()
target_link_libraries(youvegotmail PRIVATE Qt5::Core Qt5::Gui Qt5::Qml Qt5::Quick Qt5::Svg mailcore ${SQLITE} pthread dl m)
if(MAIL_TEST_DRIVER)
  target_compile_definitions(youvegotmail PRIVATE MAIL_TEST_DRIVER)
  target_link_libraries(youvegotmail PRIVATE Qt5::Test)
endif()

# ---- click payload --------------------------------------------------------------------------------
# clickable passes -DCMAKE_INSTALL_PREFIX=<click root>; everything is installed at its top level.
execute_process(COMMAND dpkg-architecture -qDEB_HOST_ARCH OUTPUT_VARIABLE CLICK_ARCH OUTPUT_STRIP_TRAILING_WHITESPACE ERROR_QUIET)
if(NOT CLICK_ARCH)
    set(CLICK_ARCH arm64)
endif()
# Clickable says which Ubuntu Touch this is for; both values come from it (clickable.yaml, or CLICKABLE_FRAMEWORK).
set(CLICK_FRAMEWORK $ENV{CLICK_FRAMEWORK})
set(APPARMOR_POLICY $ENV{APPARMOR_POLICY})
if(NOT CLICK_FRAMEWORK)
    set(CLICK_FRAMEWORK ubuntu-sdk-20.04)
endif()
if(NOT APPARMOR_POLICY)
    set(APPARMOR_POLICY 20.04)
endif()
configure_file(youvegotmail.apparmor.in ${CMAKE_CURRENT_BINARY_DIR}/youvegotmail.apparmor @ONLY)
configure_file(manifest.json.in ${CMAKE_CURRENT_BINARY_DIR}/manifest.json @ONLY)
install(TARGETS youvegotmail RUNTIME DESTINATION ${CMAKE_INSTALL_PREFIX})
install(FILES ${CMAKE_CURRENT_BINARY_DIR}/manifest.json ${CMAKE_CURRENT_BINARY_DIR}/youvegotmail.apparmor youvegotmail.desktop DESTINATION ${CMAKE_INSTALL_PREFIX})
install(FILES assets/logo.png DESTINATION ${CMAKE_INSTALL_PREFIX}/assets)
