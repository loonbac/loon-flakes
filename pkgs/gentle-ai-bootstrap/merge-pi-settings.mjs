import fs from "node:fs";
import path from "node:path";

const [settingsPath, manifestPath, coreSourcesStatePath] = process.argv.slice(2);
const manifest = JSON.parse(fs.readFileSync(manifestPath, "utf8"));
const settings = fs.existsSync(settingsPath)
  ? JSON.parse(fs.readFileSync(settingsPath, "utf8"))
  : {};

// La configuración portable del flake es autoritativa. Credenciales,
// modelos descubiertos y sesiones viven en archivos separados.
const existingExtensions = Array.isArray(settings.extensions) ? settings.extensions : [];
Object.assign(settings, manifest.piSettings);
// Una entrada retirada tiene que desaparecer, no solo dejar de declararse:
// la unión conserva lo que escribió una activación anterior, así que se
// filtra después de unir.
const declaredExtensions = Array.isArray(manifest.piSettings?.extensions)
  ? manifest.piSettings.extensions
  : [];
// Una extensión declarada como archivo obtiene un store path nuevo cada vez
// que su contenido cambia, y la unión conservaría el anterior para siempre:
// la extensión se cargaría dos veces y el JSON crecería en cada activación.
// La identidad de una extensión gestionada es su nombre de archivo, no su hash.
// En el store el nombre lleva el hash delante (`<hash32>-file.ts`), así que se
// quita antes de comparar; sin eso, dos versiones nunca coinciden.
const managedName = (entry) => {
  const base = String(entry).split("/").pop() ?? "";
  return base.replace(/^[a-z0-9]{32}-/, "");
};
const declaredByBasename = new Map(
  declaredExtensions.map((entry) => [managedName(entry), entry]),
);
settings.extensions = Array.from(new Set([
  ...existingExtensions,
  ...declaredExtensions,
]))
  .filter((entry) => {
    const managed = declaredByBasename.get(managedName(entry));
    return managed === undefined || managed === entry;
  });

function packageName(spec) {
  const value = String(spec).replace(/^npm:/, "");
  if (value.startsWith("@")) {
    const slash = value.indexOf("/");
    const at = value.indexOf("@", slash);
    return at < 0 ? value : value.slice(0, at);
  }
  // A package can be kept in settings as a local path. Treat its final
  // path segment as the package name so a local checkout cannot coexist
  // with the Nix-managed npm package of the same name.
  const pathSegments = value.split("/").filter(Boolean);
  const packageSpec = value.includes("/") ? (pathSegments.at(-1) ?? value) : value;
  const at = packageSpec.indexOf("@");
  return at < 0 ? packageSpec : packageSpec.slice(0, at);
}

const managed = new Set(manifest.managedPiPackageNames);
const existing = Array.isArray(settings.packages) ? settings.packages : [];
const expandHome = (spec) => String(spec).replace(/^@HOME@/, process.env.HOME ?? "");
const sourceIdentity = (spec) => {
  const value = expandHome(spec);
  if (/^(npm:|git:|https?:|ssh:|git\+ssh:)/.test(value)) return value;
  return path.resolve(path.dirname(settingsPath), value);
};
const previousCoreSources = fs.existsSync(coreSourcesStatePath)
  ? Object.values(JSON.parse(fs.readFileSync(coreSourcesStatePath, "utf8")).packages ?? {})
      .map(expandHome)
  : [];
const desiredPackages = manifest.piPackages
  .map(expandHome)
  // Generated local packages are added on the second reconciliation after
  // their upstream npm package has been installed and cloned.
  .filter((spec) => !spec.startsWith("/") || fs.existsSync(spec));
const coreSourceIdentities = new Set(
  [...previousCoreSources, ...manifest.corePiPackages.map(({ source }) => source)]
    .map(sourceIdentity),
);
settings.packages = existing
  .filter((spec) => !managed.has(packageName(spec)))
  .filter((spec) => !coreSourceIdentities.has(sourceIdentity(spec)))
  .filter((spec) => !desiredPackages.includes(spec))
  .concat(desiredPackages);

const previous = fs.existsSync(settingsPath) ? fs.statSync(settingsPath) : null;
const mode = previous ? previous.mode & 0o777 : 0o644;
const temporary = `${settingsPath}.nix-tmp-${process.pid}`;
const sortKeys = (value) => {
  if (Array.isArray(value)) return value.map(sortKeys);
  if (value && typeof value === "object") {
    return Object.fromEntries(
      Object.keys(value).sort().map((key) => [key, sortKeys(value[key])]),
    );
  }
  return value;
};
fs.writeFileSync(temporary, `${JSON.stringify(sortKeys(settings), null, 2)}\n`, { mode });
fs.renameSync(temporary, settingsPath);
fs.chmodSync(settingsPath, mode);
