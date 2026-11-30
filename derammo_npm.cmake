include_guard()

include("${CMAKE_CURRENT_LIST_DIR}/derammo_npm_tarballs.cmake")

# template expansion script, run directly by node without compilation
set(DERAMMO_NPM_GENERATOR "${CMAKE_SOURCE_DIR}/cmake/scripts/generate_npm_package_json.ts")

# `npm install` with the lines that only say nothing happened filtered out
set(DERAMMO_NPM_INSTALL ${CMAKE_COMMAND} -P "${CMAKE_SOURCE_DIR}/cmake/scripts/npm_install.cmake")

# every package build target runs its steps through this script; with QUICK
# set in the environment at build time (`QUICK=1 make`) it skips all of them
# when the package's tsc build info shows no input newer than the last
# completed build, tarball dependencies included, and without QUICK it runs
# them unconditionally; either way a completed build is recorded in a stamp
# in the build tree, so a full build keeps the quick state fresh; an input
# the records cannot show makes a QUICK skip wrong, so quick builds are for
# fast iteration, with a full build whenever something undetected may have
# changed, and never for release or CI builds
set(DERAMMO_NPM_QUICK_BUILD "${CMAKE_SOURCE_DIR}/cmake/scripts/npm_quick_build.ts")

# internal: set DERAMMO_TARGET_PREFIX in the caller's scope to the given
# source directory's path relative to the source root, with slashes replaced
# by underscores so it is usable as a target name prefix; the source root
# itself gets the prefix "root"
function(derammo_calculate_target_prefix DERAMMO_TARGET_SOURCE_DIR)
	file(RELATIVE_PATH DERAMMO_RELATIVE_SOURCE_DIR "${CMAKE_SOURCE_DIR}" "${DERAMMO_TARGET_SOURCE_DIR}")
	if(DERAMMO_RELATIVE_SOURCE_DIR STREQUAL "")
		set(DERAMMO_TARGET_PREFIX "root")
	else()
		string(REPLACE "/" "_" DERAMMO_TARGET_PREFIX "${DERAMMO_RELATIVE_SOURCE_DIR}")
	endif()
	set(DERAMMO_TARGET_PREFIX "${DERAMMO_TARGET_PREFIX}" PARENT_SCOPE)
endfunction()

# internal: derammo_calculate_target_prefix for the current source directory,
# returned as DERAMMO_CURRENT_TARGET_PREFIX
function(derammo_calculate_current_target_prefix)
	derammo_calculate_target_prefix("${CMAKE_CURRENT_SOURCE_DIR}")
	set(DERAMMO_CURRENT_TARGET_PREFIX "${DERAMMO_TARGET_PREFIX}" PARENT_SCOPE)
endfunction()

# internal: expand _package_template.json into package.json in the current source
# directory; DERAMMO_NPM_WORKSPACES_JSON is a JSON array of workspace folders when
# generating for a workspace root, or empty
function(derammo_npm_generate DERAMMO_NPM_WORKSPACES_JSON)
	# template search path: package local templates, then workspace root templates,
	# then standard templates from this submodule; missing folders are ignored by
	# the generator
	set(DERAMMO_NPM_TEMPLATE_DIRS "${CMAKE_CURRENT_SOURCE_DIR}/templates")
	if(DEFINED DERAMMO_NPM_WORKSPACE_ROOT)
		list(APPEND DERAMMO_NPM_TEMPLATE_DIRS "${DERAMMO_NPM_WORKSPACE_ROOT}/templates")
	endif()
	list(APPEND DERAMMO_NPM_TEMPLATE_DIRS "${CMAKE_SOURCE_DIR}/cmake/npm_package_templates")
	list(REMOVE_DUPLICATES DERAMMO_NPM_TEMPLATE_DIRS)
	string(JOIN ":" DERAMMO_NPM_TEMPLATE_PATH ${DERAMMO_NPM_TEMPLATE_DIRS})

	# rerun cmake when any input that may have contributed changes: the local
	# template and the generator that expands it
	set_property(DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}" APPEND PROPERTY
		CMAKE_CONFIGURE_DEPENDS
			"${CMAKE_CURRENT_SOURCE_DIR}/_package_template.json"
			"${DERAMMO_NPM_GENERATOR}")

	# the generated file is a dependency on itself: generation runs at configure
	# time, so nothing else can notice that package.json is missing, and it stays
	# missing until some unrelated input happens to trigger a reconfigure
	set_property(DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}" APPEND PROPERTY
		CMAKE_CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/package.json")

	# CONFIGURE_DEPENDS reruns the glob at build time, so adding a template to a
	# search path directory triggers a reconfigure, not just editing an existing one
	foreach(DERAMMO_NPM_TEMPLATE_DIR ${DERAMMO_NPM_TEMPLATE_DIRS})
		file(GLOB DERAMMO_NPM_TEMPLATES CONFIGURE_DEPENDS "${DERAMMO_NPM_TEMPLATE_DIR}/_package_template*.json")
		set_property(DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}" APPEND PROPERTY
			CMAKE_CONFIGURE_DEPENDS ${DERAMMO_NPM_TEMPLATES})
	endforeach()

	execute_process(
		COMMAND ${CMAKE_COMMAND} -E env
			"DERAMMO_NPM_PACKAGE_TEMPLATE_PATH=${DERAMMO_NPM_TEMPLATE_PATH}"
			"DERAMMO_NPM_WORKSPACES=${DERAMMO_NPM_WORKSPACES_JSON}"
			node "${DERAMMO_NPM_GENERATOR}"
		WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}"
		COMMAND_ERROR_IS_FATAL ANY
	)

	# on demand regeneration with the same search path cmake computed, so that a
	# single package can be refreshed without reconfiguring the whole tree; not in
	# ALL, since configure already generates on every run
	derammo_calculate_current_target_prefix()
	add_custom_target(${DERAMMO_CURRENT_TARGET_PREFIX}_package_json
		COMMAND ${CMAKE_COMMAND} -E env
			"DERAMMO_NPM_PACKAGE_TEMPLATE_PATH=${DERAMMO_NPM_TEMPLATE_PATH}"
			"DERAMMO_NPM_WORKSPACES=${DERAMMO_NPM_WORKSPACES_JSON}"
			node "${DERAMMO_NPM_GENERATOR}"
		WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}"
		COMMENT "updating package.json in '${CMAKE_CURRENT_SOURCE_DIR}'"
		VERBATIM
	)
