import fs from "node:fs";

const [modelsPath, manifestPath, catalogPath] = process.argv.slice(2);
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
const models = readJson(modelsPath, {});

if (!models.providers || typeof models.providers !== "object" || Array.isArray(models.providers)) {
  models.providers = {};
}
Object.assign(models.providers, manifest.piModelProviders, catalog.piModelProviders ?? {});

const previous = fs.existsSync(modelsPath) ? fs.statSync(modelsPath) : null;
const mode = previous ? previous.mode & 0o777 : 0o600;
const temporary = `${modelsPath}.nix-tmp-${process.pid}`;
const sortKeys = (value) => {
  if (Array.isArray(value)) return value.map(sortKeys);
  if (value && typeof value === "object") {
    return Object.fromEntries(
      Object.keys(value).sort().map((key) => [key, sortKeys(value[key])]),
    );
  }
  return value;
};
fs.writeFileSync(temporary, `${JSON.stringify(sortKeys(models), null, 2)}\n`, { mode });
fs.renameSync(temporary, modelsPath);
fs.chmodSync(modelsPath, mode);
