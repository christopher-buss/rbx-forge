import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import path from "node:path";

import type { CommandContext } from "../commands/context.ts";
import type { ResolvedConfig } from "../config/resolve.ts";
import { ForgeError, toForgeError } from "../errors.ts";
import type { ModelScriptSource } from "../native/addon.ts";
import { isWsl } from "../process/wsl.ts";
import { rojoInvocation, runRojoAsync } from "../rojo/rojo.ts";
import type { RojoServerInfo } from "../seams/network.ts";
import { PATCHES, VERSION } from "./rojo-plugin-manifest.ts";
import patchedApp from "./rojo-plugin/patched/App.lua";
import patchedServeSession781 from "./rojo-plugin/patched/ServeSession-7.8.1.lua";
import patchedServeSession from "./rojo-plugin/patched/ServeSession.lua";
import { installWslPluginAsync, PLUGIN_INSTALL_ARGS } from "./wsl-plugin-install.ts";

/**
 * Whether forge can guarantee automatic sync and acknowledge its completion.
 */
export interface PluginCapabilities {
	autoConnect: boolean;
	source: "forge" | "manual" | "upstream";
	syncAcknowledgement: boolean;
}

export { VERSION } from "./rojo-plugin-manifest.ts";

/** A stock source of a script, by hash, and the body that replaces it. */
export interface ScriptVariant {
	hash: string;
	legacyHashes: Readonly<Partial<Record<number, string>>>;
	source: string;
}

const SOURCES = {
	"App": patchedApp,
	"ServeSession": patchedServeSession,
	"ServeSession-7.8.1": patchedServeSession781,
};

/** Script bodies and provenance for the source distribution. */
export const SCRIPTS: ReadonlyArray<{
	name: string;
	variants: ReadonlyArray<ScriptVariant>;
}> = PATCHES.map(({ name, variants }) => {
	return {
		name,
		variants: variants.map(({ file, hash, legacyHashes }) => {
			return { hash, legacyHashes, source: SOURCES[file] };
		}),
	};
});

const MANUAL: PluginCapabilities = {
	autoConnect: false,
	source: "manual",
	syncAcknowledgement: false,
};
const FORGE: PluginCapabilities = {
	autoConnect: true,
	source: "forge",
	syncAcknowledgement: true,
};
const MARK = /^-- rbx-forge patch (\d+) stock ([a-f0-9]{64})\n/u;
/** Releases whose `plugin install` was run with the Linux staging paths. */
const WSL_INSTALLERS = new Set(["7.7.1", "7.8.0", "7.8.1"]);
const PROTOCOL = /\bprotocolVersion\s*=\s*(\d+)\s*[,}]/u;

/**
 * Ensure a coherent managed plugin only for a new direct Studio launch.
 *
 * @param context - The original project, addon, file system, and reporter.
 * @param config - The project's Rojo command.
 * @param server - The validated session server's protocol and Rojo version.
 * @param signal - The session's end signal.
 * @returns Capabilities of the prepared plugin.
 * @rejects Installation failure, protocol mismatch, atomic write failure, or cancellation.
 */
export async function prepareRojoPluginAsync(
	context: CommandContext,
	config: Pick<ResolvedConfig, "rojoAlias">,
	server: Pick<RojoServerInfo, "protocolVersion" | "serverVersion">,
	signal: AbortSignal,
): Promise<PluginCapabilities> {
	const model = await pluginPathAsync(context);
	if (model === undefined) {
		return MANUAL;
	}

	if (!context.seams.fileSystem.existsSync(model)) {
		if (isWsl(context.seams.host.platform, context.env)) {
			const reason = unverifiedInstaller(context, config, server.serverVersion);
			if (reason !== undefined) {
				return manual(context, reason);
			}

			return installWslPluginAsync(context, config, {
				prepare: (staged) => prepareModel(context, staged, server, signal),
				signal,
				target: model,
			});
		}

		await runRojoAsync(context, config, PLUGIN_INSTALL_ARGS);
		signal.throwIfAborted();
	}

	return prepareModel(context, model, server, signal);
}

function unverifiedInstaller(
	context: CommandContext,
	config: Pick<ResolvedConfig, "rojoAlias">,
	version: string,
): string | undefined {
	if (!WSL_INSTALLERS.has(version)) {
		return `Rojo ${version} plugin installation under WSL is not verified.`;
	}

	const invocation = rojoInvocation(context, config, PLUGIN_INSTALL_ARGS);
	return [".com", ".exe"].includes(path.extname(invocation.file).toLowerCase())
		? "The Windows Rojo installer is not verified with Linux staging paths."
		: undefined;
}

function manual(context: CommandContext, reason: string): PluginCapabilities {
	context.reporter.emit({
		message: `${reason} Auto-connect is off; connect to Rojo manually in Studio.`,
		type: "warning",
	});
	return MANUAL;
}

function readSources(context: CommandContext, model: string): Array<string> | undefined {
	try {
		return context.seams
			.native()
			.readModelScriptSources(model, [
				...SCRIPTS.map(({ name }) => ["Rojo", "Plugin", name]),
				["Rojo", "Plugin", "Config"],
			]);
	} catch (err) {
		manual(context, `Could not read the managed Rojo plugin: ${toForgeError(err).message}.`);
		return undefined;
	}
}