endfunction()

# internal: compute the ctest labels for the package in DERAMMO_NPM_PACKAGE_DIR:
# "npm" for the provider, plus the name of each known test framework found in
# the generated package.json's devDependencies
function(derammo_npm_test_labels DERAMMO_NPM_PACKAGE_DIR DERAMMO_NPM_LABELS_OUT)
	set(DERAMMO_NPM_LABELS npm)
	file(READ "${DERAMMO_NPM_PACKAGE_DIR}/package.json" DERAMMO_NPM_PACKAGE_JSON)
	foreach(DERAMMO_NPM_FRAMEWORK vitest jest mocha)
		string(JSON DERAMMO_NPM_FRAMEWORK_VERSION ERROR_VARIABLE DERAMMO_NPM_JSON_ERROR
			GET "${DERAMMO_NPM_PACKAGE_JSON}" devDependencies ${DERAMMO_NPM_FRAMEWORK})
		if(NOT DERAMMO_NPM_JSON_ERROR)
			list(APPEND DERAMMO_NPM_LABELS ${DERAMMO_NPM_FRAMEWORK})
		endif()
	endforeach()
	set(${DERAMMO_NPM_LABELS_OUT} "${DERAMMO_NPM_LABELS}" PARENT_SCOPE)
endfunction()

# internal: label the registered ctest entry DERAMMO_NPM_TEST for the package
# in DERAMMO_NPM_PACKAGE_DIR and configure its output: no color, and JUnit XML
# in DERAMMO_JUNIT_DIR via whatever mechanism the package's test framework
# offers; vitest reads DERAMMO_JUNIT_FILE in the generated vitest.config.ts,
# jest-junit reads its own variable, and a package without any known framework
# is assumed to use `node --test`, which takes reporters from NODE_OPTIONS;
# a package's tests may share state with those of another package and use
# every processor themselves, so the entry runs with no other test beside it
function(derammo_npm_test_properties DERAMMO_NPM_TEST DERAMMO_NPM_PACKAGE_DIR)
	derammo_npm_test_labels("${DERAMMO_NPM_PACKAGE_DIR}" DERAMMO_NPM_LABELS)
	set_tests_properties(${DERAMMO_NPM_TEST} PROPERTIES LABELS "${DERAMMO_NPM_LABELS}" RUN_SERIAL TRUE)
	derammo_test_output(${DERAMMO_NPM_TEST})

	set(DERAMMO_NPM_JUNIT_FILE "${DERAMMO_JUNIT_DIR}/${DERAMMO_NPM_TEST}.xml")
	if("jest" IN_LIST DERAMMO_NPM_LABELS)
		set_property(TEST ${DERAMMO_NPM_TEST} APPEND PROPERTY ENVIRONMENT
			"JEST_JUNIT_OUTPUT_FILE=${DERAMMO_NPM_JUNIT_FILE}")
	endif()
	list(LENGTH DERAMMO_NPM_LABELS DERAMMO_NPM_LABEL_COUNT)
	if(DERAMMO_NPM_LABEL_COUNT EQUAL 1)
		set_property(TEST ${DERAMMO_NPM_TEST} APPEND PROPERTY ENVIRONMENT
			"NODE_OPTIONS=--test-reporter=spec --test-reporter-destination=stdout --test-reporter=junit --test-reporter-destination=${DERAMMO_NPM_JUNIT_FILE}")
	endif()
endfunction()

# internal: register one ctest entry DERAMMO_NPM_TEST that runs the npm script
# DERAMMO_NPM_SCRIPT of the package in DERAMMO_NPM_PACKAGE_DIR;
# DERAMMO_NPM_RUN_DIR and DERAMMO_NPM_WORKSPACE as for
# derammo_npm_format_target; further arguments are passed to npm after the
# script name
function(derammo_npm_add_test DERAMMO_NPM_TEST DERAMMO_NPM_SCRIPT DERAMMO_NPM_PACKAGE_DIR DERAMMO_NPM_RUN_DIR DERAMMO_NPM_WORKSPACE)
	if(DERAMMO_NPM_WORKSPACE STREQUAL "")
		set(DERAMMO_NPM_WORKSPACE_ARGS "")
	else()
		set(DERAMMO_NPM_WORKSPACE_ARGS --workspace "${DERAMMO_NPM_WORKSPACE}")
	endif()
	add_test(NAME ${DERAMMO_NPM_TEST}
		COMMAND npm run ${DERAMMO_NPM_SCRIPT} ${DERAMMO_NPM_WORKSPACE_ARGS} ${ARGN} --silent
		WORKING_DIRECTORY "${DERAMMO_NPM_RUN_DIR}"
	)
	derammo_npm_test_properties(${DERAMMO_NPM_TEST} "${DERAMMO_NPM_PACKAGE_DIR}")
endfunction()

# internal: register the test group DERAMMO_NPM_GROUP of the package in
# DERAMMO_NPM_PACKAGE_DIR as the ctest entry <main-test>_<group>, running the
# package's `test-<group>` script, labelled like the main test plus
# group_<group>; a group restricted to build types is disabled in a tree of
# any other build type, where ctest lists it as not run
function(derammo_npm_add_group_test DERAMMO_NPM_MAIN_TEST DERAMMO_NPM_GROUP DERAMMO_NPM_PACKAGE_DIR DERAMMO_NPM_RUN_DIR DERAMMO_NPM_WORKSPACE)
	set(DERAMMO_NPM_GROUP_TEST "${DERAMMO_NPM_MAIN_TEST}_${DERAMMO_NPM_GROUP}")
	derammo_npm_add_test(${DERAMMO_NPM_GROUP_TEST} test-${DERAMMO_NPM_GROUP}
		"${DERAMMO_NPM_PACKAGE_DIR}" "${DERAMMO_NPM_RUN_DIR}" "${DERAMMO_NPM_WORKSPACE}")
	set_property(TEST ${DERAMMO_NPM_GROUP_TEST} APPEND PROPERTY LABELS "group_${DERAMMO_NPM_GROUP}")
	get_property(DERAMMO_NPM_BUILD_TYPES GLOBAL PROPERTY
		"DERAMMO_NPM_TEST_GROUP_BUILD_TYPES:${DERAMMO_NPM_PACKAGE_DIR}:${DERAMMO_NPM_GROUP}")
	if(DERAMMO_NPM_BUILD_TYPES AND NOT CMAKE_BUILD_TYPE IN_LIST DERAMMO_NPM_BUILD_TYPES)
		set_tests_properties(${DERAMMO_NPM_GROUP_TEST} PROPERTIES DISABLED TRUE)
	endif()
