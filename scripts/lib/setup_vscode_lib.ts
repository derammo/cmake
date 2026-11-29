// What ../setup_vscode.ts is written with: defineConfig() declares a feature,
// and run() offers to set up each declared feature that the workspace's
// .vscode folder and the installed extensions do not have yet.
import { spawnSync } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join, relative, resolve, sep } from "node:path";
import { createInterface } from "node:readline";
import { isDeepStrictEqual } from "node:util";

export type Json = string | number | boolean | null | Json[] | { [key: string]: Json };

export interface Config {
	readonly description: string;
	// the id of the extension that reads the settings
	readonly extension?: string;
	// each setting by its key in settings.json
	readonly settings?: Readonly<Record<string, Json>>;
	// for a setting that is an array of objects to merge: the key that
	// identifies an element, by the setting's key
	readonly settingsCollectionKeys?: Readonly<Record<string, string>>;
	// tasks for tasks.json, each replacing the task that has its label
	readonly tasks?: readonly Task[];
}

export interface Task {
	readonly label: string;
	readonly [property: string]: Json;
}

const configs: Config[] = [];

export function defineConfig(config: Config): void {
	configs.push(config);
}

// Sets up the workspace folder named on the command line, the current
// directory when there is none. With --dry-run it only shows what it would
// offer. This file is in <cmake root>/cmake/scripts/lib.
export async function run(): Promise<void> {
	const args = process.argv.slice(2);
	const options = args.filter((arg) => arg.startsWith("--"));
	const folders = args.filter((arg) => !arg.startsWith("--"));
	if (options.some((option) => option !== "--dry-run") || folders.length > 1) {
		console.error("usage: node setup_vscode.ts [--dry-run] [<workspace-folder>]");
		process.exitCode = 2;
		return;
	}
	const setup = new VSCodeSetup(resolve(folders[0] ?? "."), resolve(import.meta.dirname, "..", "..", ".."));
	process.exitCode = await setup.run(configs, options.includes("--dry-run"));
}

// One thing a feature needs that the workspace does not have as wanted.
interface Change {
	// what it is, as the operator is told
	readonly subject: string;
	// what the workspace holds in its place, when it holds anything
	readonly current: Json | undefined;
	readonly value: Json;
	apply(): void;
}

class SettingChange implements Change {
	readonly subject: string;
	readonly current: Json | undefined;
	readonly value: Json;
	private readonly file: JsoncFile;
	private readonly key: string;

	constructor(file: JsoncFile, key: string, current: Json | undefined, value: Json) {
		this.subject = `setting ${key}`;
		this.current = current;
		this.value = value;
		this.file = file;
		this.key = key;
	}

	apply(): void {
		this.file.set(this.key, this.value);
	}
}

class TaskChange implements Change {
	readonly subject: string;
	readonly current: Json | undefined;
	readonly value: Json;
	private readonly file: JsoncFile;

	constructor(file: JsoncFile, label: string, current: Json | undefined, value: Json) {
		this.subject = `task ${label}`;
		this.current = current;
		this.value = value;
		this.file = file;
	}

	apply(): void {
		if (this.file.get("version") === undefined) {
			this.file.set("version", TASKS_VERSION);
		}
		this.file.set("tasks", merged(this.file.get("tasks"), [this.value], "label"));
	}
}

// the version of the tasks.json format that the tasks are written in
const TASKS_VERSION = "2.0.0";

class VSCodeSetup {
	private readonly folder: string;
	// each macro and what it stands for, replaced in this order
	private readonly macros: ReadonlyArray<readonly [string, string]>;

	constructor(workspaceFolder: string, cmakeRoot: string) {
		this.folder = join(workspaceFolder, ".vscode");
		const root = relative(workspaceFolder, cmakeRoot).split(sep).join("/");
		// a cmake root that is the workspace folder itself adds nothing to a path
		this.macros = [
			["@CMAKE_ROOT@/", root === "" ? "" : `${root}/`],
			["/@CMAKE_ROOT@", root === "" ? "" : `/${root}`],
			["@CMAKE_ROOT@", root === "" ? "." : root],
		];
	}

