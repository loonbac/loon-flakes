import fs from "node:fs";
import path from "node:path";

const [packageJsonPath] = process.argv.slice(2);
const packageJson = fs.existsSync(packageJsonPath)
  ? JSON.parse(fs.readFileSync(packageJsonPath, "utf8"))
  : { name: "pi-extensions", private: true };

// npm 11 blocks lifecycle scripts until they are explicitly approved.
// gentle-pi's postinstall is the supported installer for its versioned,
// checksum-verified Gentle AI binary, so approve that package alone.
if (!packageJson.allowScripts || typeof packageJson.allowScripts !== "object" || Array.isArray(packageJson.allowScripts)) {
  packageJson.allowScripts = {};
}
packageJson.allowScripts["gentle-pi"] = true;

fs.mkdirSync(path.dirname(packageJsonPath), { recursive: true });
const temporary = `${packageJsonPath}.nix-tmp-${process.pid}`;
fs.writeFileSync(temporary, `${JSON.stringify(packageJson, null, 2)}\n`, { mode: 0o644 });
fs.renameSync(temporary, packageJsonPath);
