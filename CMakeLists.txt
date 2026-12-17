cmake_minimum_required(VERSION 3.21)
project(rencal-qt LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)
set(CMAKE_AUTORCC ON)
if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE Release)
endif()

find_package(Qt6 REQUIRED COMPONENTS Core Gui Network Qml Quick QuickControls2 DBus Test)

# Build the self-contained Rust caldir-core staticlib bridge into a single native binary.
set(RUST_BRIDGE_DIR "${CMAKE_SOURCE_DIR}/rust-bridge")
set(RUST_BRIDGE_LIB "${RUST_BRIDGE_DIR}/target/release/librencal_qt_bridge.a")

add_custom_command(
  OUTPUT "${RUST_BRIDGE_LIB}"
  COMMAND cargo build --release --manifest-path "${RUST_BRIDGE_DIR}/Cargo.toml"
  WORKING_DIRECTORY "${RUST_BRIDGE_DIR}"
  DEPENDS
    "${RUST_BRIDGE_DIR}/Cargo.toml"
    "${RUST_BRIDGE_DIR}/src/lib.rs"
    "${RUST_BRIDGE_DIR}/src/cache.rs"
  COMMENT "Building Rust caldir-core bridge staticlib"
)
add_custom_target(rencal_rust_bridge DEPENDS "${RUST_BRIDGE_LIB}")

# Everything but main.cpp, shared by the app and the tests.
file(GLOB rencal-qt_sources CONFIGURE_DEPENDS src/*.cpp src/*.h)
list(REMOVE_ITEM rencal-qt_sources ${CMAKE_SOURCE_DIR}/src/main.cpp)
add_library(rencal-qt_core STATIC ${rencal-qt_sources})
add_dependencies(rencal-qt_core rencal_rust_bridge)
target_include_directories(rencal-qt_core PUBLIC src "${RUST_BRIDGE_DIR}/include")
target_link_libraries(rencal-qt_core PUBLIC
  Qt6::Core Qt6::Gui Qt6::Network Qt6::Qml Qt6::Quick Qt6::QuickControls2 Qt6::DBus
  "${RUST_BRIDGE_LIB}"
  pthread dl m)
target_compile_options(rencal-qt_core PUBLIC -Wall -Wextra)

add_executable(rencal-qt src/main.cpp src/resources.qrc)
target_link_libraries(rencal-qt PRIVATE rencal-qt_core)

enable_testing()
add_executable(rencal-qt_tests tests/rencal-qt_tests.cpp src/resources.qrc)
target_link_libraries(rencal-qt_tests PRIVATE rencal-qt_core Qt6::Test)
add_test(NAME rencal-qt_tests COMMAND rencal-qt_tests)
set_tests_properties(rencal-qt_tests PROPERTIES ENVIRONMENT QT_QPA_PLATFORM=offscreen)

include(GNUInstallDirs)
install(TARGETS rencal-qt RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR})
install(FILES share/rencal-qt.desktop DESTINATION ${CMAKE_INSTALL_DATADIR}/applications)
install(FILES share/rencal-qt.svg DESTINATION ${CMAKE_INSTALL_DATADIR}/icons/hicolor/scalable/apps)
install(FILES LICENSE DESTINATION ${CMAKE_INSTALL_DATADIR}/licenses/rencal-qt)