	async run(features: readonly Config[], dryRun: boolean): Promise<number> {
		const settings = new JsoncFile(join(this.folder, "settings.json"));
		const tasks = new JsoncFile(join(this.folder, "tasks.json"));
		const extensions = new Extensions();
		const operator = dryRun ? undefined : new Operator();
		let offered = 0;
		try {
			for (const feature of features) {
				const changes = [...this.settingChanges(feature, settings), ...this.taskChanges(feature, tasks)];
				const missingExtension =
					feature.extension !== undefined && !extensions.has(feature.extension) ? feature.extension : undefined;
				if (changes.length === 0 && missingExtension === undefined) {
					continue;
				}
				offered += 1;
				if (operator === undefined) {
					if (offered === 1) {
						console.log(
							`Dry run: nothing is changed. This is what ${this.folder} and the installed ` +
								"extensions are missing. Every feature is optional: without --dry-run, " +
								"each one is applied only when you say yes to it.",
						);
					}
					console.log(`\n${feature.description} (optional)`);
					for (const change of changes) {
						if (change.current === undefined) {
							console.log(`  install ${change.subject}:\n${shown(change.value)}`);
						} else {
							console.log(`  update ${change.subject} from:\n${shown(change.current)}`);
							console.log(`    to:\n${shown(change.value)}`);
						}
					}
					if (missingExtension !== undefined) {
						console.log(`  install extension ${missingExtension}`);
					}
					continue;
				}
				// settings and tasks that are there with other values make it an update
				const verb = changes.some((change) => change.current !== undefined) ? "Update" : "Install";
				const extension = missingExtension === undefined ? "" : ` (installs extension ${missingExtension})`;
				if (!(await operator.confirms(`${verb} ${feature.description}${extension}?`))) {
					continue;
				}
				for (const change of changes) {
					change.apply();
				}
				settings.save();
				tasks.save();
				if (missingExtension !== undefined) {
					extensions.install(missingExtension);
				}
			}
		} finally {
			operator?.close();
		}
		if (offered === 0) {
			console.log(`${this.folder}: nothing to set up`);
		}
		return 0;
	}

	// the settings of a feature that settings.json does not hold as wanted
	private settingChanges(feature: Config, settings: JsoncFile): Change[] {
		const changes: Change[] = [];
		for (const [key, value] of Object.entries(feature.settings ?? {})) {
			const current = settings.get(key);
			const wanted = merged(current, this.substituted(value), feature.settingsCollectionKeys?.[key]);
			if (!isDeepStrictEqual(current, wanted)) {
				changes.push(new SettingChange(settings, key, current, wanted));
			}
		}
		return changes;
	}

	// the tasks of a feature that tasks.json does not hold as wanted
	private taskChanges(feature: Config, tasks: JsoncFile): Change[] {
		const changes: Change[] = [];
		const existing = tasks.get("tasks");
		for (const task of feature.tasks ?? []) {
			const current = Array.isArray(existing)
				? existing.find((element) => keyed(element, "label") === task.label)
				: undefined;
			const wanted = this.substituted({ ...task });
			if (!isDeepStrictEqual(current, wanted)) {
				changes.push(new TaskChange(tasks, task.label, current, wanted));
			}
		}
		return changes;
	}

	private substituted(value: Json): Json {
		if (typeof value === "string") {
			return this.macros.reduce((text, [macro, replacement]) => text.replaceAll(macro, replacement), value);
		}
		if (Array.isArray(value)) {
			return value.map((element) => this.substituted(element));
		}
		if (value !== null && typeof value === "object") {
			return Object.fromEntries(Object.entries(value).map(([key, member]) => [key, this.substituted(member)]));
		}
		return value;
	}
}

// A value as it is shown to the operator, indented under what it belongs to.
function shown(value: Json): string {
	return JSON.stringify(value, null, 2).replace(/^/gm, "      ");
}

