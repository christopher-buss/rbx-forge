/** Current patch version, shared with the readable source distribution. */
export const VERSION = 8;

/**
 * Patched scripts, with the variants of each: the Rojo releases that changed
 * its stock source. A variant has the stock hash it replaces and the body hash
 * of each earlier patch version forge upgrades. The sources are in
 * `rojo-plugin/patched/<file>.lua`; Node loads this module without them.
 */
export const PATCHES = [
	{
		name: "App",
		variants: [
			{
				file: "App",
				hash: "f7facea2cd39479ede1349b0042633c8228b8a41d602831f1928a1e43f7b1f15",
				legacyHashes: {
					2: "6f2c0bc5ca581f2d0dd62da344fee033821a44ead7d55d800247f071f113bae9",
					3: "4000a9940ca1584d58cb9c748cec7084e818e2d5b17e99ebe11bd34584898c9f",
					4: "4000a9940ca1584d58cb9c748cec7084e818e2d5b17e99ebe11bd34584898c9f",
					5: "4000a9940ca1584d58cb9c748cec7084e818e2d5b17e99ebe11bd34584898c9f",
					6: "fdecaabe4b43aef354c25a15caae23a043aeb24fa3b42564d2d81d66dd8598cc",
					7: "055d86c0038f5845bf87773d8de3c1b1f7beeab7795ab8e1b1066c138d9fbc03",
				},
			},
		],
	},
	{
		name: "ServeSession",
		variants: [
			{
				file: "ServeSession",
				hash: "e7a8fe67a0ff8229d13680fedfec2228fc2d23561bf2a512d1032bb7517c111a",
				legacyHashes: {
					2: "0ae6058c41a198e5a5cee72918809e9f67733669732895e3fee208dd0f6e1318",
					3: "2ed6224bb7fc40c4daff5f4b06adf0c22e2b9e0314b5341a1d00e464a5cf2592",
					4: "0c20c88433f3eed71733e932634a1eb65918f885d0d0e6a03046cb4f27652c54",
					5: "5d4dc9019f23575822b813746456d7b199a4440fb9a7f8c9c8e3352198fc8be6",
					6: "5d4dc9019f23575822b813746456d7b199a4440fb9a7f8c9c8e3352198fc8be6",
					7: "5d4dc9019f23575822b813746456d7b199a4440fb9a7f8c9c8e3352198fc8be6",
				},
			},
			{
				file: "ServeSession-7.8.1",
				hash: "60a05d13b4147ec0115fb791480b007d7d75da291fc31d5a8620ea12c00379d7",
				legacyHashes: {},
			},
		],
	},
] as const;
