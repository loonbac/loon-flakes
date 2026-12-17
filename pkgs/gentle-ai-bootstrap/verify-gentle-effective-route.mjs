import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";

const [packageRoot] = process.argv.slice(2);
const source = fs.readFileSync(path.join(packageRoot, "lib", "agents-protocol.ts"), "utf8");
for (const expected of [
  "LOON_EFFECTIVE_ROUTE_PATCH_V4",
  'EFFECTIVE_ROUTE: "effective_route"',
  'EFFECTIVE_THINKING: "effective_thinking"',
  'case "message_start"',
  'case "thinking_level_changed"',
  'event.statusKey === "loon-effective-subagent-route"',
  "model: event.model",
  "task.result === null && task.error === null",
]) assert.ok(source.includes(expected), "missing effective-route patch fragment: " + expected);