endfunction()

# internal: register the main test of the package in DERAMMO_NPM_PACKAGE_DIR
# as DERAMMO_NPM_MAIN_TEST, running its `test` script if it has one, and
# every test group the package has declared so far; where the tests run is
# recorded, so a group declared later can still be registered
function(derammo_npm_add_tests DERAMMO_NPM_MAIN_TEST DERAMMO_NPM_PACKAGE_DIR DERAMMO_NPM_RUN_DIR DERAMMO_NPM_WORKSPACE)
	derammo_npm_add_test(${DERAMMO_NPM_MAIN_TEST} test
		"${DERAMMO_NPM_PACKAGE_DIR}" "${DERAMMO_NPM_RUN_DIR}" "${DERAMMO_NPM_WORKSPACE}" --if-present)
	set_property(GLOBAL PROPERTY "DERAMMO_NPM_MAIN_TEST:${DERAMMO_NPM_PACKAGE_DIR}"
		"${DERAMMO_NPM_MAIN_TEST}" "${DERAMMO_NPM_RUN_DIR}" "${DERAMMO_NPM_WORKSPACE}")
	get_property(DERAMMO_NPM_GROUPS GLOBAL PROPERTY "DERAMMO_NPM_TEST_GROUPS:${DERAMMO_NPM_PACKAGE_DIR}")
	foreach(DERAMMO_NPM_GROUP IN LISTS DERAMMO_NPM_GROUPS)
		derammo_npm_add_group_test(${DERAMMO_NPM_MAIN_TEST} ${DERAMMO_NPM_GROUP}
			"${DERAMMO_NPM_PACKAGE_DIR}" "${DERAMMO_NPM_RUN_DIR}" "${DERAMMO_NPM_WORKSPACE}")
	endforeach()
endfunction()

# declare a group of tests of the npm package in the current source directory
# that runs as a ctest entry of its own, beside the package's main test: the
# package's `test-<name>` script, which the package provides and which its
# `test` script leaves out. Call after derammo_npm() in the same directory.
#
# derammo_npm_test(<name> [BUILD_TYPES <build-type>...])
#
# With BUILD_TYPES, the group runs only in a build tree of one of those build
# types and is disabled in any other. `make test-group-<name>` at the source
# root runs the groups of that name, `make debug-test-group-<name>` in the
# Debug tree.
function(derammo_npm_test DERAMMO_NPM_GROUP)
	cmake_parse_arguments(PARSE_ARGV 1 DERAMMO_NPM_TEST "" "" "BUILD_TYPES")
	set_property(GLOBAL APPEND PROPERTY "DERAMMO_NPM_TEST_GROUPS:${CMAKE_CURRENT_SOURCE_DIR}" ${DERAMMO_NPM_GROUP})
	set_property(GLOBAL PROPERTY
		"DERAMMO_NPM_TEST_GROUP_BUILD_TYPES:${CMAKE_CURRENT_SOURCE_DIR}:${DERAMMO_NPM_GROUP}"
		${DERAMMO_NPM_TEST_BUILD_TYPES})
	# a standalone package has its main test already; a workspace member is
	# registered by its workspace root, after every member has declared itself
	get_property(DERAMMO_NPM_MAIN GLOBAL PROPERTY "DERAMMO_NPM_MAIN_TEST:${CMAKE_CURRENT_SOURCE_DIR}")
	if(DERAMMO_NPM_MAIN)
		list(GET DERAMMO_NPM_MAIN 0 DERAMMO_NPM_MAIN_TEST)
		list(GET DERAMMO_NPM_MAIN 1 DERAMMO_NPM_RUN_DIR)
		list(LENGTH DERAMMO_NPM_MAIN DERAMMO_NPM_MAIN_LENGTH)
		set(DERAMMO_NPM_WORKSPACE "")
		if(DERAMMO_NPM_MAIN_LENGTH GREATER 2)
			list(GET DERAMMO_NPM_MAIN 2 DERAMMO_NPM_WORKSPACE)
		endif()
		derammo_npm_add_group_test(${DERAMMO_NPM_MAIN_TEST} ${DERAMMO_NPM_GROUP}
			"${CMAKE_CURRENT_SOURCE_DIR}" "${DERAMMO_NPM_RUN_DIR}" "${DERAMMO_NPM_WORKSPACE}")
	endif()
endfunction()

# internal: order the given consumer targets after the builds of every locally
# built tarball the package in DERAMMO_NPM_PACKAGE_DIR depends on; a dependency
# whose version is file:<path>.tgz names a tarball that `npm pack` left in the
# directory of the package that built it, so that directory's _npm target is
# the provider; the target name follows from the directory alone, but the
# directory must already be registered in DERAMMO_NPM_PACKAGES, i.e. the
# provider must have declared derammo_npm() before the consumer, so a tarball
# from anywhere else is an error rather than a silently missing dependency
#
# derammo_npm_tarball_dependencies(<package-dir> <consumer-target>...)
function(derammo_npm_tarball_dependencies DERAMMO_NPM_PACKAGE_DIR)
	derammo_npm_tarball_dependency_list("${DERAMMO_NPM_PACKAGE_DIR}" DERAMMO_NPM_NAMES DERAMMO_NPM_TARBALLS)
	get_property(DERAMMO_NPM_PACKAGES GLOBAL PROPERTY DERAMMO_NPM_PACKAGES)
	foreach(DERAMMO_NPM_TARBALL ${DERAMMO_NPM_TARBALLS})
		get_filename_component(DERAMMO_NPM_PROVIDER_DIR "${DERAMMO_NPM_TARBALL}" DIRECTORY)
		if(NOT DERAMMO_NPM_PROVIDER_DIR IN_LIST DERAMMO_NPM_PACKAGES)
			message(FATAL_ERROR
				"npm package in '${DERAMMO_NPM_PACKAGE_DIR}' depends on tarball '${DERAMMO_NPM_TARBALL}', "
				"but no package declared with derammo_npm() before it builds in '${DERAMMO_NPM_PROVIDER_DIR}'")
		endif()
		derammo_calculate_target_prefix("${DERAMMO_NPM_PROVIDER_DIR}")
		foreach(DERAMMO_NPM_CONSUMER_TARGET IN LISTS ARGN)
			add_dependencies(${DERAMMO_NPM_CONSUMER_TARGET} ${DERAMMO_TARGET_PREFIX}_npm)
		endforeach()
	endforeach()
