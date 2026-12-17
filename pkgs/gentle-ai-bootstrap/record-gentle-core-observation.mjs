import fs from "node:fs";

const [
  outputPath,
  declaredPath,
  gentlePiRoot,
  engramRequestPath,
  engramResolvedPath,
  gentleAiVersion,
  engramVersion,
] = process.argv.slice(2);

const readLine = (file) => fs.existsSync(file) ? fs.readFileSync(file, "utf8").trim() : null;
const gentlePiPackage = JSON.parse(fs.readFileSync(`${gentlePiRoot}/package.json`, "utf8"));
const observation = {
  schema: "loon.gentle-core-observed/v1",
  observedAt: new Date().toISOString(),
  declared: JSON.parse(fs.readFileSync(declaredPath, "utf8")),
  installed: {
    gentlePi: {
      version: gentlePiPackage.version,
      packageRoot: gentlePiRoot,
    },
    gentleAi: { version: gentleAiVersion },
    engram: {
      version: engramVersion,
      request: readLine(engramRequestPath),
      resolved: readLine(engramResolvedPath),
    },
  },
};

const temporary = `${outputPath}.tmp-${process.pid}`;
fs.writeFileSync(temporary, `${JSON.stringify(observation, null, 2)}\n`, { mode: 0o600 });
fs.renameSync(temporary, outputPath);
fs.chmodSync(outputPath, 0o600);
