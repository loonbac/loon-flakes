import fs from "node:fs";

// Pins the onboarding fields the owner asked for in
// ~/.pi/agent/natural-router/model-onboarding-v1.json. That file is written
// by loon-routing's provider sync, so this merge only patches providers that
// already exist, merges key-wise into effortFloors/coldStartModels (never
// clobbering other models), and only writes when something actually changed.
// A missing file is a no-op: loon-routing owns creating it.
const PINS = {
	fireworks: {
		billing: "SUBSCRIPTION",
		noHardQuotaWindow: true,
	},
	routerplus: {
		billing: "SUBSCRIPTION",
		noHardQuotaWindow: true,
		effortFloors: { "deepseek/deepseek-v4.1-flash-1214": "high" },
		coldStartModels: { "deepseek/deepseek-v4.1-flash-1214": ["high", "max"] },
	},
	"opencode-go": {
		effortFloors: { "deepseek-v4.1-flash": "high" },
		coldStartModels: { "muse-ember-1.1": ["medium", "high", "xhigh", "max"] },
	},
};

const [onboardingPath] = process.argv.slice(2);
if (!onboardingPath || !fs.existsSync(onboardingPath)) {
	console.log("gentle-ai-bootstrap: no onboarding file to pin; skipping");
	process.exit(0);
}

const onboarding = JSON.parse(fs.readFileSync(onboardingPath, "utf8"));
if (!onboarding.providers || typeof onboarding.providers !== "object") {
	console.log("gentle-ai-bootstrap: onboarding without providers; skipping");
	process.exit(0);
}

let changed = false;
for (const [provider, pins] of Object.entries(PINS)) {
	const entry = onboarding.providers[provider];
	if (!entry || typeof entry !== "object") continue;
	for (const [field, value] of Object.entries(pins)) {
		if (value && typeof value === "object" && !Array.isArray(value)) {
			entry[field] = { ...(entry[field] ?? {}), ...value };
		} else {
			entry[field] = value;
		}
	}
}

// Preserve the file's existing key order: loon-routing owns this JSON and
// re-sorting on every activation would churn its diffs for no semantic gain.
const next = `${JSON.stringify(onboarding, null, 2)}\n`;
const current = fs.readFileSync(onboardingPath, "utf8");
if (next === current) {
	console.log("gentle-ai-bootstrap: onboarding pins already applied");
	process.exit(0);
}

const mode = fs.statSync(onboardingPath).mode & 0o777;
const temporary = `${onboardingPath}.nix-tmp-${process.pid}`;
fs.writeFileSync(temporary, next, { mode });
fs.renameSync(temporary, onboardingPath);
fs.chmodSync(onboardingPath, mode);
console.log("gentle-ai-bootstrap: onboarding pins applied");