endfunction()

# internal: return in <out-var> the COMMAND arguments that run the given
# build steps, written as command words with `+++` between steps, through
# the quick build script for the package in DERAMMO_NPM_PACKAGE_DIR; the
# script records a completed build in DERAMMO_NPM_STAMP_FILE, which belongs
# in the build tree and is registered here for `make clean`
#
# derammo_npm_build_commands(<package-dir> <stamp-file> <out-var> <step-word|+++>...)
function(derammo_npm_build_commands DERAMMO_NPM_PACKAGE_DIR DERAMMO_NPM_STAMP_FILE DERAMMO_NPM_COMMANDS_VAR)
	set(${DERAMMO_NPM_COMMANDS_VAR}
		COMMAND node "${DERAMMO_NPM_QUICK_BUILD}" "${DERAMMO_NPM_PACKAGE_DIR}" "${DERAMMO_NPM_STAMP_FILE}" ${ARGN}
		PARENT_SCOPE)
	set_property(DIRECTORY APPEND PROPERTY ADDITIONAL_CLEAN_FILES "${DERAMMO_NPM_STAMP_FILE}")
endfunction()

# internal: create the target <prefix>_format that runs the package's `format`
# script, if it has one, from DERAMMO_NPM_RUN_DIR, and register it with the
# build tree's `format` target; DERAMMO_NPM_WORKSPACE is the member's path
# relative to the workspace root when the script runs from there, so hoisted
# dependencies resolve, or empty for a standalone package running in its own
# directory; the script needs the package's dependencies installed, which the
# build does
function(derammo_npm_format_target DERAMMO_NPM_PREFIX DERAMMO_NPM_RUN_DIR DERAMMO_NPM_WORKSPACE)
	if(DERAMMO_NPM_WORKSPACE STREQUAL "")
		set(DERAMMO_NPM_WORKSPACE_ARGS "")
	else()
		set(DERAMMO_NPM_WORKSPACE_ARGS --workspace "${DERAMMO_NPM_WORKSPACE}")
	endif()
	add_custom_target(${DERAMMO_NPM_PREFIX}_format
		WORKING_DIRECTORY "${DERAMMO_NPM_RUN_DIR}"
		COMMAND npm run format ${DERAMMO_NPM_WORKSPACE_ARGS} --if-present --silent
		COMMENT "formatting npm package in '${DERAMMO_NPM_RUN_DIR}/${DERAMMO_NPM_WORKSPACE}'"
	)
	derammo_format_target(${DERAMMO_NPM_PREFIX}_format)
endfunction()

# internal: register the test <prefix>_eslint that runs the package's `lint`
# script, if it has one, labelled lint, like the C and C++ checks, so
# `make lint` runs it, and eslint, so `make test-eslint` runs just these;
# DERAMMO_NPM_RUN_DIR and DERAMMO_NPM_WORKSPACE as for
# derammo_npm_format_target; the script needs the package's dependencies
# installed, which the build does
function(derammo_npm_lint_test DERAMMO_NPM_PREFIX DERAMMO_NPM_RUN_DIR DERAMMO_NPM_WORKSPACE)
	if(DERAMMO_NPM_WORKSPACE STREQUAL "")
		set(DERAMMO_NPM_WORKSPACE_ARGS "")
	else()
		set(DERAMMO_NPM_WORKSPACE_ARGS --workspace "${DERAMMO_NPM_WORKSPACE}")
	endif()
	add_test(NAME ${DERAMMO_NPM_PREFIX}_eslint
		COMMAND npm run lint ${DERAMMO_NPM_WORKSPACE_ARGS} --if-present --silent
		WORKING_DIRECTORY "${DERAMMO_NPM_RUN_DIR}"
	)
	set_tests_properties(${DERAMMO_NPM_PREFIX}_eslint PROPERTIES LABELS "lint;eslint")
	derammo_test_output(${DERAMMO_NPM_PREFIX}_eslint)
endfunction()

# declare an npm package in the current source directory, generating its
# package.json from _package_template.json at configure time; inside a workspace
# the workspace root builds and tests all packages, so a standalone package
# creates its own targets
function(derammo_npm)
	derammo_npm_generate("")

	# register with the enclosing workspace, if any
	set_property(GLOBAL APPEND PROPERTY DERAMMO_NPM_PACKAGES "${CMAKE_CURRENT_SOURCE_DIR}")

	if(NOT DEFINED DERAMMO_NPM_WORKSPACE_ROOT)
		derammo_calculate_current_target_prefix()
		# the lock file records which build of a tarball the package installed
		# and `npm install` keeps to it; moving to a newer build is `npm update`,
		# as for any dependency, and this build always wants the latest locally
		# built one, so the tarball dependencies are updated by name first
		derammo_npm_tarball_dependency_list("${CMAKE_CURRENT_SOURCE_DIR}" DERAMMO_NPM_TARBALL_NAMES DERAMMO_NPM_TARBALLS)
		set(DERAMMO_NPM_STEPS "")
		if(DERAMMO_NPM_TARBALL_NAMES)
			list(APPEND DERAMMO_NPM_STEPS npm update ${DERAMMO_NPM_TARBALL_NAMES} +++)
		endif()
		list(APPEND DERAMMO_NPM_STEPS ${DERAMMO_NPM_INSTALL} +++ npm run build --if-present --silent)
		derammo_npm_build_commands("${CMAKE_CURRENT_SOURCE_DIR}"
			"${CMAKE_CURRENT_BINARY_DIR}/derammo_npm.buildinfo.json"
			DERAMMO_NPM_BUILD_COMMANDS ${DERAMMO_NPM_STEPS})
		add_custom_target(${DERAMMO_CURRENT_TARGET_PREFIX}_npm ALL
			WORKING_DIRECTORY ${CMAKE_CURRENT_SOURCE_DIR}
			${DERAMMO_NPM_BUILD_COMMANDS}
			COMMENT "building npm package in '${CMAKE_CURRENT_SOURCE_DIR}'"
		)
		# the install above extracts locally built tarballs, so they must be built first
		derammo_npm_tarball_dependencies("${CMAKE_CURRENT_SOURCE_DIR}" ${DERAMMO_CURRENT_TARGET_PREFIX}_npm)
		derammo_npm_format_target(${DERAMMO_CURRENT_TARGET_PREFIX} "${CMAKE_CURRENT_SOURCE_DIR}" "")
		derammo_npm_lint_test(${DERAMMO_CURRENT_TARGET_PREFIX} "${CMAKE_CURRENT_SOURCE_DIR}" "")
		derammo_npm_add_tests(${DERAMMO_CURRENT_TARGET_PREFIX}_npm
			"${CMAKE_CURRENT_SOURCE_DIR}" "${CMAKE_CURRENT_SOURCE_DIR}" "")
	endif()
