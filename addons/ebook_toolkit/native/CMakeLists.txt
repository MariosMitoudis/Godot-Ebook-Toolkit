# Builds the PDF part of the plugin. See README.md in the plugin folder.
cmake_minimum_required(VERSION 3.20)
set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded" CACHE STRING "") # No C++ runtime to install.
project(ebook_pdf CXX)

set(GODOT_CPP_DIR "" CACHE PATH "Folder with godot-cpp (tag godot-4.5-stable)")
set(PDFium_DIR "" CACHE PATH "Folder with an unpacked pdfium-binaries release")
set(GODOTCPP_TARGET "template_release" CACHE STRING "")
set(GODOTCPP_BUILD_PROFILE "${CMAKE_CURRENT_SOURCE_DIR}/build_profile.json" CACHE PATH "")

add_subdirectory("${GODOT_CPP_DIR}" godot-cpp)
find_package(PDFium REQUIRED)

add_library(ebook_pdf SHARED ebook_pdf.cpp)
target_link_libraries(ebook_pdf PRIVATE godot-cpp pdfium)
target_compile_features(ebook_pdf PRIVATE cxx_std_17)
