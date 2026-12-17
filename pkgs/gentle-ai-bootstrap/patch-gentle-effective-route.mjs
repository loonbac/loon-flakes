import fs from "node:fs";
import path from "node:path";

const [packageRoot] = process.argv.slice(2);
if (!packageRoot) throw new Error("missing gentle-pi package root");

const packageJson = JSON.parse(fs.readFileSync(path.join(packageRoot, "package.json"), "utf8"));
if (packageJson.name !== "gentle-pi" || typeof packageJson.version !== "string") {
  throw new Error("gentle-pi effective-route patch: incompatible package.json");
}

const relativePath = "lib/agents-protocol.ts";
const target = path.join(packageRoot, relativePath);
let text = fs.readFileSync(target, "utf8");
const marker = "LOON_EFFECTIVE_ROUTE_PATCH_V4";
if (text.includes(marker)) process.exit(0);

const legacyUiRequest = '\t\tcase "extension_ui_request":\n'
  + '\t\t\treturn DIALOG_METHODS.has(String(event.method)) ? [{ type: TASK_EVENT.ASK, request: askRequest(event) }] : [];';
const rpcStatusRoute = '\t\tcase "extension_ui_request": {\n'
  + '\t\t\tif (event.method === "setStatus" && event.statusKey === "loon-effective-subagent-route") {\n'
  + '\t\t\t\tconst model = childMetadata(event.statusText, 161);\n'
  + '\t\t\t\treturn model.state === "observed" && model.value.includes("/")\n'
  + '\t\t\t\t\t? [{ type: TASK_EVENT.EFFECTIVE_ROUTE, model: model.value }] : [];\n'
  + '\t\t\t}\n'
  + '\t\t\treturn DIALOG_METHODS.has(String(event.method)) ? [{ type: TASK_EVENT.ASK, request: askRequest(event) }] : [];\n'
  + '\t\t}';

const modernUiRequest = '\t\tcase "extension_ui_request":\n'
  + '\t\t\tif (event.method === "notify" && typeof event.message === "string" && event.message.startsWith(MISSING_TOOLS_NOTE_PREFIX)) return [{ type: TASK_EVENT.NOTE, text: clean(event.message) }];\n'
  + '\t\t\treturn DIALOG_METHODS.has(String(event.method)) ? [{ type: TASK_EVENT.ASK, request: askRequest(event) }] : [];';
const modernRpcStatusRoute = '\t\tcase "extension_ui_request": {\n'
  + '\t\t\tif (event.method === "setStatus" && event.statusKey === "loon-effective-subagent-route") {\n'
  + '\t\t\t\tconst model = childMetadata(event.statusText, 161);\n'
  + '\t\t\t\treturn model.state === "observed" && model.value.includes("/")\n'
  + '\t\t\t\t\t? [{ type: TASK_EVENT.EFFECTIVE_ROUTE, model: model.value }] : [];\n'
  + '\t\t\t}\n'
  + '\t\t\tif (event.method === "notify" && typeof event.message === "string" && event.message.startsWith(MISSING_TOOLS_NOTE_PREFIX)) return [{ type: TASK_EVENT.NOTE, text: clean(event.message) }];\n'
  + '\t\t\treturn DIALOG_METHODS.has(String(event.method)) ? [{ type: TASK_EVENT.ASK, request: askRequest(event) }] : [];\n'
  + '\t\t}';

const v3Marker = "LOON_EFFECTIVE_ROUTE_PATCH_V3";
if (text.includes(v3Marker)) {
  text = text.replace(v3Marker, marker);
  if (text.includes(legacyUiRequest)) {
    text = text.replace(legacyUiRequest, rpcStatusRoute);
  } else if (text.includes(modernUiRequest)) {
    text = text.replace(modernUiRequest, modernRpcStatusRoute);
  }
  fs.writeFileSync(target, text);
  process.exit(0);
}

const v2Marker = "LOON_EFFECTIVE_ROUTE_PATCH_V2";
if (text.includes(v2Marker)) {
  text = text.replace(v2Marker, marker);
  if (text.includes(legacyUiRequest)) {
    text = text.replace(legacyUiRequest, rpcStatusRoute);
  } else if (text.includes(modernUiRequest)) {
    text = text.replace(modernUiRequest, modernRpcStatusRoute);
  }
  fs.writeFileSync(target, text);
  process.exit(0);
}

const v1Marker = "LOON_EFFECTIVE_ROUTE_PATCH_V1";
if (text.includes(v1Marker)) {
  text = text.replace(v1Marker, marker);
  const legacyThinking = '\t\tcase TASK_EVENT.EFFECTIVE_THINKING:\n'
    + '\t\t\treturn { ...resumed, thinking: event.thinking };';
  const effectiveThinking = '\t\tcase TASK_EVENT.EFFECTIVE_THINKING:\n'
    + '\t\t\t// Ignore the fallback extension restoring the launch effort after agent_end.\n'
    + '\t\t\treturn task.result === null && task.error === null\n'
    + '\t\t\t\t? { ...resumed, thinking: event.thinking } : resumed;';
  const count = text.split(legacyThinking).length - 1;
  if (count === 1) text = text.replace(legacyThinking, effectiveThinking);
  if (text.includes(legacyUiRequest)) {
    text = text.replace(legacyUiRequest, rpcStatusRoute);
  } else if (text.includes(modernUiRequest)) {
    text = text.replace(modernUiRequest, modernRpcStatusRoute);
  }
  fs.writeFileSync(target, text);
  process.exit(0);
}