endfunction()

# declare the current source directory as an npm workspace root: automatically
# adds all subdirectories that have a CMakeLists.txt, generates a package.json
# whose workspaces list contains every folder below that declared derammo_npm(),
# and builds and tests all workspaces via npm from here
function(derammo_workspaces_auto)
	# visible to all subdirectories added below
	set(DERAMMO_NPM_WORKSPACE_ROOT "${CMAKE_CURRENT_SOURCE_DIR}")

	# register as one of the workspace roots in the tree, alongside the
	# DERAMMO_NPM_PACKAGES list of individual packages
	set_property(GLOBAL APPEND PROPERTY DERAMMO_NPM_WORKSPACE_ROOTS "${CMAKE_CURRENT_SOURCE_DIR}")

	file(GLOB_RECURSE DERAMMO_NPM_CANDIDATES RELATIVE "${CMAKE_CURRENT_SOURCE_DIR}" "CMakeLists.txt")
	foreach(DERAMMO_NPM_CANDIDATE ${DERAMMO_NPM_CANDIDATES})
	  if(NOT DERAMMO_NPM_CANDIDATE MATCHES "^CMakeLists.txt$" AND NOT DERAMMO_NPM_CANDIDATE MATCHES "/node_modules/")
			file(READ "${DERAMMO_NPM_CANDIDATE}" DERAMMO_NPM_CANDIDATE_CONTENT)
			if(DERAMMO_NPM_CANDIDATE_CONTENT MATCHES "derammo_npm\\(")
				get_filename_component(DERAMMO_NPM_SUBDIRECTORY "${DERAMMO_NPM_CANDIDATE}" DIRECTORY)
				add_subdirectory("${DERAMMO_NPM_SUBDIRECTORY}")
			endif()
		endif()
	endforeach()

	# collect the packages that registered from within this workspace
	get_property(DERAMMO_NPM_PACKAGES GLOBAL PROPERTY DERAMMO_NPM_PACKAGES)
	set(DERAMMO_NPM_WORKSPACE_FOLDERS "")
	set(DERAMMO_NPM_MEMBER_DIRS "")
	foreach(DERAMMO_NPM_PACKAGE ${DERAMMO_NPM_PACKAGES})
		file(RELATIVE_PATH DERAMMO_NPM_RELATIVE "${CMAKE_CURRENT_SOURCE_DIR}" "${DERAMMO_NPM_PACKAGE}")
		if(NOT DERAMMO_NPM_RELATIVE MATCHES "^\\.\\.")
			list(APPEND DERAMMO_NPM_WORKSPACE_FOLDERS "\"${DERAMMO_NPM_RELATIVE}\"")
			list(APPEND DERAMMO_NPM_MEMBER_DIRS "${DERAMMO_NPM_PACKAGE}")
		endif()
	endforeach()
	string(JOIN "," DERAMMO_NPM_WORKSPACES_JOINED ${DERAMMO_NPM_WORKSPACE_FOLDERS})
	derammo_npm_generate("[${DERAMMO_NPM_WORKSPACES_JOINED}]")

	# the clean target removes our npm installation
	set_property(DIRECTORY APPEND PROPERTY ADDITIONAL_CLEAN_FILES "${CMAKE_CURRENT_SOURCE_DIR}/node_modules")

	derammo_calculate_current_target_prefix()

	# one npm install for the whole workspace, shared by every member build
	add_custom_target(${DERAMMO_CURRENT_TARGET_PREFIX}_node_modules
		WORKING_DIRECTORY ${CMAKE_CURRENT_SOURCE_DIR}
		COMMAND ${DERAMMO_NPM_INSTALL}
		COMMENT "installing npm dependencies in '${CMAKE_CURRENT_SOURCE_DIR}'"
	)

	# one build target per member, run from the workspace root so hoisted
	# dependencies resolve; the build stops at the first failing member instead
	# of running through all of them the way `npm run build --workspaces` does
	set(DERAMMO_NPM_MEMBER_NAMES "")
	set(DERAMMO_NPM_MEMBER_TARGETS "")
	foreach(DERAMMO_NPM_MEMBER_DIR ${DERAMMO_NPM_MEMBER_DIRS})
		file(READ "${DERAMMO_NPM_MEMBER_DIR}/package.json" DERAMMO_NPM_PACKAGE_JSON)
		string(JSON DERAMMO_NPM_MEMBER_NAME GET "${DERAMMO_NPM_PACKAGE_JSON}" name)
		list(APPEND DERAMMO_NPM_MEMBER_NAMES "${DERAMMO_NPM_MEMBER_NAME}")

		file(RELATIVE_PATH DERAMMO_NPM_MEMBER_RELATIVE "${CMAKE_CURRENT_SOURCE_DIR}" "${DERAMMO_NPM_MEMBER_DIR}")
		derammo_calculate_target_prefix("${DERAMMO_NPM_MEMBER_DIR}")
		# the lock file records which build of a tarball the member installed
		# and `npm install` keeps to it; moving to a newer build is `npm update`,
		# as for any dependency, and this build always wants the latest locally
		# built one, so the member's tarball dependencies are updated by name
		# before its build; from the workspace root, since npm run in a member
		# directory would treat the member as a project of its own
		derammo_npm_tarball_dependency_list("${DERAMMO_NPM_MEMBER_DIR}" DERAMMO_NPM_TARBALL_NAMES DERAMMO_NPM_TARBALLS)
		set(DERAMMO_NPM_STEPS "")
		if(DERAMMO_NPM_TARBALL_NAMES)
			list(APPEND DERAMMO_NPM_STEPS
				npm update --workspace "${DERAMMO_NPM_MEMBER_RELATIVE}" ${DERAMMO_NPM_TARBALL_NAMES} +++)
		endif()
		list(APPEND DERAMMO_NPM_STEPS npm run build --workspace "${DERAMMO_NPM_MEMBER_RELATIVE}" --if-present --silent)
		derammo_npm_build_commands("${DERAMMO_NPM_MEMBER_DIR}"
			"${CMAKE_CURRENT_BINARY_DIR}/${DERAMMO_NPM_MEMBER_RELATIVE}/derammo_npm.buildinfo.json"
			DERAMMO_NPM_BUILD_COMMANDS ${DERAMMO_NPM_STEPS})
		add_custom_target(${DERAMMO_TARGET_PREFIX}_npm
			WORKING_DIRECTORY ${CMAKE_CURRENT_SOURCE_DIR}
			${DERAMMO_NPM_BUILD_COMMANDS}
			COMMENT "building npm package '${DERAMMO_NPM_MEMBER_NAME}' in '${DERAMMO_NPM_MEMBER_DIR}'"
		)
		add_dependencies(${DERAMMO_TARGET_PREFIX}_npm ${DERAMMO_CURRENT_TARGET_PREFIX}_node_modules)
		derammo_npm_format_target(${DERAMMO_TARGET_PREFIX} "${CMAKE_CURRENT_SOURCE_DIR}" "${DERAMMO_NPM_MEMBER_RELATIVE}")
		derammo_npm_lint_test(${DERAMMO_TARGET_PREFIX} "${CMAKE_CURRENT_SOURCE_DIR}" "${DERAMMO_NPM_MEMBER_RELATIVE}")
		# the workspace install extracts every member's locally built tarballs, so
		# they must be built before it, not just before the member that uses them
		derammo_npm_tarball_dependencies("${DERAMMO_NPM_MEMBER_DIR}"
			${DERAMMO_CURRENT_TARGET_PREFIX}_node_modules ${DERAMMO_TARGET_PREFIX}_npm)
		list(APPEND DERAMMO_NPM_MEMBER_TARGETS ${DERAMMO_TARGET_PREFIX}_npm)
	endforeach()

	# translate dependencies and devDependencies on sibling members into target
	# dependencies, so members build in dependency order and independent
	# members can build in parallel
	list(LENGTH DERAMMO_NPM_MEMBER_DIRS DERAMMO_NPM_MEMBER_COUNT)
	if(DERAMMO_NPM_MEMBER_COUNT GREATER 0)
		math(EXPR DERAMMO_NPM_MEMBER_LAST "${DERAMMO_NPM_MEMBER_COUNT} - 1")
		foreach(DERAMMO_NPM_MEMBER_INDEX RANGE ${DERAMMO_NPM_MEMBER_LAST})
			list(GET DERAMMO_NPM_MEMBER_DIRS ${DERAMMO_NPM_MEMBER_INDEX} DERAMMO_NPM_MEMBER_DIR)
			list(GET DERAMMO_NPM_MEMBER_TARGETS ${DERAMMO_NPM_MEMBER_INDEX} DERAMMO_NPM_MEMBER_TARGET)
			file(READ "${DERAMMO_NPM_MEMBER_DIR}/package.json" DERAMMO_NPM_PACKAGE_JSON)
			foreach(DERAMMO_NPM_DEPENDENCY_KIND dependencies devDependencies)
				foreach(DERAMMO_NPM_PROVIDER_INDEX RANGE ${DERAMMO_NPM_MEMBER_LAST})
					if(NOT DERAMMO_NPM_PROVIDER_INDEX EQUAL DERAMMO_NPM_MEMBER_INDEX)
						list(GET DERAMMO_NPM_MEMBER_NAMES ${DERAMMO_NPM_PROVIDER_INDEX} DERAMMO_NPM_PROVIDER_NAME)
						string(JSON DERAMMO_NPM_DEPENDENCY_VERSION ERROR_VARIABLE DERAMMO_NPM_JSON_ERROR
							GET "${DERAMMO_NPM_PACKAGE_JSON}" ${DERAMMO_NPM_DEPENDENCY_KIND} "${DERAMMO_NPM_PROVIDER_NAME}")
						if(NOT DERAMMO_NPM_JSON_ERROR)
							list(GET DERAMMO_NPM_MEMBER_TARGETS ${DERAMMO_NPM_PROVIDER_INDEX} DERAMMO_NPM_PROVIDER_TARGET)
							add_dependencies(${DERAMMO_NPM_MEMBER_TARGET} ${DERAMMO_NPM_PROVIDER_TARGET})
						endif()
					endif()
				endforeach()
			endforeach()
		endforeach()
	endif()

	# umbrella target that builds the whole workspace
	add_custom_target(${DERAMMO_CURRENT_TARGET_PREFIX}_npm ALL)
	add_dependencies(${DERAMMO_CURRENT_TARGET_PREFIX}_npm
		${DERAMMO_CURRENT_TARGET_PREFIX}_node_modules ${DERAMMO_NPM_MEMBER_TARGETS})

	# one test per member, and one per test group a member declared, run from
	# the workspace root so hoisted dependencies resolve
	foreach(DERAMMO_NPM_MEMBER_DIR ${DERAMMO_NPM_MEMBER_DIRS})
		file(RELATIVE_PATH DERAMMO_NPM_MEMBER_RELATIVE "${CMAKE_CURRENT_SOURCE_DIR}" "${DERAMMO_NPM_MEMBER_DIR}")
		string(REPLACE "/" "_" DERAMMO_NPM_MEMBER_TEST "${DERAMMO_CURRENT_TARGET_PREFIX}_${DERAMMO_NPM_MEMBER_RELATIVE}")
		derammo_npm_add_tests(${DERAMMO_NPM_MEMBER_TEST}
			"${DERAMMO_NPM_MEMBER_DIR}" "${CMAKE_CURRENT_SOURCE_DIR}" "${DERAMMO_NPM_MEMBER_RELATIVE}")
	endforeach()

	# export state for a subsequent derammo_npm_install() call from the same directory
	set(DERAMMO_NPM_WORKSPACE_TARGET_PREFIX "${DERAMMO_CURRENT_TARGET_PREFIX}" PARENT_SCOPE)
	set(DERAMMO_NPM_WORKSPACE_MEMBER_DIRS "${DERAMMO_NPM_MEMBER_DIRS}" PARENT_SCOPE)
