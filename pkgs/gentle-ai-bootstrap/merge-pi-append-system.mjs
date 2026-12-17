import fs from "node:fs";

const [targetPath, extraPath, routingPath, statePath] = process.argv.slice(2);
const begin = "<!-- nixos:pi-portable-instructions -->";
const end = "<!-- /nixos:pi-portable-instructions -->";
const routingBegin = "<!-- gentle-ai:agent-routing -->";
const routingEnd = "<!-- /gentle-ai:agent-routing -->";
const extra = fs.readFileSync(extraPath, "utf8").trim();
const routing = fs.readFileSync(routingPath, "utf8").trim();
const state = fs.existsSync(statePath)
  ? JSON.parse(fs.readFileSync(statePath, "utf8"))
  : {};
let content = fs.existsSync(targetPath) ? fs.readFileSync(targetPath, "utf8") : "";

content = content.replace(new RegExp(`\\n?${begin}[\\s\\S]*?${end}\\n?`, "g"), "\n");
content = content.replace(
  new RegExp(`\\n?${routingBegin}[\\s\\S]*?${routingEnd}\\n?`, "g"),
  "\n",
);
const legacyHeading = content.indexOf("\n## Investigación web\n");
if (legacyHeading >= 0) content = content.slice(0, legacyHeading);
content = content.trimEnd();

const blocks = [];
if (state.rdd_mode === "on") {
  blocks.push(`${routingBegin}\n${routing}\n${routingEnd}`);
}
blocks.push(`${begin}\n${extra}\n${end}`);
const managed = blocks.join("\n\n");
fs.writeFileSync(targetPath, `${content ? `${content}\n\n` : ""}${managed}\n`, { mode: 0o644 });
