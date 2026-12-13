cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME} WIN32
  "flutter_window.cpp"
  "main.cpp"
  "utils.cpp"
  "win32_window.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the build version.
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION=\"${FLUTTER_VERSION}\"")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}")

# Disable Windows macros that collide with C++ standard library functions.
target_compile_definitions(${BINARY_NAME} PRIVATE "NOMINMAX")

# Add dependency libraries and include directories. Add any application-specific
# dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter flutter_wrapper_app)
target_link_libraries(${BINARY_NAME} PRIVATE "dwmapi.lib")
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# OffDoc's engine (offdoc_native.cpp): qpdf for PDFs, WIC for pictures, Windows.Media.Ocr for text.
# qpdf comes from vcpkg (x64-windows-static-md, linked into the exe: no extra DLLs). Point
# OFFDOC_VCPKG_INSTALLED (or VCPKG_INSTALLATION_ROOT / VCPKG_ROOT) at it; see windows/README.md.
# Built as its own library so it can use C++ exceptions (qpdf throws) and C++/WinRT.
if(DEFINED ENV{OFFDOC_VCPKG_INSTALLED})
  set(OFFDOC_VCPKG_INSTALLED "$ENV{OFFDOC_VCPKG_INSTALLED}")
elseif(DEFINED ENV{VCPKG_INSTALLATION_ROOT})
  set(OFFDOC_VCPKG_INSTALLED "$ENV{VCPKG_INSTALLATION_ROOT}/installed")
elseif(DEFINED ENV{VCPKG_ROOT})
  set(OFFDOC_VCPKG_INSTALLED "$ENV{VCPKG_ROOT}/installed")
endif()
if(NOT OFFDOC_VCPKG_INSTALLED)
  message(FATAL_ERROR "qpdf not found: set OFFDOC_VCPKG_INSTALLED to a vcpkg 'installed' folder with qpdf:x64-windows-static-md (see windows/README.md)")
endif()
list(APPEND CMAKE_PREFIX_PATH "${OFFDOC_VCPKG_INSTALLED}/x64-windows-static-md")
# Flutter's Profile mode links qpdf's Release build (vcpkg has only Release and Debug).
set(CMAKE_MAP_IMPORTED_CONFIG_PROFILE Release)
# qpdf's static config names zlib by file name (libzs.lib, libzsd.lib in debug): the linker
# finds it in vcpkg's lib folder for the build's configuration.
set(OFFDOC_VCPKG_TRIPLET "${OFFDOC_VCPKG_INSTALLED}/x64-windows-static-md")
find_package(qpdf CONFIG REQUIRED)
if(TARGET qpdf::libqpdf)
  set(OFFDOC_QPDF qpdf::libqpdf)
else()
  set(OFFDOC_QPDF qpdf::libqpdf_static)
endif()

add_library(offdoc_engine STATIC "offdoc_native.cpp")
target_compile_features(offdoc_engine PRIVATE cxx_std_20)
target_compile_options(offdoc_engine PRIVATE /EHsc /W3 /bigobj /permissive- /utf-8)
target_compile_definitions(offdoc_engine PRIVATE NOMINMAX)
target_link_libraries(offdoc_engine PRIVATE flutter flutter_wrapper_app ${OFFDOC_QPDF}
  windowscodecs.lib windowsapp.lib shlwapi.lib propsys.lib shell32.lib ole32.lib)
target_link_directories(offdoc_engine PUBLIC
  "$<IF:$<CONFIG:Debug>,${OFFDOC_VCPKG_TRIPLET}/debug/lib,${OFFDOC_VCPKG_TRIPLET}/lib>")
target_link_libraries(${BINARY_NAME} PRIVATE offdoc_engine)

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)