endfunction()

# the npm_update target runs `npm update` in every npm root: each workspace
# root over itself and its members, and each package outside a workspace;
# that moves every dependency to the newest version its range allows, which
# an install never does on its own; npm_outdated runs the same with
# --dry-run, which prints what the update would change and changes nothing;
# `make npm-update` and `make npm-outdated` at the source root run them;
# deferred to the end of configure, when every root has registered
function(derammo_npm_update_finalize)
	get_property(DERAMMO_NPM_ROOTS GLOBAL PROPERTY DERAMMO_NPM_WORKSPACE_ROOTS)
	get_property(DERAMMO_NPM_PACKAGES GLOBAL PROPERTY DERAMMO_NPM_PACKAGES)
	set(DERAMMO_NPM_STANDALONE_PACKAGES "")
	foreach(DERAMMO_NPM_PACKAGE IN LISTS DERAMMO_NPM_PACKAGES)
		set(DERAMMO_NPM_IN_WORKSPACE FALSE)
		foreach(DERAMMO_NPM_ROOT IN LISTS DERAMMO_NPM_ROOTS)
			file(RELATIVE_PATH DERAMMO_NPM_RELATIVE "${DERAMMO_NPM_ROOT}" "${DERAMMO_NPM_PACKAGE}")
			if(NOT DERAMMO_NPM_RELATIVE MATCHES "^\\.\\.")
				set(DERAMMO_NPM_IN_WORKSPACE TRUE)
			endif()
		endforeach()
		if(NOT DERAMMO_NPM_IN_WORKSPACE)
			list(APPEND DERAMMO_NPM_STANDALONE_PACKAGES "${DERAMMO_NPM_PACKAGE}")
		endif()
	endforeach()

	foreach(DERAMMO_NPM_MODE update outdated)
		if(DERAMMO_NPM_MODE STREQUAL "outdated")
			set(DERAMMO_NPM_DRY_RUN --dry-run)
		else()
			set(DERAMMO_NPM_DRY_RUN "")
		endif()
		set(DERAMMO_NPM_COMMANDS "")
		# a workspace has one lock file, so an update at its root covers the
		# members; the --workspaces flag would only add a spurious warning per
		# member about a missing workspace folder
		foreach(DERAMMO_NPM_ROOT IN LISTS DERAMMO_NPM_ROOTS)
			list(APPEND DERAMMO_NPM_COMMANDS
				COMMAND ${CMAKE_COMMAND} -E chdir "${DERAMMO_NPM_ROOT}" npm update ${DERAMMO_NPM_DRY_RUN})
		endforeach()
		foreach(DERAMMO_NPM_PACKAGE IN LISTS DERAMMO_NPM_STANDALONE_PACKAGES)
			list(APPEND DERAMMO_NPM_COMMANDS
				COMMAND ${CMAKE_COMMAND} -E chdir "${DERAMMO_NPM_PACKAGE}" npm update ${DERAMMO_NPM_DRY_RUN})
		endforeach()
		add_custom_target(npm_${DERAMMO_NPM_MODE}
			${DERAMMO_NPM_COMMANDS}
			COMMENT "npm ${DERAMMO_NPM_MODE}: every npm root, to the newest its ranges allow"
			VERBATIM
		)
	endforeach()
