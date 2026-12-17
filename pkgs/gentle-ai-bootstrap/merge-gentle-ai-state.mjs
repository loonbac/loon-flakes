import fs from "node:fs";

const [statePath] = process.argv.slice(2);
const state = fs.existsSync(statePath)
  ? JSON.parse(fs.readFileSync(statePath, "utf8"))
  : {};

for (const key of ["installed_agents", "components"]) {
  const wanted = key === "installed_agents" ? ["pi"] : ["engram"];
  const current = Array.isArray(state[key]) ? state[key] : [];
  state[key] = [...new Set([...current, ...wanted])];
}
state.selection_configured = true;
state.preset = "full-gentleman";
state.community_tools_configured = true;
state.persona = "gentleman";

const previous = fs.existsSync(statePath) ? fs.statSync(statePath) : null;
const mode = previous ? previous.mode & 0o777 : 0o600;
const temporary = `${statePath}.nix-tmp-${process.pid}`;
fs.writeFileSync(temporary, `${JSON.stringify(state, null, 2)}\n`, { mode });
fs.renameSync(temporary, statePath);
fs.chmodSync(statePath, mode);
