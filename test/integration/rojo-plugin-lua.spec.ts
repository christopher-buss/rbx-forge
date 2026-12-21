import { execFileSync } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import os from "node:os";
import path from "node:path";
import { describe, it } from "vitest";

import { patchedScripts } from "../helpers/rojo-stock.ts";

describe("shipped Rojo plugin Lua", () => {
	it.for(["7.7.1", "7.8.1"] as const)(
		"should enforce launch identity, reconnect safely, and scope readiness to the original session with Rojo %s",
		(release, { expect, onTestFinished }) => {
			expect.assertions(2);

			const directory = mkdtempSync(path.join(os.tmpdir(), "forge-plugin-lua-"));
			onTestFinished(() => {
				rmSync(directory, { force: true, recursive: true });
			});
			let harness = readFileSync(
				path.join(import.meta.dirname, "../fixtures/rojo-plugin-harness.luau"),
				"utf8",
			);
			const placeholders: Record<string, string> = {
				App: "__APP_SOURCE__",
				ServeSession: "__SESSION_SOURCE__",
			};
			for (const { name, source } of patchedScripts(release)) {
				harness = harness.replace(placeholders[name]!, () => source);
			}

			const file = path.join(directory, "plugin.luau");
			writeFileSync(file, harness);

			const output = execFileSync("luau", [file], { encoding: "utf8", windowsHide: true });

			expect(output).toContain("PASS: full shipped App/ServeSession");
			expect(output.includes("PASS: place change")).toBe(release === "7.8.1");
		},
	);
});