endfunction()

cmake_language(DEFER DIRECTORY ${CMAKE_SOURCE_DIR} CALL derammo_npm_update_finalize)

# define the npm_squeaky target, which removes the installed dependencies and
# build outputs (node_modules, dist, tsconfig*.tsbuildinfo) of every npm package
# and workspace root registered so far; not in ALL, the source root's
# `make squeaky` runs it before removing the build tree itself; call from the
# root CMakeLists.txt after the last add_subdirectory() that declares packages
function(derammo_npm_squeaky)
	get_property(DERAMMO_NPM_SQUEAKY_DIRS GLOBAL PROPERTY DERAMMO_NPM_PACKAGES)
	get_property(DERAMMO_NPM_SQUEAKY_WORKSPACE_ROOTS GLOBAL PROPERTY DERAMMO_NPM_WORKSPACE_ROOTS)
	list(APPEND DERAMMO_NPM_SQUEAKY_DIRS ${DERAMMO_NPM_SQUEAKY_WORKSPACE_ROOTS})

	# one script invocation per directory, so no list has to survive a command line
	set(DERAMMO_NPM_SQUEAKY_COMMANDS "")
	foreach(DERAMMO_NPM_SQUEAKY_DIR IN LISTS DERAMMO_NPM_SQUEAKY_DIRS)
		list(APPEND DERAMMO_NPM_SQUEAKY_COMMANDS
			COMMAND ${CMAKE_COMMAND} "-DDERAMMO_NPM_DIR=${DERAMMO_NPM_SQUEAKY_DIR}" -P "${CMAKE_SOURCE_DIR}/cmake/scripts/npm_squeaky.cmake")
	endforeach()
	add_custom_target(npm_squeaky
		${DERAMMO_NPM_SQUEAKY_COMMANDS}
		COMMENT "removing npm installations and build outputs"
		VERBATIM
	)
endfunction()

