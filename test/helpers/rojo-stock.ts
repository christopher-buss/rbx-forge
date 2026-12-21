import assert from "node:assert/strict";

import type { ScriptVariant } from "../../src/studio/rojo-plugin.ts";
import { SCRIPTS } from "../../src/studio/rojo-plugin.ts";
import App from "../../src/studio/rojo-plugin/stock/App.lua";
import ServeSession781 from "../../src/studio/rojo-plugin/stock/ServeSession-7.8.1.lua";
import ServeSession from "../../src/studio/rojo-plugin/stock/ServeSession.lua";

/** Stock Rojo plugin sources that forge recognizes and patches. */
export const stock = { App, ServeSession };

/** The stock sources of Rojo 7.8.1, which has the same `App`. */
export const stock781 = { App, ServeSession: ServeSession781 };

/**
 * The scripts forge writes into the plugin of a Rojo release.
 *
 * @param release - The release the plugin comes from.
 * @returns Each script's name with its patched variant.
 */
export function patchedScripts(
	release: "7.7.1" | "7.8.1" = "7.7.1",
): Array<ScriptVariant & { name: string }> {
	return SCRIPTS.map(({ name, variants }) => {
		const variant = variants.at(release === "7.8.1" ? -1 : 0);
		assert(variant !== undefined);
		const { hash, legacyHashes, source } = variant;
		return { name, hash, legacyHashes, source };
	});
}
