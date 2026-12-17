import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";

const [agentDir, manifestPath, catalogPath] = process.argv.slice(2);
const manifest = JSON.parse(fs.readFileSync(manifestPath, "utf8"));
const readJson = (file, fallback) => {
  if (!file || !fs.existsSync(file)) return fallback;
  try { return JSON.parse(fs.readFileSync(file, "utf8")); }
  catch (error) {
    console.error(`gentle-ai-bootstrap: ignorando JSON inválido en ${file}: ${error.message}`);
    return fallback;
  }
};
const catalog = readJson(catalogPath, {});
const profiles = { ...(manifest.subagentModelProfiles ?? {}), ...(catalog.subagentModelProfiles ?? {}) };
const gentleProfiles = Object.fromEntries(
  Object.entries(profiles).map(([name, profile]) => [name, { model: profile.model, thinking: profile.effort }]),
);
const configPath = path.join(agentDir, "subagents.json");

function writeJson(targetPath, value) {
  fs.mkdirSync(path.dirname(targetPath), { recursive: true });
  const temporary = `${targetPath}.nix-tmp-${process.pid}`;
  fs.writeFileSync(temporary, `${JSON.stringify(value, null, 2)}\n`, { mode: 0o644 });
  fs.renameSync(temporary, targetPath);
  fs.chmodSync(targetPath, 0o644);
}

writeJson(configPath, { model_profiles: profiles });
writeJson(path.join(agentDir, "gentle-fallbacks.json"), manifest.gentleFallbacks);

const gentleDir = path.join(path.dirname(agentDir), "gentle-ai");
writeJson(path.join(gentleDir, "models.json"), gentleProfiles);
writeJson(
  path.join(gentleDir, "background-subagents.json"),
  manifest.gentlePortableConfig.backgroundSubagents,
);
writeJson(path.join(gentleDir, "banner.json"), manifest.gentlePortableConfig.banner);
writeJson(path.join(gentleDir, "persona.json"), manifest.gentlePortableConfig.persona);

// Every agent is visited, not only those with a profile. When the map is empty there are
// no entries to iterate, so a model pin left by an earlier activation would survive and
// keep routing the agent — the file would look dynamic while the frontmatter still
// decided. Stripping unconditionally makes "no entry" mean "no pin", which is what lets
// the router be the selector.
const agentsDirectory = path.join(agentDir, "agents");
for (const entry of fs.readdirSync(agentsDirectory, { withFileTypes: true })) {
  if (!entry.isFile() || !entry.name.endsWith(".md")) continue;
  const agentPath = path.join(agentsDirectory, entry.name);
  const lines = fs.readFileSync(agentPath, "utf8").split("\n");
  const closing = lines.indexOf("---", 1);
  if (lines[0] !== "---" || closing < 0) continue;

  const frontmatter = lines
    .slice(1, closing)
    .filter((line) => !/^(model|thinking):/.test(line));
  const profile = profiles[entry.name.replace(/\.md$/, "")];
  if (profile) {
    const description = frontmatter.findIndex((line) => line.startsWith("description:"));
    const insertion = description < 0 ? frontmatter.length : description + 1;
    frontmatter.splice(
      insertion,
      0,
      `model: ${profile.model}`,
      `thinking: ${profile.effort}`,
    );
  }

  const updated = ["---", ...frontmatter, "---", ...lines.slice(closing + 1)].join("\n");
  fs.writeFileSync(agentPath, updated, { mode: 0o644 });
}

// gentle-pi uses this manifest to distinguish its managed assets from
// user-created files. Record the final contents after adding model routes.
const managedAssets = {};
for (const relativeDir of ["agents", "chains", "gentle-ai/support"]) {
  const directory = path.join(agentDir, relativeDir);
  if (!fs.existsSync(directory)) continue;
  for (const entry of fs.readdirSync(directory, { withFileTypes: true })) {
    if (!entry.isFile() || !entry.name.endsWith(".md")) continue;
    if (relativeDir === "agents" && entry.name === "pi-btw.md") continue;
    const relativePath = path.posix.join(relativeDir, entry.name);
    const contents = fs.readFileSync(path.join(directory, entry.name));
    managedAssets[relativePath] = crypto.createHash("sha256").update(contents).digest("hex");
  }
}
writeJson(
  path.join(agentDir, "gentle-ai", "managed-assets.json"),
  { schemaVersion: 1, assets: managedAssets },
);
