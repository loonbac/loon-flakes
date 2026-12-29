import fs from "node:fs";

// Pins the onboarding fields the owner asked for in
// ~/.pi/agent/natural-router/model-onboarding-v1.json. That file is written
// by loon-routing's provider sync, so this merge only patches providers that
// already exist, merges key-wise into effortFloors/coldStartModels (never
// clobbering other models), and only writes when something actually changed.
// A missing file is a no-op: loon-routing owns creating it.
const PINS = {
	fireworks: {
		// Nexus plan ended (402 billing_error, 2026-12-29): keep fireworks out
		// of routing until renewed. The rest of this pin stays intact so
		// re-enabling is flipping this one field back.
		enabled: false,
		billing: "SUBSCRIPTION",
		noHardQuotaWindow: true,
		// No cold start below the effort floor: every fireworks router model
		// floors at 'high', so 'off'/'low' cold starts contradict the floor.
		effortFloors: {
			"accounts/fireworks/routers/deepseek-v4p1-flash-1214-ultrafast": "high",
			"accounts/fireworks/routers/glm-5p3-flash-ultrafast": "high",
			"accounts/fireworks/routers/kimi-k3p1-pro-ultrafast": "high",
		},
		coldStartModels: {
			"accounts/fireworks/routers/deepseek-v4p1-flash-1214-ultrafast": ["high", "max"],
			"accounts/fireworks/routers/glm-5p3-flash-ultrafast": ["high", "max"],
			"accounts/fireworks/routers/kimi-k3p1-pro-ultrafast": ["high", "max"],
		},
	},
	routerplus: {
		billing: "SUBSCRIPTION",
		noHardQuotaWindow: true,
		effortFloors: { "deepseek/deepseek-v4.1-flash-1214": "high" },
		coldStartModels: { "deepseek/deepseek-v4.1-flash-1214": ["high", "max"] },
	},
	"opencode-go": {
		effortFloors: { "deepseek-v4.1-flash": "high", "muse-ember-1.1": "high", "hy4-flash": "high" },
		coldStartModels: { "muse-ember-1.1": ["high", "xhigh", "max"] },
	},
};

// Top-level served-build declarations, merged key-wise (never clobbering
// entries loon-routing owns). Both flash generations resolve to the same
// canonical model but are served as the 1017 build, so routerplus and
// fireworks 1214 routes are measured on the same build as opencode-go's
// deepseek-v4.1-flash instead of sitting in MEASURED_PLAUSIBLE.
const DECLARED_SERVED_BUILDS = {
	"deepseek-v4-1-flash": "deepseek-v4-1-flash-1017",
	"deepseek-v4-1-flash-1214": "deepseek-v4-1-flash-1017",
};

const [onboardingPath] = process.argv.slice(2);
if (!onboardingPath || !fs.existsSync(onboardingPath)) {
	console.log("gentle-ai-bootstrap: no onboarding file to pin; skipping");
	process.exit(0);
}

let onboarding;
try {
	onboarding = JSON.parse(fs.readFileSync(onboardingPath, "utf8"));
} catch (error) {
	// A truncated/corrupt file must never abort activation: skip pinning and
	// leave the owner's file untouched (same posture as merge-pi-models.mjs).
	console.error(`gentle-ai-bootstrap: ignorando onboarding inválido en ${onboardingPath}: ${error.message}`);
	process.exit(0);
}
if (!onboarding || typeof onboarding !== "object" || Array.isArray(onboarding) ||
    !onboarding.providers || typeof onboarding.providers !== "object") {
	console.log("gentle-ai-bootstrap: onboarding without providers; skipping");
	process.exit(0);
}

const before = JSON.stringify(onboarding);
let pinnedAny = false;
const declared = (onboarding.declaredServedBuilds && typeof onboarding.declaredServedBuilds === "object" && !Array.isArray(onboarding.declaredServedBuilds))
	? onboarding.declaredServedBuilds
	: {};
for (const [key, value] of Object.entries(DECLARED_SERVED_BUILDS)) {
	if (declared[key] !== value) {
		declared[key] = value;
		pinnedAny = true;
	}
}
onboarding.declaredServedBuilds = declared;
for (const [provider, pins] of Object.entries(PINS)) {
	const entry = onboarding.providers[provider];
	if (!entry || typeof entry !== "object") continue;
	pinnedAny = true;
	for (const [field, value] of Object.entries(pins)) {
		if (value && typeof value === "object" && !Array.isArray(value)) {
			entry[field] = { ...(entry[field] ?? {}), ...value };
		} else {
			entry[field] = value;
		}
	}
}
if (!pinnedAny) {
	console.log("gentle-ai-bootstrap: no pinned providers present yet; skipping");
	process.exit(0);
}
if (JSON.stringify(onboarding) === before) {
	console.log("gentle-ai-bootstrap: onboarding pins already applied");
	process.exit(0);
}

// Preserve the file's existing key order: loon-routing owns this JSON and
// re-sorting on every activation would churn its diffs for no semantic gain.
const next = `${JSON.stringify(onboarding, null, 2)}\n`;
// Write through the real path so a symlinked onboarding file keeps pointing
// at its target instead of being silently replaced by a regular file.
const targetPath = fs.realpathSync(onboardingPath);
const mode = fs.statSync(targetPath).mode & 0o777;
const temporary = `${targetPath}.nix-tmp-${process.pid}`;
fs.writeFileSync(temporary, next, { mode });
fs.renameSync(temporary, targetPath);
fs.chmodSync(targetPath, mode);
console.log("gentle-ai-bootstrap: onboarding pins applied");
