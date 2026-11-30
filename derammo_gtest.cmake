# to be included before cmake/derammo_main.cmake, if Google test is used
include_guard()

# download and import, without submodule
include(FetchContent)
FetchContent_Declare(
    googletest
    GIT_REPOSITORY https://github.com/google/googletest.git
    GIT_TAG        v1.14.0
)
if(WIN32)
    set(gtest_force_shared_crt ON CACHE BOOL "for googletest on Windows")
endif()
FetchContent_MakeAvailable(googletest)
include(GoogleTest)

# helper to glob all the test sources in gtest directories
function(derammo_scan_gtest_sources DERAMMO_TARGET DERAMMO_LIBRARY_TYPE)
    file(GLOB_RECURSE DERAMMO_GTEST_SOURCES
        LIST_DIRECTORIES false
        RELATIVE ${CMAKE_CURRENT_SOURCE_DIR}
        CONFIGURE_DEPENDS
        ${CMAKE_CURRENT_SOURCE_DIR}/gtest/*.h
        ${CMAKE_CURRENT_SOURCE_DIR}/gtest/*.hh
        ${CMAKE_CURRENT_SOURCE_DIR}/gtest/*.hpp
        ${CMAKE_CURRENT_SOURCE_DIR}/gtest/*.c
        ${CMAKE_CURRENT_SOURCE_DIR}/gtest/*.cc
        ${CMAKE_CURRENT_SOURCE_DIR}/gtest/*.cpp
        ${CMAKE_CURRENT_SOURCE_DIR}/gtest/*.cxx
    )
    message(STATUS "${DERAMMO_TARGET} gtest sources: ${DERAMMO_GTEST_SOURCES}")
    set(DERAMMO_GTEST_SOURCES ${DERAMMO_GTEST_SOURCES} PARENT_SCOPE)
endfunction()

# helper to add a default gtest binary
function(derammo_add_gtest_target DERAMMO_TARGET)
    set(DERAMMO_GTEST_TARGET ${DERAMMO_TARGET}_gtest)
    set(DERAMMO_GTEST_TARGET ${DERAMMO_GTEST_TARGET} PARENT_SCOPE)
    
    # create testing target, linking against the library and gtest glue
    add_executable(${DERAMMO_GTEST_TARGET})
    target_sources(${DERAMMO_GTEST_TARGET} PUBLIC ${DERAMMO_INTERFACE_SOURCES})
    target_sources(${DERAMMO_GTEST_TARGET} PRIVATE ${DERAMMO_GTEST_SOURCES})
    target_link_libraries(${DERAMMO_GTEST_TARGET} ${DERAMMO_TARGET} gtest_main)
    file(MAKE_DIRECTORY ${DERAMMO_RUNTIME_DIR})
    # XML_OUTPUT_DIR writes one JUnit file per test case, named like the ctest
    # entry; RUN_SERIAL because test cases may share state outside the
    # process, so each runs with no other test beside it
    gtest_discover_tests(${DERAMMO_GTEST_TARGET}
        WORKING_DIRECTORY ${DERAMMO_RUNTIME_DIR}
        TEST_PREFIX ${DERAMMO_TARGET}_
        EXTRA_ARGS --gtest_color=no
        XML_OUTPUT_DIR ${DERAMMO_JUNIT_DIR}
        PROPERTIES LABELS gtest RUN_SERIAL TRUE)

    # using up to C++20 for testing
    target_compile_features(${DERAMMO_GTEST_TARGET} PRIVATE cxx_std_20)

    # test code is compiled as strictly as production code and gets the same
    # code quality tests, except the size rule; its relaxed clang-tidy config
    # lives next to it, inheriting the project's, is written only while the
    # project's .clang-tidy switches clang-tidy on, and once written is the
    # project's to edit
    derammo_lint_target(${DERAMMO_GTEST_TARGET})
    set_property(GLOBAL APPEND PROPERTY DERAMMO_LINT_GTEST_TARGETS ${DERAMMO_GTEST_TARGET})
    if(EXISTS "${CMAKE_SOURCE_DIR}/.clang-tidy"
        AND IS_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/gtest"
        AND NOT EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/gtest/.clang-tidy")
        configure_file("${CMAKE_CURRENT_FUNCTION_LIST_DIR}/setup_templates/gtest_clang-tidy.init"
            "${CMAKE_CURRENT_SOURCE_DIR}/gtest/.clang-tidy" COPYONLY)
    endif()
endfunction()

# helper for projects that just want to add all gtest sources, regardless of whether they use fixed sources for production code
function(derammo_add_gtest_auto DERAMMO_TARGET DERAMMO_LIBRARY_TYPE)
    derammo_scan_gtest_sources(${DERAMMO_TARGET} ${DERAMMO_LIBRARY_TYPE})
    # create gtest target if any testing sources are found
    if (NOT "${DERAMMO_GTEST_SOURCES}" STREQUAL "")
        derammo_add_gtest_target(${DERAMMO_TARGET})
    endif()
endfunction()