function replaceOnce(from, to) {
  const count = text.split(from).length - 1;
  if (count !== 1) {
    throw new Error(
      "gentle-pi effective-route patch: expected one occurrence in "
      + relativePath + ", found " + count,
    );
  }
  text = text.replace(from, to);
}

replaceOnce(
  '\tRESPONSE_OBSERVATION: "response_observation",',
  '\tRESPONSE_OBSERVATION: "response_observation",\n'
    + '\t// ' + marker + ': observational route used only by the task card.\n'
    + '\tEFFECTIVE_ROUTE: "effective_route",\n'
    + '\tEFFECTIVE_THINKING: "effective_thinking",',
);
replaceOnce(
  'export interface ResponseObservationEvent { type: typeof TASK_EVENT.RESPONSE_OBSERVATION; observation: ChildResponseObservation }\n\nexport type TaskEvent = ResponseObservationEvent | TextEvent',
  'export interface ResponseObservationEvent { type: typeof TASK_EVENT.RESPONSE_OBSERVATION; observation: ChildResponseObservation }\n'
    + 'export interface EffectiveRouteEvent { type: typeof TASK_EVENT.EFFECTIVE_ROUTE; model: string }\n'
    + 'export interface EffectiveThinkingEvent { type: typeof TASK_EVENT.EFFECTIVE_THINKING; thinking: string }\n\n'
    + 'export type TaskEvent = EffectiveRouteEvent | EffectiveThinkingEvent | ResponseObservationEvent | TextEvent',
);
replaceOnce(
  'function childTokens(value: unknown): ChildTokenMeasurement {',
  'function effectiveRoute(message: Raw): string | undefined {\n'
    + '\tif (message.role !== "assistant") return undefined;\n'
    + '\tconst provider = childMetadata(message.provider, 32);\n'
    + '\tconst model = childMetadata(message.model, 128);\n'
    + '\treturn provider.state === "observed" && model.state === "observed"\n'
    + '\t\t? provider.value + "/" + model.value\n'
    + '\t\t: undefined;\n'
    + '}\n\n'
    + 'function childTokens(value: unknown): ChildTokenMeasurement {',
);
replaceOnce(
  '\tswitch (event.type) {\n\t\tcase "message_update": {',
  '\tswitch (event.type) {\n'
    + '\t\tcase "message_start": {\n'
    + '\t\t\tconst model = effectiveRoute((event.message as Raw | undefined) ?? {});\n'
    + '\t\t\treturn model ? [{ type: TASK_EVENT.EFFECTIVE_ROUTE, model }] : [];\n'
    + '\t\t}\n'
    + '\t\tcase "thinking_level_changed": {\n'
    + '\t\t\tconst thinking = clean(event.level);\n'
    + '\t\t\treturn ["off", "minimal", "low", "medium", "high", "xhigh", "max"].includes(thinking)\n'
    + '\t\t\t\t? [{ type: TASK_EVENT.EFFECTIVE_THINKING, thinking }] : [];\n'
    + '\t\t}\n'
    + '\t\tcase "message_update": {',
);
replaceOnce(
  '\t\t\tconst events: TaskEvent[] = [];\n\t\t\tif (usage) {',
  '\t\t\tconst events: TaskEvent[] = [];\n'
    + '\t\t\tconst model = effectiveRoute(message ?? {});\n'
    + '\t\t\tif (model) events.push({ type: TASK_EVENT.EFFECTIVE_ROUTE, model });\n'
    + '\t\t\tif (usage) {',
);
replaceOnce(
  '\t\tcase TASK_EVENT.USAGE:\n\t\t\treturn { ...resumed, tokens: task.tokens + event.tokens, cost: task.cost + event.cost };',
  '\t\tcase TASK_EVENT.USAGE:\n'
    + '\t\t\treturn { ...resumed, tokens: task.tokens + event.tokens, cost: task.cost + event.cost };\n'
    + '\t\tcase TASK_EVENT.EFFECTIVE_ROUTE:\n'
    + '\t\t\treturn { ...resumed, model: event.model };\n'
    + '\t\tcase TASK_EVENT.EFFECTIVE_THINKING:\n'
    + '\t\t\t// Ignore the fallback extension restoring the launch effort after agent_end.\n'
    + '\t\t\treturn task.result === null && task.error === null\n'
    + '\t\t\t\t? { ...resumed, thinking: event.thinking } : resumed;',
);
if (text.includes(modernUiRequest)) {
  replaceOnce(modernUiRequest, modernRpcStatusRoute);
} else {
  replaceOnce(legacyUiRequest, rpcStatusRoute);
}

fs.writeFileSync(target, text);
