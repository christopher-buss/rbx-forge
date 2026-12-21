import assert from "node:assert/strict";
import type { ChildProcess } from "node:child_process";
import { spawn, spawnSync } from "node:child_process";
import { randomBytes } from "node:crypto";
import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { copyFile, mkdir } from "node:fs/promises";
import type { Server } from "node:http";
import { createServer } from "node:http";
import path from "node:path";
import process from "node:process";
import { gunzipSync } from "node:zlib";

import type { CommandContext } from "../../src/commands/context.ts";
import type { NativeAddon } from "../../src/native/addon.ts";
import { readVariable } from "../../src/process/environment.ts";
import { findInstalledStudio } from "../../src/seams/addon-studio/discover.ts";
import { createStudioLauncher } from "../../src/seams/addon-studio/launcher.ts";
import { createNodeSeams } from "../../src/seams/node-seams.ts";
import { VERSION } from "../../src/studio/rojo-plugin.ts";
import { NATIVE_DIRECTORY } from "./real-native.ts";
import { patchedScripts } from "./rojo-stock.ts";
import { createRecordingReporter } from "./seams.ts";

/** One observation made inside the actual Studio process. */
export interface Observation {
	name: string;
	connection: string;
	loadCount: number;
	sequence: number;
	value: string;
}

/** Paths to the complete stock model, saved place and test-only Lua. */
export const SYNC_FIXTURES = path.join(import.meta.dirname, "../fixtures");

/**
 * Install the gated test plugin without changing the managed Rojo plugin.
 *
 * @param target - The owned plugin path and cleanup flag.
 * @param model - The complete temporary plugin.
 */
export async function installSyncModelAsync(
	target: { didInstall: boolean; plugin: string },
	model: string,
): Promise<void> {
	await mkdir(path.dirname(target.plugin), { recursive: true });
	target.didInstall = true;
	await copyFile(model, target.plugin);
}

/**
 * Start only the explicitly resolved genuine server.
 *
 * @param options - The wrapper directory and fixed endpoint.
 * @returns The owned child process.
 */
export function spawnSyncRojo({
	directory,
	port,
	rojo,
}: {
	directory: string;
	port: number;
	rojo: string;
}): ChildProcess {
	return spawn(
		rojo,
		["serve", path.join(directory, "rojo.project.json"), "--port", String(port)],
		{ cwd: directory, stdio: "ignore", windowsHide: true },
	);
}

/**
 * Use the real direct launcher; prevent any unowned platform-fallback Studio.
 *
 * @param context - The real launcher backends.
 * @returns A launcher that fails if native breakaway is unavailable.
 */
export function directSyncLauncher({
	seams,
}: CommandContext): ReturnType<typeof createStudioLauncher> {
	return createStudioLauncher(
		{
			...seams,
			childProcess: {
				...seams.childProcess,
				spawn: () => {
					throw new Error(
						"Sync tests require direct launch; platform fallback has no owned Studio PID",
					);
				},
			},
			installedStudio: findInstalledStudio,
		},
		path.join(import.meta.dirname, "..", "..", "src", "supervisor.ts"),
	);
}

/**
 * Resolve a genuine version-pinned server, outside the fake fixture PATH.
 *
 * @returns Its explicit executable path.
 */
export function genuineRojo(): string {
	const explicit = readVariable(process.env, "RBX_FORGE_TEST_REAL_ROJO", process.platform);
	const search = readVariable(process.env, "PATH", process.platform) ?? "";
	const executable =
		explicit ??
		search
			.split(path.delimiter)
			.map((entry) => path.join(entry, process.platform === "win32" ? "rojo.exe" : "rojo"))
			.find((entry) => existsSync(entry));
	assert(
		executable !== undefined && path.isAbsolute(executable),
		"Install Rojo 7.7.1 or set RBX_FORGE_TEST_REAL_ROJO to its executable",
	);
	const version = spawnSync(executable, ["--version"], { encoding: "utf8", windowsHide: true });
	assert.equal(version.status, 0, `Could not execute genuine Rojo: ${version.stderr}`);
	assert.equal(
		version.stdout.trim(),
		"Rojo 7.7.1",
		"Real Studio sync tests require genuine Rojo 7.7.1",
	);
	return executable;
}

/**
 * Give the model and its launch marker the same private namespace.
 * @param source - Shipped plugin or generated marker source.
 * @param token - The owned launch token.
 * @returns The source with isolated marker names.
 */
export function rewriteSyncMarkerNamespace(source: string, token: string): string {
	return source.replaceAll("ROJO_OPEN_", () => `FORGE_SYNC_TEST_${token}_`);
}