// What a setting or a list of tasks becomes when `wanted` is applied to its `current` value.
function merged(current: Json | undefined, wanted: Json, collectionKey: string | undefined): Json {
	if (collectionKey === undefined || !Array.isArray(wanted)) {
		return wanted;
	}
	const result = Array.isArray(current) ? [...current] : [];
	for (const element of wanted) {
		const identity = keyed(element, collectionKey);
		const index = result.findIndex((existing) => isDeepStrictEqual(keyed(existing, collectionKey), identity));
		if (identity === undefined || index < 0) {
			result.push(element);
		} else {
			result[index] = element;
		}
	}
	return result;
}

function keyed(element: Json, collectionKey: string): Json | undefined {
	return element !== null && typeof element === "object" && !Array.isArray(element)
		? element[collectionKey]
		: undefined;
}

// Asks on the terminal. An answer that is not yes, or no answer because the
// input ended, is a no.
class Operator {
	private readonly terminal = createInterface({ input: process.stdin });
	private readonly answers = this.terminal[Symbol.asyncIterator]();

	async confirms(question: string): Promise<boolean> {
		process.stdout.write(`${question} [y/N] `);
		const answer = await this.answers.next();
		if (answer.done === true) {
			process.stdout.write("\n");
			return false;
		}
		return /^y(es)?$/i.test(answer.value.trim());
	}

	close(): void {
		this.terminal.close();
	}
}

// The extensions of the Visual Studio Code that the `code` command belongs to.
class Extensions {
	private installed: ReadonlySet<string> | undefined;

	has(id: string): boolean {
		this.installed ??= new Set(
			this.code(["--list-extensions"], "pipe")
				.split("\n")
				.map((line) => line.trim().toLowerCase()),
		);
		return this.installed.has(id.toLowerCase());
	}

	install(id: string): void {
		this.code(["--install-extension", id], "inherit");
	}

	private code(args: readonly string[], stdout: "pipe" | "inherit"): string {
		const result = spawnSync("code", args, { encoding: "utf8", stdio: ["ignore", stdout, "inherit"] });
		if (result.error !== undefined || result.status !== 0) {
			throw new Error(
				`setup_vscode: could not run 'code ${args.join(" ")}'; ` +
					"the code command of Visual Studio Code has to be on the PATH",
			);
		}
		return result.stdout ?? "";
	}
}

interface Property {
	readonly valueStart: number;
	readonly valueEnd: number;
}

// A file of the .vscode folder, which is a JSON object with comments and
// trailing commas. Only the text of the top-level property that is set
// changes. A file that does not exist reads as an empty object, and is
// written once a property was set.
class JsoncFile {
	private readonly path: string;
	private text: string;
	private changed = false;
	private properties = new Map<string, Property>();
	// where the closing brace of the top-level object is
	private close = 0;
	private indent = "  ";

	constructor(path: string) {
		this.path = path;
		this.text = existsSync(path) ? readFileSync(path, "utf8") : "{\n}\n";
		this.scan();
	}

	get(key: string): Json | undefined {
		const property = this.properties.get(key);
		if (property === undefined) {
			return undefined;
		}
		return JSON.parse(strictJson(this.text.slice(property.valueStart, property.valueEnd))) as Json;
	}

	set(key: string, value: Json): void {
		const rendered = JSON.stringify(value, null, this.indent).replaceAll("\n", `\n${this.indent}`);
		const property = this.properties.get(key);
		if (property !== undefined) {
			this.splice(property.valueStart, property.valueEnd, rendered);
		} else {
			const line = `\n${this.indent}${JSON.stringify(key)}: ${rendered}`;
			const last = Math.max(...[...this.properties.values()].map((existing) => existing.valueEnd));
			if (this.properties.size === 0) {
				const end = this.text.slice(0, this.close).trimEnd().length;
				this.splice(end, this.close, `${line}\n`);
			} else if (this.text[skipTrivia(this.text, last)] === ",") {
				// the file ends its properties with a comma, so the new one does too
				const comma = skipTrivia(this.text, last) + 1;
				this.splice(comma, comma, `${line},`);
			} else {
				this.splice(last, last, `,${line}`);
			}
		}
		this.changed = true;
		this.scan();
	}

