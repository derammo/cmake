include_guard()

if(MSVC)
    # for MSVC allow compiler extensions, which are often needed for Windows compatibility
    set(CMAKE_CXX_STANDARD 17)
    set(CMAKE_CXX_STANDARD_REQUIRED ON)
    set(CMAKE_CXX_EXTENSIONS ON) 

    # export all public symbols from dll, since we don't maintain export lists
    set(CMAKE_WINDOWS_EXPORT_ALL_SYMBOLS ON)
else()
    # require C++ 17 and disable compiler extensions, which may cause issues with packaging and cross-platform support
    set(CMAKE_CXX_STANDARD 17)
    set(CMAKE_CXX_STANDARD_REQUIRED ON)
    set(CMAKE_CXX_EXTENSIONS OFF)
endif()

# every build tree gets a compile database (compile_commands.json) naming the
# exact command of each translation unit, for editors and for clang-tidy; the
# Visual Studio and Xcode generators write none
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)

# modules may be loaded from here
set(CMAKE_MODULE_PATH ${CMAKE_MODULE_PATH};${CMAKE_SOURCE_DIR}/cmake)
message(STATUS "module path is: ${CMAKE_MODULE_PATH}")

# our path preferences by platform
include("derammo_paths")

if(MSVC)
    # REVISIT: no support for rerunning cmake from build directory, since
    # automatic regeneration is not tested on this platform
    set(CMAKE_SUPPRESS_REGENERATION true)
endif()

# enable ctest integration; every test provider (gtest, npm, maven, ...)
# registers its tests here with a LABELS property naming the provider, so the
# generated `test` target runs all of them and `ctest -L <provider>` runs one
enable_testing()

# every provider also writes JUnit XML for each test it registers into this
# directory, and ctest writes the summary of the whole run there; main.make
# passes the same path to ctest
set(DERAMMO_JUNIT_DIR "${CMAKE_BINARY_DIR}/junit")
file(MAKE_DIRECTORY "${DERAMMO_JUNIT_DIR}")
set(CMAKE_CTEST_ARGUMENTS --output-on-failure --output-junit "${DERAMMO_JUNIT_DIR}/ctest.xml")

# helper for providers whose runners honor the NO_COLOR convention: plain
# output for the captured log, the JUnit XML path for this test, and what a
# test needs to load binaries its own tree built: the tree's build type as
# DERAMMO_BUILD_TYPE, which is how code that is not cmake code learns it, and
# DERAMMO_UNSAFE_SEARCH_FOR_BINARIES, which permits code that loads a native
# binary to search the enclosing folders for build output of that build type
function(derammo_test_output DERAMMO_TEST_NAME)
	set_property(TEST ${DERAMMO_TEST_NAME} APPEND PROPERTY ENVIRONMENT
		"NO_COLOR=1"
		"DERAMMO_JUNIT_FILE=${DERAMMO_JUNIT_DIR}/${DERAMMO_TEST_NAME}.xml"
		"DERAMMO_BUILD_TYPE=${CMAKE_BUILD_TYPE}"
		"DERAMMO_UNSAFE_SEARCH_FOR_BINARIES=1"
	)
endfunction()

# standard defines
add_compile_definitions(
  $<$<NOT:$<CONFIG:Debug>>:NDEBUG>
)

# packaging defaults
set(CPACK_GENERATOR "DEB")
set(CPACK_PROJECT_NAME ${PROJECT_NAME})
set(CPACK_PROJECT_VERSION ${PROJECT_VERSION})
SET(CPACK_OUTPUT_FILE_PREFIX packages)

# source globs for different project types
include("derammo_sources")

# utilities
include("derammo_utilities")

# strict compilation, formatting and file length checks for C and C++ targets
include("derammo_lint")

# the `format` target over every registered formatter; after the providers
# that register from a deferred finalize, so that its own finalize runs last
include("derammo_format")

# helper to add standard sets of sources, which may be from scanning or manual
function(derammo_add_sources DERAMMO_TARGET)
    # add sources to target
    target_sources(${DERAMMO_TARGET} PUBLIC ${DERAMMO_PUBLIC_SOURCES})
    target_sources(${DERAMMO_TARGET} INTERFACE ${DERAMMO_INTERFACE_SOURCES})
    target_sources(${DERAMMO_TARGET} PRIVATE ${DERAMMO_PRIVATE_SOURCES})
endfunction()

# automatically set up a library using all sources found instead of using sources.cmake frozen list
macro(derammo_add_library_auto DERAMMO_TARGET DERAMMO_LIBRARY_TYPE)
    add_library(${DERAMMO_TARGET} ${DERAMMO_LIBRARY_TYPE})
  
    # include paths for a library
    target_include_directories(${DERAMMO_TARGET} PUBLIC include)
    target_include_directories(${DERAMMO_TARGET} PRIVATE src)
    
    # automatically add all sources
    derammo_scan_library_sources(${DERAMMO_TARGET} ${DERAMMO_LIBRARY_TYPE})
    derammo_add_sources(${DERAMMO_TARGET})

    # strict flags and code quality tests
    derammo_lint_target(${DERAMMO_TARGET})
endmacro()