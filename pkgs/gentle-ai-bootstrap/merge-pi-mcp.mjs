import fs from "node:fs";

const [targetPath, catalogPath, nodejsPath, mcpOnDemandPath] = process.argv.slice(2);
const readJson = (file, fallback) => {
  if (!file || !fs.existsSync(file)) return fallback;
  try { return JSON.parse(fs.readFileSync(file, "utf8")); }
  catch (error) {
    console.error(`gentle-ai-bootstrap: ignorando JSON inválido en ${file}: ${error.message}`);
    return fallback;
  }
};
const catalog = readJson(catalogPath, {});
const expand = (value) => {
  if (typeof value === "string") {
    return value
      .replaceAll("@NODEJS@", nodejsPath)
      .replaceAll("@MCP_ON_DEMAND@", mcpOnDemandPath);
  }
  if (Array.isArray(value)) return value.map(expand);
  if (value && typeof value === "object") {
    return Object.fromEntries(Object.entries(value).map(([k, v]) => [k, expand(v)]));
  }
  return value;
};
const current = readJson(targetPath, {});
const servers = {
  ...(current.mcpServers && typeof current.mcpServers === "object" ? current.mcpServers : {}),
  ...(catalog.mcpServers && typeof catalog.mcpServers === "object" ? expand(catalog.mcpServers) : {}),
};
const next = { ...current, mcpServers: servers };
const mode = 0o600;
const temporary = `${targetPath}.nix-tmp-${process.pid}`;
fs.mkdirSync(targetPath.replace(/\/[^/]+$/, ""), { recursive: true });
fs.writeFileSync(temporary, `${JSON.stringify(next, null, 2)}\n`, { mode });
fs.renameSync(temporary, targetPath);