# stage the workspace's production install closure and package it as a CPack
# component: after the workspace build, npm pack each member (honors "files" in
# package.json), then npm install all tarballs into a staging prefix, producing
# real files (no workspace symlinks) with sibling dependencies resolved from
# the tarballs instead of the registry; call after derammo_workspaces_auto()
# in the same directory
#
# derammo_npm_install(COMPONENT <c> [DESTINATION <d>] [DEPENDS <deb-depends>] [NPM_INSTALL_FLAGS ...])
#   defaults: DESTINATION ${DERAMMO_INSTALL_LIBDIR}, DEPENDS "nodejs (>= 20)"
#
# macro so the CPACK_DEBIAN_..._PACKAGE_DEPENDS variable lands in the parent
# scope, where the top-level include(CPack) can see it
macro(derammo_npm_install)
	_derammo_npm_install_stage(${ARGN})
	string(TOUPPER "${DERAMMO_NPM_INSTALL_COMPONENT}" DERAMMO_NPM_INSTALL_COMPONENT_UPPER)
	set(CPACK_DEBIAN_${DERAMMO_NPM_INSTALL_COMPONENT_UPPER}_PACKAGE_DEPENDS "${DERAMMO_NPM_INSTALL_DEPENDS}")
	set(CPACK_DEBIAN_${DERAMMO_NPM_INSTALL_COMPONENT_UPPER}_PACKAGE_DEPENDS "${DERAMMO_NPM_INSTALL_DEPENDS}" PARENT_SCOPE)
endmacro()

# internal: create the staging target and install rule for derammo_npm_install,
# exporting the parsed COMPONENT and DEPENDS values to the caller
function(_derammo_npm_install_stage)
	cmake_parse_arguments(PARSE_ARGV 0 DERAMMO_NPM_INSTALL "" "COMPONENT;DESTINATION;DEPENDS" "NPM_INSTALL_FLAGS")
	if(NOT DERAMMO_NPM_INSTALL_COMPONENT)
		message(FATAL_ERROR "derammo_npm_install: COMPONENT is required")
	endif()
	if(NOT DERAMMO_NPM_INSTALL_DESTINATION)
		set(DERAMMO_NPM_INSTALL_DESTINATION "${DERAMMO_INSTALL_LIBDIR}")
	endif()
	if(NOT DEFINED DERAMMO_NPM_INSTALL_DEPENDS)
		set(DERAMMO_NPM_INSTALL_DEPENDS "nodejs (>= 20)")
	endif()
	if(NOT DEFINED DERAMMO_NPM_WORKSPACE_TARGET_PREFIX)
		message(FATAL_ERROR "derammo_npm_install: call derammo_workspaces_auto() first in the same directory")
	endif()

	set(DERAMMO_NPM_STAGE "${CMAKE_CURRENT_BINARY_DIR}/npm_install")

	# compute the exact tarball names npm pack will produce from each member's
	# generated package.json: @scope/name -> scope-name-version.tgz
	set(DERAMMO_NPM_TARBALL_PATHS "")
	foreach(DERAMMO_NPM_MEMBER_DIR ${DERAMMO_NPM_WORKSPACE_MEMBER_DIRS})
		file(READ "${DERAMMO_NPM_MEMBER_DIR}/package.json" DERAMMO_NPM_PACKAGE_JSON)
		string(JSON DERAMMO_NPM_PACKAGE_NAME GET "${DERAMMO_NPM_PACKAGE_JSON}" name)
		string(JSON DERAMMO_NPM_PACKAGE_VERSION GET "${DERAMMO_NPM_PACKAGE_JSON}" version)
		string(REPLACE "@" "" DERAMMO_NPM_TARBALL_BASE "${DERAMMO_NPM_PACKAGE_NAME}")
		string(REPLACE "/" "-" DERAMMO_NPM_TARBALL_BASE "${DERAMMO_NPM_TARBALL_BASE}")
		list(APPEND DERAMMO_NPM_TARBALL_PATHS "${DERAMMO_NPM_STAGE}/tarballs/${DERAMMO_NPM_TARBALL_BASE}-${DERAMMO_NPM_PACKAGE_VERSION}.tgz")
	endforeach()

	# minimal manifest for the staging prefix, so npm install works outside any package
	file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/npm_deploy_package.json"
		"{\"name\":\"deploy\",\"version\":\"0.0.0\",\"private\":true}\n")

	message(STATUS "staging npm production install from '${CMAKE_CURRENT_SOURCE_DIR}' for component '${DERAMMO_NPM_INSTALL_COMPONENT}'")
	add_custom_target(${DERAMMO_NPM_WORKSPACE_TARGET_PREFIX}_npm_install ALL
		WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}"
		COMMAND ${CMAKE_COMMAND} -E rm -rf "${DERAMMO_NPM_STAGE}"
		COMMAND ${CMAKE_COMMAND} -E make_directory "${DERAMMO_NPM_STAGE}/tarballs" "${DERAMMO_NPM_STAGE}/deploy"
		COMMAND ${CMAKE_COMMAND} -E copy "${CMAKE_CURRENT_BINARY_DIR}/npm_deploy_package.json" "${DERAMMO_NPM_STAGE}/deploy/package.json"
		COMMAND npm pack --workspaces --pack-destination "${DERAMMO_NPM_STAGE}/tarballs"
		COMMAND ${CMAKE_COMMAND} -E chdir "${DERAMMO_NPM_STAGE}/deploy"
			npm install --omit=dev --no-audit --no-fund ${DERAMMO_NPM_INSTALL_NPM_INSTALL_FLAGS} ${DERAMMO_NPM_TARBALL_PATHS}
	)

	# stage after the workspace build, so dist/ exists in every member
	add_dependencies(${DERAMMO_NPM_WORKSPACE_TARGET_PREFIX}_npm_install ${DERAMMO_NPM_WORKSPACE_TARGET_PREFIX}_npm)

	set_property(DIRECTORY APPEND PROPERTY ADDITIONAL_CLEAN_FILES "${DERAMMO_NPM_STAGE}")

	# no trailing slash: the package gets <destination>/node_modules/...
	install(DIRECTORY "${DERAMMO_NPM_STAGE}/deploy/node_modules"
		COMPONENT ${DERAMMO_NPM_INSTALL_COMPONENT}
		DESTINATION ${DERAMMO_NPM_INSTALL_DESTINATION}
		# keeps execute bits on node_modules/.bin entries
		USE_SOURCE_PERMISSIONS
	)

	# export parsed values for the enclosing macro
	set(DERAMMO_NPM_INSTALL_COMPONENT "${DERAMMO_NPM_INSTALL_COMPONENT}" PARENT_SCOPE)
	set(DERAMMO_NPM_INSTALL_DEPENDS "${DERAMMO_NPM_INSTALL_DEPENDS}" PARENT_SCOPE)
endfunction()