function checkProtocol(context: CommandContext, source: string, serverProtocol: number): boolean {
	const protocol = PROTOCOL.exec(source)?.[1];
	if (protocol === undefined) {
		manual(context, "Could not identify the managed Rojo plugin protocol.");
		return false;
	}

	if (Number(protocol) !== serverProtocol) {
		throw new ForgeError(
			"plugin_protocol_mismatch",
			`Rojo plugin protocol ${protocol} differs from server protocol ${serverProtocol}.`,
			{ hint: "Restore the plugin with the project's rojo plugin install." },
		);
	}

	return true;
}

function upstream(context: CommandContext): PluginCapabilities {
	context.reporter.emit({
		message:
			"The Rojo plugin handles launch markers upstream; confirm the sync in Studio if prompted. Forge cannot acknowledge its initial sync.",
		type: "warning",
	});
	return { autoConnect: false, source: "upstream", syncAcknowledgement: false };
}

function unrecognizedReason(context: CommandContext, model: string, serverVersion: string): string {
	let version: string;
	try {
		const [value] = context.seams.native().readModelStringValues(model, [["Rojo", "Version"]]);
		assert(value !== undefined);
		version = value.trim();
		assert(version !== "");
	} catch {
		return `The managed Rojo plugin does not match Rojo ${serverVersion}.`;
	}

	return version === serverVersion
		? "The managed Rojo plugin sources were changed by hand."
		: `The managed Rojo plugin is from Rojo ${version} and does not match Rojo ${serverVersion}.`;
}

function hasNewerPatch(context: CommandContext, sources: Array<string>): boolean {
	const newer = Math.max(...sources.map((source) => Number(MARK.exec(source)?.[1] ?? 0)));
	if (newer <= VERSION) {
		return false;
	}

	manual(
		context,
		`The managed Rojo plugin has a newer rbx-forge patch (${newer}). Update rbx-forge in this project.`,
	);
	return true;
}

function recognizes(
	{ hash, legacyHashes, source: original }: ScriptVariant,
	source: string,
): boolean {
	const mark = MARK.exec(source);
	if (mark === null) {
		return createHash("sha256").update(source).digest("hex") === hash;
	}

	const body = source.slice(mark[0].length);
	const version = Number(mark[1]);
	const legacyHash = legacyHashes[version] ?? hash;
	const isKnownBody =
		version === VERSION
			? body === original
			: createHash("sha256").update(body).digest("hex") === legacyHash;
	return mark[2] === hash && isKnownBody;
}

/**
 * The scripts to write for these sources, each from the variant of its stock.
 *
 * @param sources - The model's script bodies, in the order of `SCRIPTS`.
 * @returns The scripts, or undefined when forge does not know one of them.
 */
function patchedScripts(sources: Array<string>): Array<ModelScriptSource> | undefined {
	const patched: Array<ModelScriptSource> = [];
	for (const [index, { name, variants }] of SCRIPTS.entries()) {
		const source = sources[index];
		assert(source !== undefined);
		const variant = variants.find((candidate) => recognizes(candidate, source));
		if (variant === undefined) {
			return undefined;
		}

		patched.push({
			path: ["Rojo", "Plugin", name],
			source: `-- rbx-forge patch ${VERSION} stock ${variant.hash}\n${variant.source}`,
		});
	}

	return patched;
}

function decide(
	context: CommandContext,
	model: string,
	sources: Array<string>,
	{
		protocolVersion: serverProtocol,
		serverVersion,
	}: Pick<RojoServerInfo, "protocolVersion" | "serverVersion">,
): Array<ModelScriptSource> | PluginCapabilities {
	const [app, session, configSource] = sources;
	assert(app !== undefined);
	assert(session !== undefined);
	assert(configSource !== undefined);
	if (!checkProtocol(context, configSource, serverProtocol)) {
		return MANUAL;
	}

	if (app.includes("ROJO_OPEN_") && !MARK.test(app) && session.includes("expectedSessionId")) {
		return upstream(context);
	}

	if (hasNewerPatch(context, [app, session])) {
		return MANUAL;
	}

	const patched = patchedScripts(sources);
	if (patched === undefined) {
		return manual(
			context,
			`${unrecognizedReason(context, model, serverVersion)} Restore it with the project's rojo plugin install, then restart Studio.`,
		);
	}

	return [app, session].every((source) => Number(MARK.exec(source)?.[1]) === VERSION)
		? FORGE
		: patched;
}

function writeSources(
	context: CommandContext,
	model: string,
	patched: Array<ModelScriptSource>,
): void {
	try {
		context.seams.native().writeModelScriptSources(model, patched);
	} catch (err) {
		throw new ForgeError(
			"plugin_write_failed",
			`Could not patch the managed Rojo plugin: ${toForgeError(err).message}`,
			{ cause: err, hint: "Check permissions on RojoManagedPlugin.rbxm and retry." },
		);
	}
}

function prepareModel(
	context: CommandContext,
	model: string,
	server: Pick<RojoServerInfo, "protocolVersion" | "serverVersion">,
	signal: AbortSignal,
): PluginCapabilities {
	const sources = readSources(context, model);
	if (sources === undefined) {
		return MANUAL;
	}

	const decision = decide(context, model, sources, server);
	if (!Array.isArray(decision)) {
		return decision;
	}

	signal.throwIfAborted();
	writeSources(context, model, decision);
	return FORGE;
}

async function pluginPathAsync(context: CommandContext): Promise<string | undefined> {
	const folder = await context.seams.studioHost.pluginsFolderAsync(context.env);
	return folder === undefined ? undefined : path.join(folder, "RojoManagedPlugin.rbxm");
}