/**
 * Preserve shipped synchronization logic with a private test marker namespace.
 *
 * @param native - The real model reader/writer.
 * @param directory - The temporary directory, never the managed plugin path.
 * @param identity - A saved prior endpoint for the test's own server.
 * @returns The model containing isolated persistence and shipped patch sources.
 */
export function prepareSyncModel(
	native: NativeAddon,
	directory: string,
	identity: { port: number; projectName: string; token: string },
): string {
	const model = path.join(directory, `ForgeSyncTest-${identity.token}.rbxm`);
	writeFileSync(
		model,
		gunzipSync(readFileSync(path.join(SYNC_FIXTURES, "models/rojo-7.7.1.rbxm.gz"))),
	);
	const settingsPath = ["Rojo", "Plugin", "Settings"];
	const bootstrapPath = ["Rojo", "Plugin"];
	const [settings, bootstrap] = native.readModelScriptSources(model, [
		settingsPath,
		bootstrapPath,
	]);
	assert(settings !== undefined && bootstrap !== undefined);
	const replacements = patchedScripts().map(({ name, hash, source }) => {
		return {
			path: ["Rojo", "Plugin", name],
			source: `-- rbx-forge patch ${VERSION} stock ${hash}\n${rewriteSyncMarkerNamespace(source, identity.token)}`,
		};
	});
	native.writeModelScriptSources(model, [
		...replacements,
		{ path: settingsPath, source: `${settingsProxy(identity)}\n${settings}` },
		{ path: bootstrapPath, source: `${launchGate(identity.token)}\n${bootstrap}` },
	]);

	return model;
}

/**
 * Collect repeated engine observations independently of readiness callbacks.
 *
 * @param observations - Where authenticated samples are appended.
 * @returns The owned server and unguessable loopback endpoint.
 */
export async function syncCollectorAsync(
	observations: Array<Observation>,
): Promise<{ server: Server; url: string }> {
	const token = randomBytes(32).toString("hex");
	const server = createServer((request, response) => {
		const url = new URL(request.url ?? "", "http://127.0.0.1");
		if (request.method !== "GET" || url.pathname !== `/${token}`) {
			response.writeHead(404).end();
			return;
		}

		observations.push({
			name: url.searchParams.get("name") ?? "",
			connection: url.searchParams.get("connection") ?? "",
			loadCount: Number(url.searchParams.get("loadCount")),
			sequence: Number(url.searchParams.get("sequence")),
			value: url.searchParams.get("value") ?? "",
		});
		response.writeHead(200).end("observed");
	});
	server.requestTimeout = 2000;
	await new Promise<void>((resolve, reject) => {
		server.once("error", reject);
		server.listen(0, "127.0.0.1", resolve);
	});
	const address = server.address();
	assert(address !== null && typeof address !== "string");
	return { server, url: `http://localhost:${address.port}/${token}` };
}

/**
 * Build real backends without starting a supervisor.
 *
 * @param directory - The temporary project root.
 * @returns A context for production marker and wrapper APIs.
 */
export function createSyncContext(directory: string): CommandContext {
	const seams = createNodeSeams({
		forgePluginPath: path.join(directory, "unused-ForgePlugin.rbxm"),
		input: process.stdin,
		nativeDirectory: NATIVE_DIRECTORY,
		noInstalledStudio: false,
		output: process.stdout,
		supervisorEntry: path.join(directory, "unused-supervisor.mjs"),
	});
	return {
		cwd: directory,
		env: { ...process.env },
		interactive: false,
		reporter: createRecordingReporter(),
		seams,
	};
}

function settingsProxy(identity: { port: number; projectName: string }): string {
	return readFileSync(path.join(SYNC_FIXTURES, "studio/sync-settings.lua"), "utf8")
		.replace("__FORGE_SYNC_PORT__", () => JSON.stringify(String(identity.port)))
		.replace("__FORGE_SYNC_NAME__", () => JSON.stringify(identity.projectName));
}

function launchGate(token: string): string {
	return `-- Test plugin: only the matching RunScript launch may load Rojo.
local deadline = os.clock() + 90
while game:GetAttribute("__ForgeSyncTestLaunch") ~= ${JSON.stringify(token)} do
	if os.clock() >= deadline then
		return
	end
	task.wait(0.1)
end
local counter = ${JSON.stringify(`__ForgeSyncTestLoads_${token}`)}
game:SetAttribute(counter, (game:GetAttribute(counter) or 0) + 1)`;
}
