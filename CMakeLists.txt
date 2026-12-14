cmake_minimum_required(VERSION 3.20)

# Universal binary for macOS 11+, the same floor as Nextpad++ itself.
# Both must be set before project().
set(CMAKE_OSX_DEPLOYMENT_TARGET "11.0" CACHE STRING "")
set(CMAKE_OSX_ARCHITECTURES "arm64;x86_64" CACHE STRING "")

project(ImgTag VERSION 1.0.0 LANGUAGES CXX OBJCXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_OBJCXX_STANDARD 17)
set(CMAKE_OBJCXX_STANDARD_REQUIRED ON)
if(NOT CMAKE_BUILD_TYPE)
    set(CMAKE_BUILD_TYPE Release CACHE STRING "" FORCE)
endif()

set(IMGTAG_FRAMEWORKS "-framework Cocoa" "-framework ImageIO" "-framework UniformTypeIdentifiers")

# The plugin. The host loads plugins/<Folder>/<Folder>.dylib, so the file
# must be named exactly ImgTag.dylib.
add_library(ImgTag SHARED src/Plugin.mm src/Dialogs.mm src/Images.mm src/core/ImgTagCore.cpp)
# vendor/ holds the host's plugin interface header and the Scintilla headers,
# unmodified.
target_include_directories(ImgTag PRIVATE vendor src)
target_compile_definitions(ImgTag PRIVATE IMGTAG_PORT_VERSION="${PROJECT_VERSION}")
target_compile_options(ImgTag PRIVATE -Wall -Wextra -fvisibility=hidden -fobjc-arc)
target_link_libraries(ImgTag PRIVATE ${IMGTAG_FRAMEWORKS})
set_target_properties(ImgTag PROPERTIES PREFIX "" SUFFIX ".dylib")
# Plugins Admin reads the installed version from the dylib's current_version.
target_link_options(ImgTag PRIVATE "-Wl,-current_version,${PROJECT_VERSION}")

# cmake --install build: copies the plugin and its toolbar icons into
# Nextpad++. Quit the editor first.
set(IMGTAG_INSTALL_DIR "$ENV{HOME}/Library/Application Support/Nextpad++/plugins/ImgTag")
install(TARGETS ImgTag DESTINATION "${IMGTAG_INSTALL_DIR}")
install(FILES toolbar.png toolbar_dark.png DESTINATION "${IMGTAG_INSTALL_DIR}")

# Tests (no host needed): ctest --test-dir build
#  - imgtag-core: tag parsing and editing, paths, markup; a second build runs
#    them under UndefinedBehaviorSanitizer. (AddressSanitizer hangs on the
#    development Mac; for heap overruns run
#    DYLD_INSERT_LIBRARIES=/usr/lib/libgmalloc.dylib build/imgtag-core.)
#  - imgtag-images: sizes, orientation and resizing on images it creates.
enable_testing()
foreach(variant IN ITEMS imgtag-core imgtag-core-ubsan)
    add_executable(${variant} tests/test_core.cpp src/core/ImgTagCore.cpp)
    target_include_directories(${variant} PRIVATE src)
    target_compile_options(${variant} PRIVATE -Wall -Wextra)
    set_target_properties(${variant} PROPERTIES OSX_ARCHITECTURES "${CMAKE_HOST_SYSTEM_PROCESSOR}")
    add_test(NAME ${variant} COMMAND ${variant})
endforeach()
target_compile_options(imgtag-core-ubsan PRIVATE -fsanitize=undefined -fno-sanitize-recover=undefined -g)
target_link_options(imgtag-core-ubsan PRIVATE -fsanitize=undefined)

add_executable(imgtag-images tests/test_images.mm src/Images.mm src/core/ImgTagCore.cpp)
target_include_directories(imgtag-images PRIVATE src)
target_compile_options(imgtag-images PRIVATE -Wall -Wextra -fobjc-arc)
target_link_libraries(imgtag-images PRIVATE ${IMGTAG_FRAMEWORKS} z)
set_target_properties(imgtag-images PROPERTIES OSX_ARCHITECTURES "${CMAKE_HOST_SYSTEM_PROCESSOR}")
add_test(NAME imgtag-images COMMAND imgtag-images "${CMAKE_CURRENT_BINARY_DIR}/test-images")
