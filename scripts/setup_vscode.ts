#!/usr/bin/env node
// Sets up Visual Studio Code for a project that is built with these cmake
// modules. Each defineConfig() call below is one feature: the settings it
// needs in the workspace's .vscode/settings.json, the tasks it needs in
// .vscode/tasks.json, and the extension that reads them, if any. A feature
// that is already set up is passed over; for any other, the script asks
// whether to install or update it.
// Run directly by node without compilation (type stripping).
//
//   node setup_vscode.ts [--dry-run] [<workspace-folder>]
//
// <workspace-folder> is the folder that is opened in Visual Studio Code, the
// current directory when it is not given. It is the cmake root or a folder
// above it. With --dry-run the script shows what it would offer, asks
// nothing and changes nothing.
//
// String values in the settings and tasks may use these macros:
//
//   @CMAKE_ROOT@  the path of the cmake root, relative to the workspace folder
//
// A setting whose value is an array is merged when settingsCollectionKeys
// names a key for it: an element replaces the existing element that has the
// same value under that key, or is added, and the other elements stay. Any
// other setting is set to its value as a whole. A task replaces the task
// that has its label, or is added. The rest of both files, comments
// included, is left as it is.
import { defineConfig, run } from "./lib/setup_vscode_lib.ts";

defineConfig({
	description: "IDE display and debugging of Google Test (gtest) test cases via TestMate extension",
	extension: "matepek.vscode-catch2-test-adapter",
	settings: {
		"testMate.cpp.test.advancedExecutables": [
			{
				name: "${filename} [Debug]",
				pattern: "@CMAKE_ROOT@/build/Debug/bin/*_gtest",
				darwin: { pattern: "@CMAKE_ROOT@/Darwin/Debug/bin/*_gtest" },
				linux: { pattern: "@CMAKE_ROOT@/Linux/Debug/bin/*_gtest" },
			},
			{
				name: "${filename} [Release]",
				pattern: "@CMAKE_ROOT@/build/Release/bin/*_gtest",
				darwin: { pattern: "@CMAKE_ROOT@/Darwin/Release/bin/*_gtest" },
				linux: { pattern: "@CMAKE_ROOT@/Linux/Release/bin/*_gtest" },
			},
		],
		"testMate.cpp.debug.configTemplate": {
			type: "cppdbg",
			linux: { type: "cppdbg", MIMode: "gdb" },
			darwin: { type: "cppdbg", MIMode: "lldb" },
			program: "${exec}",
			args: "${argsArray}",
			cwd: "${cwd}",
			sourceFileMap: "${sourceFileMapObj}",
		},
	},
	settingsCollectionKeys: {
		"testMate.cpp.test.advancedExecutables": "name",
	},
});

defineConfig({
	description: "building and launching the targets of the Makefile at the cmake root via Makefile Tools extension",
	extension: "ms-vscode.makefile-tools",
	settings: {
		"makefile.makeDirectory": "@CMAKE_ROOT@",
		"makefile.configureOnOpen": false,
	},
});

defineConfig({
	description: "support for C++ error checking against debug build tree",
	extension: "ms-vscode.cpptools",
	settings: {
		"C_Cpp.default.compileCommands": "${workspaceFolder}/@CMAKE_ROOT@/build/Debug/compile_commands.json",
	},
});

defineConfig({
	description: "vitest TypeScript test integration via Vitest extension",
	extension: "vitest.explorer",
	settings: {
		"vitest.nodeEnv": {
			DERAMMO_BUILD_TYPE: "Release",
			DERAMMO_UNSAFE_SEARCH_FOR_BINARIES: "1",
		},
		"vitest.debugNodeEnv": {
			DERAMMO_BUILD_TYPE: "Debug",
			DERAMMO_UNSAFE_SEARCH_FOR_BINARIES: "1",
		},
	},
});

defineConfig({
	description: "taskbar buttons for make targets via Task Buttons extension",
	extension: "spencerwmiles.vscode-task-buttons",
	settings: {
		"VsCodeTaskButtons.showCounter": false,
		"VsCodeTaskButtons.tasks": [
			{
				label: "make debug",
				task: "make-debug",
				color: "default",
			},
		],
	},
	settingsCollectionKeys: {
		"VsCodeTaskButtons.tasks": "label",
	},
	tasks: [
		{
			label: "make-debug",
			type: "shell",
			command: "make debug",
			group: "build",
			options: {
				cwd: "${workspaceFolder}/@CMAKE_ROOT@",
			},
			presentation: {
				clear: true,
				reveal: "silent",
			},
			problemMatcher: [
				{
					owner: "make debug",
					source: "make debug",
					base: "$tsc",
					fileLocation: ["absolute"],
				},
				{
					owner: "make debug",
					source: "make debug",
					base: "$gcc",
				},
			],
		},
	],
});

await run();