	save(): void {
		if (!this.changed) {
			return;
		}
		this.changed = false;
		mkdirSync(dirname(this.path), { recursive: true });
		writeFileSync(this.path, this.text);
	}

	private splice(start: number, end: number, replacement: string): void {
		this.text = this.text.slice(0, start) + replacement + this.text.slice(end);
	}

	// finds the top-level properties, and the indentation of the first one
	private scan(): void {
		const text = this.text;
		this.properties = new Map();
		let at = skipTrivia(text, 0);
		if (text[at] !== "{") {
			throw new Error(`${this.path}: not a JSON object`);
		}
		at += 1;
		for (;;) {
			at = skipTrivia(text, at);
			if (text[at] === ",") {
				at += 1;
			} else if (text[at] === '"') {
				const keyEnd = skipString(text, at);
				const colon = skipTrivia(text, keyEnd);
				if (text[colon] !== ":") {
					throw new Error(`${this.path}: expected ':' at offset ${colon}`);
				}
				if (this.properties.size === 0) {
					const leading = /\n([ \t]+)$/.exec(text.slice(0, at));
					this.indent = leading?.[1] ?? this.indent;
				}
				const valueStart = skipTrivia(text, colon + 1);
				const valueEnd = skipValue(text, valueStart);
				this.properties.set(JSON.parse(text.slice(at, keyEnd)) as string, { valueStart, valueEnd });
				at = valueEnd;
			} else if (text[at] === "}") {
				this.close = at;
				return;
			} else {
				throw new Error(`${this.path}: expected a property or '}' at offset ${at}`);
			}
		}
	}
}

// The index after the whitespace and comments that start at `start`.
function skipTrivia(text: string, start: number): number {
	let at = start;
	for (;;) {
		if (text.startsWith("//", at)) {
			const end = text.indexOf("\n", at);
			at = end < 0 ? text.length : end + 1;
		} else if (text.startsWith("/*", at)) {
			const end = text.indexOf("*/", at + 2);
			at = end < 0 ? text.length : end + 2;
		} else if (at < text.length && /\s/.test(text.charAt(at))) {
			at += 1;
		} else {
			return at;
		}
	}
}

// The index after the string whose opening quote is at `start`.
function skipString(text: string, start: number): number {
	let at = start + 1;
	while (at < text.length && text[at] !== '"') {
		at += text[at] === "\\" ? 2 : 1;
	}
	return Math.min(at + 1, text.length);
}

// The index after the value that starts at `start`.
function skipValue(text: string, start: number): number {
	if (text[start] === '"') {
		return skipString(text, start);
	}
	let depth = 0;
	let at = start;
	while (at < text.length) {
		const character = text.charAt(at);
		if (character === '"') {
			at = skipString(text, at);
		} else if (skipTrivia(text, at) > at) {
			if (depth === 0) {
				return at;
			}
			at = skipTrivia(text, at);
		} else if (character === "{" || character === "[") {
			depth += 1;
			at += 1;
		} else if (character === "}" || character === "]") {
			if (depth === 0) {
				return at;
			}
			depth -= 1;
			at += 1;
			if (depth === 0) {
				return at;
			}
		} else if (character === "," && depth === 0) {
			return at;
		} else {
			at += 1;
		}
	}
	return at;
}

// The same JSON without its comments and trailing commas.
function strictJson(text: string): string {
	let result = "";
	let at = 0;
	while (at < text.length) {
		const character = text.charAt(at);
		const afterTrivia = skipTrivia(text, at);
		if (character === '"') {
			const end = skipString(text, at);
			result += text.slice(at, end);
			at = end;
		} else if (afterTrivia > at) {
			result += " ";
			at = afterTrivia;
		} else if (character === "," && /[}\]]/.test(text.charAt(skipTrivia(text, at + 1)))) {
			at += 1;
		} else {
			result += character;
			at += 1;
		}
	}
	return result;
}
