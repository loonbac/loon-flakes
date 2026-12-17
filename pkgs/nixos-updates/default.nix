# Comando custom `nixos-updates`: comprueba y muestra las actualizaciones de
# paquetes disponibles entre la configuración actual de NixOS y remote nixpkgs,
# y si lo anunciado se puede aplicar ya sin compilar nada de nixpkgs.
{ pkgs, lib }:

let
  # Analizador compartido por `gate` y `check`: lee un dry-run y decide qué de
  # lo que habría que construir bloquea la actualización.
  #   python3 <gateScript> analyze <workdir> <dry-run.txt> <cache-dir>
  # Salida: 0 = aplicable, 3 = faltan binarios publicados, 2 = análisis fallido.
  gateScript = pkgs.writeText "nixos-updates-gate.py" ''
import concurrent.futures
import json
import os
import re
import subprocess
import sys
import time

CACHE = "https://cache.nixos.org"
BATCH = 60
WORKERS = 8
RETRIES = 2
SHOWN = 10

# Lo que NixOS fabrica para ESTA máquina: /etc, unidades, sudoers, reglas,
# initrd, activación y las completions de fish por paquete. Depende de esta
# configuración, así que no existe en ninguna cache y se genera en segundos.
PLUMBING = [
    r"^cargo-package-", r"^crate-", r"-vendor-dir", r"_fish-completions",
    r"^Cargo\.", r"^X-",
    r"^(etc|sudoers|unit-|system-path|user-units|activation|switch-to-configuration)",
    r"^(zram-generator\.conf|zswap|nvidia-|nixos-system|passwd|group|nixos-)",
    r"-rules\.drv$", r"(\.conf|\.settings|-conf|-settings)\.drv$", r"-nixos\.rules$",
    r"^(activate|boot\.json|man-paths|hwdb|firmware|dbus-1|ensure-all-wrappers|shutdown-ramfs|issue|initrd-|nixos-version|nixos-help|X-Restart-Triggers-)",
    r"^(system-(units|generators|shutdown|path)|user-(units|generators))",
    # Generados por NixOS en cada maquina (nunca se publican en cache.nixos.org).
    r"^(ensure-wrapper-integrity|graphics-drivers|graphics-drivers-32bit|set-environment|tmpfiles\.d|ld-library-path|ldconfig|nix-daemon|nsswitch\.conf|fonts\.conf|ssl-certs)($|\.drv$)",
    r"^security-wrapper-",
]

# Propios, unfree (Hydra no los construye) y flakes externos sin cache pública.
# Se comparan contra el nombre de la DERIVACIÓN, no del paquete: varios crean
# derivaciones intermedias (`*-unwrapped-*`, `*.tar.xz`). Ojo:
# linux-*-modules y rustc-* no van aquí; deben seguir bloqueando (Hydra los
# publica con retraso).
THIRD_PARTY = [
    r"antigravity", r"^loon-", r"^loon$",
    r"veadotube-mini", r"^obs-", r"^wrapped-obs-",
    r"newtab-dashboard", r"^gentle-", r"^engram", r"^pi-", r"^pi$", r"cline",
    r"better-claude", r"^helium",
    r"equibop", r"pear-desktop", r"cargo-target-cache", r"anydesk",
    r"google-chrome", r"^port-", r"lanzaboote", r"lzbt", r"^steam",
    r"win11osx-cursor", r"mpv-with-scripts",
    # Propios/derivados: kernel CachyOS-EAC y sus modulos, libfunnel propio de
    # veadotube-mini, y nwg-displays (lo sobreescribimos en niri/default.nix).
    r"^linux-cachyos-eac", r"^libfunnel", r"^nwg-displays",
]

TRANSIENT = re.compile(
    r"\b(429|500|502|503|504)\b|timed? ?out|could not resolve|couldn't resolve"
    r"|connection (refused|reset)|unable to download", re.I)
NOT_PUBLISHED = re.compile(r"is not valid|don't know how to build", re.I)


def name_of(path):
    """Nombre sin el hash del store: 'hash-port-0.1.10.drv' -> 'port-0.1.10.drv'."""
    return re.sub(r"^[0-9a-z]{32}-", "", path.rsplit("/", 1)[-1])


def label(path):
    name = name_of(path)
    return name[:-4] if name.endswith(".drv") else name


def parse_dry_run(text):
    built, fetched, cur = [], [], None
    for line in text.splitlines():
        stripped = line.strip()
        # Nix usa la forma singular ("this derivation will be built") con un solo
        # elemento; ignorarla dejaría pasar una actualización sin medir.
        if line.startswith(("these ", "this ")) and ("will be built" in line or "will be fetched" in line):
            cur = "built" if "will be built" in line else "fetched"
            continue
        if cur and stripped.startswith("/nix/store/"):
            (built if cur == "built" else fetched).append(stripped)
        elif cur and stripped and not line.startswith("  "):
            cur = None
    return built, fetched


def own_packages(work):
    """Paquetes exportados por el flake y carpetas de pkgs/: solo los construye esta máquina."""
    names = set()
    try:
        probe = subprocess.run(
            ["nix", "eval", "--json", "--apply", "builtins.attrNames",
             work + "#packages.x86_64-linux"],
            capture_output=True, text=True, timeout=300)
        if probe.returncode == 0:
            names.update(json.loads(probe.stdout))
    except (OSError, ValueError, subprocess.TimeoutExpired):
        pass
    pkgs_dir = os.path.join(work, "pkgs")
    if os.path.isdir(pkgs_dir):
        names.update(entry for entry in os.listdir(pkgs_dir)
                     if os.path.isdir(os.path.join(pkgs_dir, entry)))
    return names


def allow_patterns():
    allow_file = os.path.expanduser("~/.config/nixos-updates-gate-allow")
    if not os.path.exists(allow_file):
        return []
    with open(allow_file) as handle:
        return [l.strip() for l in handle
                if l.strip() and not l.strip().startswith("#")]


def is_local(path, patterns, own):
    name = name_of(path)
    if any(re.search(pattern, name) for pattern in patterns):
        return True
    base = label(path)
    return any(base == package or base.startswith(package + "-") for package in own)


def show_derivations(derivations):
    """Una llamada a `nix derivation show` por lote, en vez de una por derivación."""
    nodes = {}
    for start in range(0, len(derivations), BATCH):
        batch = derivations[start:start + BATCH]
        result = subprocess.run(["nix", "derivation", "show", *batch],
                                capture_output=True, text=True, timeout=600)
        if result.returncode != 0:
            raise RuntimeError(result.stderr.strip()[-500:])
        data = json.loads(result.stdout)
        nodes.update(data.get("derivations", data))
    found = {}
    for derivation in derivations:
        node = nodes.get(derivation) or nodes.get(derivation.rsplit("/", 1)[-1])
        if node is None:
            raise RuntimeError("sin datos de " + derivation)
        found[derivation] = node
    return found


def is_download(node):
    outputs = node.get("outputs") or {}
    return node.get("builder") == "builtin:fetchurl" or any(
        output.get("hash") for output in outputs.values())


def output_paths(node):
    paths = []
    for output in (node.get("outputs") or {}).values():
        path = output.get("path", "")
        if path:
            paths.append(path if path.startswith("/nix/store/") else "/nix/store/" + path)
    return paths


def probe(path):
    """True publicada, False no publicada, None sin respuesta clara del cache."""
    for attempt in range(RETRIES + 1):
        try:
            result = subprocess.run(["nix", "path-info", "--store", CACHE, path],
                                    capture_output=True, text=True, timeout=60)
        except subprocess.TimeoutExpired:
            result = None
        if result is not None:
            if result.returncode == 0:
                return True
            if NOT_PUBLISHED.search(result.stderr) and not TRANSIENT.search(result.stderr):
                return False
        if attempt < RETRIES:
            time.sleep(2 * (attempt + 1))
    return None


def verdict(node):
    """Necesita todas las salidas publicadas.

    La derivación aparece en el dry-run justamente porque le falta al menos una
    de las salidas que el sistema necesita; con una sola publicada el gate
    prometería una descarga que no existe y la actualización compilaría.
    """
    answers = []
    for path in output_paths(node):
        answer = probe(path)
        if answer is False:
            return False
        answers.append(answer)
    return True if answers and all(a is True for a in answers) else None


def analyze(work, dry_path, cache_dir):
    with open(dry_path, errors="replace") as handle:
        built, fetched = parse_dry_run(handle.read())

    nodes = show_derivations(built)
    patterns = allow_patterns() + PLUMBING + THIRD_PARTY
    own = own_packages(work)

    downloads, local, candidates = [], [], []
    for derivation in built:
        node = nodes[derivation]
        if is_download(node):
            downloads.append(derivation)
        elif is_local(derivation, patterns, own):
            local.append(derivation)
        else:
            candidates.append(derivation)

    cached, missing, unverified = [], [], []
    with concurrent.futures.ThreadPoolExecutor(max_workers=WORKERS) as pool:
        pending = {pool.submit(verdict, nodes[d]): d for d in candidates}
        for future in concurrent.futures.as_completed(pending):
            derivation = pending[future]
            try:
                answer = future.result()
            except Exception:
                answer = None
            if answer:
                cached.append(derivation)
            else:
                missing.append(derivation)
                if answer is None:
                    unverified.append(derivation)

    blockers = sorted(label(d) for d in missing)
    state = "BLOCKED" if missing else "READY"
    report = [
        "gate: " + state,
        "  descargas (FOD)                  : " + str(len(downloads)),
        "  descargables del cache           : " + str(len(cached) + len(fetched)),
        "  generados aqui (config/propios)  : " + str(len(local)),
        "  compilaciones reales             : " + str(len(missing)),
    ]
    if unverified:
        report.append("    sin respuesta del cache        : " + str(len(unverified)))
    if blockers:
        report.append("  falta binario publicado para:")
        report.extend("    " + name for name in blockers[:SHOWN])
        if len(blockers) > SHOWN:
            report.append("    ... y " + str(len(blockers) - SHOWN) + " mas")
    report_text = "\n".join(report) + "\n"

    gate = {
        "state": state,
        "counts": {
            "downloads": len(downloads),
            "cached": len(cached) + len(fetched),
            "local": len(local),
            "missing": len(missing),
        },
        "unverified": len(unverified),
        "blockers": blockers,
        "checked": int(time.time()),
    }
    for name, content in (("gate.txt", report_text),
                          ("gate.json", json.dumps(gate, indent=2) + "\n")):
        target = os.path.join(cache_dir, name)
        temporary = os.path.join(cache_dir, ".%s.%d.tmp" % (name, os.getpid()))
        with open(temporary, "w") as handle:
            handle.write(content)
        os.replace(temporary, target)

    print(report_text)
    return 3 if missing else 0


def main():
    if len(sys.argv) != 5 or sys.argv[1] != "analyze":
        print("Uso: nixos-updates-gate.py analyze <workdir> <dry-run.txt> <cache-dir>",
              file=sys.stderr)
        sys.exit(2)
    try:
        code = analyze(*sys.argv[2:5])
    except Exception as error:
        print("gate: no se pudo analizar el dry-run: %s" % error, file=sys.stderr)
        sys.exit(2)
    sys.exit(code)


if __name__ == "__main__":
    main()
'';

  manifestExpression = pkgs.writeText "nixos-updates-manifest.nix" ''
    packages:
    builtins.map
      (package:
        let
          parsed = builtins.parseDrvName package.name;
        in
        {
          name = package.pname or parsed.name;
          version = package.version or parsed.version;
        })
      packages
  '';

  appsRegistry = ./apps.json;

  pythonScript = pkgs.writeText "nixos-updates-formatter.py" ''
import io
import json
import os
import sys
import time
from pathlib import Path

COMMON_NAMES = {
    "firefox": "Firefox",
    "ghostty": "Ghostty",
    "neovim": "Neovim",
    "fish": "Fish",
    "openssh": "OpenSSH",
    "openssl": "OpenSSL",
    "obs-studio": "OBS Studio",
    "antigravity": "Antigravity",
    "antigravity-cli": "Antigravity CLI",
    "google-antigravity-cli": "Antigravity CLI",
    "vlc": "VLC",
    "cargo": "Cargo",
    "rustc": "Rustc",
    "go": "Go",
    "nodejs": "Node.js",
    "pnpm": "pnpm",
    "python3": "Python 3",
    "git": "Git",
    "gh": "GitHub CLI",
    "tailscale": "Tailscale",
    "quickshell": "Quickshell",
    "niri": "Niri",
    "yazi": "Yazi",
    "btop": "btop",
    "fastfetch": "Fastfetch",
    "equibop": "Equibop",
}

def clean_name(name):
    name_lower = name.lower()
    if name_lower in COMMON_NAMES:
        return COMMON_NAMES[name_lower]
    if name_lower.startswith("python3.13-"):
        name = name[11:]
    elif name_lower.startswith("python3-"):
        name = name[8:]
    return name.replace("-", " ").title()

def load_manifest(path):
    data = json.loads(path.read_text())
    packages = {}
    for item in data:
        name = str(item.get("name", "")).strip()
        version = str(item.get("version", "")).strip()
        if name and version:
            packages[name] = version
    return packages

def compare_manifests(base_path, candidate_path):
    base = load_manifest(base_path)
    candidate = load_manifest(candidate_path)
    updates = [
        (clean_name(name), base[name], candidate[name])
        for name in base.keys() & candidate.keys()
        if base[name] != candidate[name]
    ]
    added = [
        (clean_name(name), candidate[name])
        for name in candidate.keys() - base.keys()
    ]
    removed = [
        (clean_name(name), base[name])
        for name in base.keys() - candidate.keys()
    ]
    updates.sort(key=lambda item: item[0].lower())
    added.sort(key=lambda item: item[0].lower())
    removed.sort(key=lambda item: item[0].lower())
    return updates, added, removed

def format_count(count):
    if count == 1:
        return "1 actualización disponible"
    return "%d actualizaciones disponibles" % count

def atomic_write(path, content):
    tmp = path.with_name(".%s.%d.tmp" % (path.name, os.getpid()))
    tmp.write_text(content)
    tmp.replace(path)

def read_text(path, default=""):
    try:
        return path.read_text().strip()
    except (OSError, UnicodeError):
        return default

def read_int(path, default=0):
    try:
        return int(read_text(path))
    except ValueError:
        return default

def format_time(timestamp):
    if timestamp <= 0:
        return "nunca"
    return time.strftime("%Y-%m-%d %H:%M", time.localtime(timestamp))

STATUS_PREFIX = "Estado: "

# Nombres de apps locales que se anuncian aunque NixOS no publique binarios.
APP_PREFIXES = ("Aurora ", "OneClient ", "obs-", "Kernel CachyOS ")

def load_gate(cache_dir):
    try:
        return json.loads((cache_dir / "gate.json").read_text())
    except (OSError, ValueError):
        return {}

def format_blockers(gate, limit=5):
    blockers = [str(name) for name in gate.get("blockers") or []]
    if not blockers:
        return "(sin detalle)"
    text = ", ".join(blockers[:limit])
    if len(blockers) > limit:
        text += " y %d mas" % (len(blockers) - limit)
    return text

def strip_status(summary):
    lines = summary.splitlines()
    for index, line in enumerate(lines):
        if line.startswith(STATUS_PREFIX):
            lines = lines[:index]
            break
    return "\n".join(lines).rstrip("\n") + "\n"

def record_applicability(cache_dir, code):
    """Traduce el veredicto del analizador a `applicable` y al bloque de estado.

    Solo se escribe con una respuesta clara: si el cache no contestó (sin red)
    o el análisis falló, `applicable` desaparece y todo sigue como antes.
    """
    applicable_file = cache_dir / "applicable"
    summary_file = cache_dir / "summary.txt"
    summary = strip_status(read_text(summary_file))
    gate = load_gate(cache_dir) if code in ("0", "3") else {}
    counts = gate.get("counts") or {}
    missing = int(counts.get("missing", 0) or 0)
    unverified = int(gate.get("unverified", 0) or 0)

    applicable = None
    if gate and code == "0" and missing == 0:
        applicable = True
    elif gate and code == "3" and missing > unverified:
        applicable = False

    if applicable is None:
        try:
            applicable_file.unlink()
        except FileNotFoundError:
            pass
        atomic_write(summary_file, summary)
        print("Aplicabilidad sin medir (codigo %s)." % code)
        return

    # El aviso "Ejecuta 'rebuild update'" del resumen se quita cuando ya hay
    # veredicto: lo reemplaza la línea de estado. Si la medición falla, el
    # resumen se queda tal cual y conserva la pista.
    body = "\n".join(
        line for line in summary.splitlines()
        if line.strip() != "Ejecuta 'rebuild update' para aplicar."
    )
    if applicable:
        status = STATUS_PREFIX + "aplicable, ejecuta 'rebuild update'."
    else:
        # Nada de nixpkgs se puede aplicar aun: el resumen no debe anunciar
        # esas versiones como disponibles. Se deja solo lo de apps locales y
        # una nota de que NixOS aun no publica.
        kept = []
        kept_versions = 0
        for line in body.splitlines():
            # lineas de versiones con " → ": conservar solo apps locales (las
            # demas son nixpkgs y aun no son aplicables)
            if " → " in line:
                if not any(line.lstrip().startswith(prefix) for prefix in APP_PREFIXES):
                    continue
                kept_versions += 1
                kept.append(line)
                continue
            if "actualizacion" in line and "disponible" in line:
                continue  # se reescribe abajo con el conteo real
            if line.strip() == "Ejecuta 'rebuild update' para aplicar.":
                continue
            kept.append(line)
        body = "\n".join(kept).rstrip("\n")
        if kept_versions:
            noun = "actualizacion aplicable (apps locales)" if kept_versions == 1 else "actualizaciones aplicables (apps locales)"
            body += "\n\n%d %s." % (kept_versions, noun)
        else:
            body += "\n\nNo hay actualizaciones aplicables todavia."
        status = STATUS_PREFIX + "NixOS aun no publica los binarios de la ultima version: %s." % format_blockers(gate)
    atomic_write(applicable_file, ("1" if applicable else "0") + "\n")
    atomic_write(summary_file, body + "\n" + status + "\n")
    print(status)

def pending_count(cache_dir):
    """Versiones que se pueden anunciar como pendientes de aplicar.

    Si el gate ya midió y no deja aplicar nada de nixpkgs, esas versiones no
    se anuncian como pendientes: la barra y el banner solo cuentan lo que de
    verdad se puede aplicar ya. Las apps locales (Aurora, OneClient, kernel,
    ...) no dependen de los binarios de NixOS y se cuentan siempre.
    """
    count = read_int(cache_dir / "count")
    apps = read_int(cache_dir / "apps-count")
    if read_text(cache_dir / "applicable") == "0":
        return apps
    return count

def bar_status(cache_dir):
    state = read_text(cache_dir / "state", "unknown")
    count = read_int(cache_dir / "count")
    pending = pending_count(cache_dir)
    summary = read_text(cache_dir / "summary.txt")
    error = read_text(cache_dir / "error.txt")
    last_check = read_int(cache_dir / "last-check")
    last_success = read_int(cache_dir / "last-success")

    lines = []
    if state == "checking":
        # El glifo de refrescar ya comunica el estado; un texto de puntos
        # suspensivos en la barra sólo añadía ruido (revisión de la captura).
        alt, text = "checking", ""
        lines.append("Buscando actualizaciones")
    elif state == "error":
        alt, text = "error", "!"
        lines.append(error or "La última comprobación falló.")
        lines.append("Revisa: nixos-updates logs")
    elif state == "ok":
        stale = last_success <= 0 or time.time() - last_success > 3 * 60 * 60
        # Hay versiones nuevas pero el gate todavía no las dejaría aplicar: la
        # barra se queda como "al día" y el detalle viaja en el tooltip, porque
        # anunciar un pendiente que 'rebuild update' rechazaría es una promesa
        # falsa.
        blocked = count > 0 and pending == 0
        if stale:
            alt = "stale"
        else:
            alt = "has-updates" if pending > 0 else "updated"
        text = str(pending) if pending > 0 else ""
        if blocked:
            lines.append("No hay actualizaciones aplicables todavia.")
            lines.append("\nNixOS aun no publica los binarios de la ultima version: %s"
                         % format_blockers(load_gate(cache_dir)))
        elif summary:
            lines.append(summary)
        else:
            lines.append("Sistema al día.")
    else:
        alt, text = "unknown", "?"
        lines.append("Aún no se ha completado ninguna comprobación.")

    if last_check > 0:
        lines.append("\nÚltimo intento: %s" % format_time(last_check))
    if state in ("checking", "error") and last_success > 0:
        lines.append("Último resultado válido: %s" % format_time(last_success))

    return {
        "text": text,
        "alt": alt,
        "tooltip": "\n".join(lines),
    }

def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else "parse"
    cache_dir = Path.home() / ".cache" / "nixos-updates"
    count_file = cache_dir / "count"
    summary_file = cache_dir / "summary.txt"

    if mode == "compare":
        if len(sys.argv) != 4:
            print("Expected base and candidate manifests.", file=sys.stderr)
            sys.exit(1)

        updates, added, removed = compare_manifests(
            Path(sys.argv[2]), Path(sys.argv[3])
        )

        # Apps locales (las que empaquetamos a mano) se comprueban aparte y se
        # guardan en apps.txt: el resumen las mezcla en la misma lista.
        app_updates = []
        apps_file = cache_dir / "apps-updates.txt"
        if apps_file.exists():
            for line in apps_file.read_text().splitlines():
                if " → " in line:
                    app_updates.append(line.strip())

        count = len(updates) + len(app_updates)
        atomic_write(count_file, str(count) + "\n")

        lines = []
        lines.append("Actualizaciones disponibles")
        lines.append("────────────────────────────────────\n")

        if count > 0:
            for name, old_v, new_v in updates:
                lines.append("%-16s %-10s → %s" % (name, old_v, new_v))
            for line in app_updates:
                lines.append(line)
            lines.append("\n" + format_count(count))
            lines.append("\nEjecuta 'rebuild update' para aplicar.")
        else:
            lines.append("No hay actualizaciones pendientes. Tu sistema está al día.")

        if added:
            lines.append("\nPaquetes nuevos en la configuración candidata:")
            for name, version in added:
                lines.append("+ %-16s %s" % (name, version))
        if removed:
            lines.append("\nPaquetes retirados de la configuración candidata:")
            for name, version in removed:
                lines.append("- %-16s %s" % (name, version))

        # Conservar la línea "Estado: ..." que record_applicability escribió en
        # el resumen anterior: la re-medición la reemplaza, y el atajo de "sin
        # cambios" (que no re-mide si ya era aplicable) la mantiene.
        previous_status = ""
        if count > 0 and summary_file.exists():
            for line in summary_file.read_text().splitlines():
                if line.startswith(STATUS_PREFIX):
                    previous_status = line
                    break
        summary_content = "\n".join(lines) + "\n"
        # Si ya no hay nada pendiente, el estado viejo ("NixOS aun no publica")
        # sobra: se limpia para no anunciar un bloqueo que ya no existe.
        if previous_status and count > 0:
            summary_content += previous_status + "\n"
        atomic_write(summary_file, summary_content)
        print("Parsed %d updates." % count)

    elif mode == "apps":
        # Comprueba la última release estable de una app local en GitHub y la
        # compara con la versión del repo. Uso:
        #   apps <nombre> <owner/repo> <version-local> <prefijo-tag>
        # Sin red no rompe nada: simplemente no anuncia nada.
        name = sys.argv[2] if len(sys.argv) > 2 else ""
        repo = sys.argv[3] if len(sys.argv) > 3 else ""
        current = sys.argv[4] if len(sys.argv) > 4 else ""
        prefix = sys.argv[5] if len(sys.argv) > 5 else ""
        latest = ""
        try:
            import urllib.request
            req = urllib.request.Request(
                "https://api.github.com/repos/%s/releases?per_page=30" % repo,
                headers={"Accept": "application/vnd.github+json", "User-Agent": "nixos-updates"},
            )
            with urllib.request.urlopen(req, timeout=15) as resp:
                data = json.loads(resp.read().decode())
            releases = [r for r in data if not r.get("prerelease") and not r.get("draft")]
            if releases:
                tag = str(releases[0].get("tag_name", ""))
                if prefix and tag.startswith(prefix):
                    tag = tag[len(prefix):]
                elif tag.startswith("v"):
                    tag = tag[1:]
                latest = tag
        except Exception as exc:
            print("apps(%s): sin respuesta (%s)" % (name, exc), file=sys.stderr)
        apps_file = cache_dir / "apps-updates.txt"
        entries = [l for l in read_text(apps_file).splitlines()
                   if l.strip() and not l.lstrip().startswith(name + " ")]
        if latest and current and latest != current:
            entries.append("%-16s %-10s → %s" % (name, current, latest))
            print("%s %s -> %s" % (name.upper(), current, latest))
        elif latest and current:
            print("%s al dia (%s)" % (name.upper(), current))
        if entries:
            atomic_write(apps_file, "\n".join(entries) + "\n")
            atomic_write(cache_dir / "apps-count", str(len(entries)) + "\n")
        else:
            try:
                apps_file.unlink()
            except FileNotFoundError:
                pass
            atomic_write(cache_dir / "apps-count", "0\n")

    elif mode == "apps-apply":
        # Aplica las versiones nuevas detectadas: reescribe versión y hash en el
        # repo local. Uso: apps-apply <repo-dir> <apps.json>
        repo_dir = Path(sys.argv[2]) if len(sys.argv) > 2 else Path(".")
        registry_path = Path(sys.argv[3]) if len(sys.argv) > 3 else None
        if registry_path is None or not registry_path.is_file():
            print("apps-apply: falta el registro de apps", file=sys.stderr)
            sys.exit(2)
        import re
        import subprocess
        import urllib.request

        def current_version(entry):
            target = repo_dir / entry["versionFile"]
            try:
                text = target.read_text()
            except OSError:
                return ""
            match = re.search(entry["versionRegex"], text, re.M)
            return match.group(1) if match else ""

        def latest_release(entry):
            req = urllib.request.Request(
                "https://api.github.com/repos/%s/releases?per_page=30" % entry["repo"],
                headers={"Accept": "application/vnd.github+json", "User-Agent": "nixos-updates"},
            )
            with urllib.request.urlopen(req, timeout=15) as resp:
                data = json.loads(resp.read().decode())
            releases = [r for r in data if not r.get("prerelease") and not r.get("draft")]
            if not releases:
                return None, None
            release = releases[0]
            tag = str(release.get("tag_name", ""))
            prefix = entry.get("tagPrefix", "")
            if prefix and tag.startswith(prefix):
                version = tag[len(prefix):]
            elif tag.startswith("v"):
                version = tag[1:]
            else:
                version = tag
            return version, release

        def asset_url(entry, release, version):
            wanted = entry["asset"].format(version=version)
            for asset in release.get("assets") or []:
                if asset.get("name") == wanted:
                    return asset.get("browser_download_url")
            return None

        def hash_for(entry, url, release, version):
            """Calcula el hash como lo haría nix para esa fuente.

            - unpack: farma `nix store prefetch-file --unpack` (tarballs de GitHub)
            - deb: el .deb se descarga tal cual (no se desempaqueta)
            - rev: el tarball de un tag se desempaqueta, pero el repo usa
              fetchFromGitHub (hash de la carpeta Nix del archivo)
            """
            mode = entry.get("source", "file")
            # Para releases con .deb y también para url directa
            target = url
            if mode == "rev":
                # URL de tarball de GitHub: el hash de fetchFromGitHub es el
                # de la carpeta sin entorno (NIX_STORE_DIR correcto con nix-hash)
                target = "https://github.com/%s/archive/refs/tags/%s.tar.gz" % (
                    entry["repo"], release.get("tag_name", version))
            args = ["nix", "store", "prefetch-file", "--json"]
            if mode in ("rev", "unpack"):
                args.append("--unpack")
            args.append(target)
            result = subprocess.run(args, capture_output=True, text=True, timeout=900)
            if result.returncode != 0:
                return "", result.stderr.strip()[-300:]
            prepared = json.loads(result.stdout)
            return prepared.get("hash", ""), ""

        changed = 0
        for entry in json.loads(registry_path.read_text()):
            name = entry.get("name", "?")
            current = current_version(entry)
            try:
                version, release = latest_release(entry)
            except Exception as exc:
                print("%s: sin respuesta (%s)" % (name, exc), file=sys.stderr)
                continue
            if not version or version == current:
                print("%s al dia (%s)" % (name, current))
                continue
            url = asset_url(entry, release, version)
            if not url:
                print("%s: la release %s no trae %s" % (name, version, entry["asset"]), file=sys.stderr)
                continue
            print("%s %s -> %s: descargando %s" % (name, current, version, url))
            new_hash, err = hash_for(entry, url, release, version)
            if not new_hash:
                print("%s: no se pudo calcular el hash: %s" % (name, err), file=sys.stderr)
                continue

            # Reescribir versión
            version_file = repo_dir / entry["versionFile"]
            text = version_file.read_text()
            if entry["versionFile"].endswith("/version"):
                version_file.write_text(version + "\n")
            else:
                updated = re.sub(entry["versionRegex"], lambda m: m.group(0).replace(current, version), text, count=1)
                if updated == text:
                    updated = text.replace('version = "%s"' % current, 'version = "%s"' % version, 1)
                version_file.write_text(updated)

            # Reescribir hash(es)
            hash_file = repo_dir / entry["hashFile"]
            hash_text = hash_file.read_text()
            new_line = 'hash = "%s"' % new_hash
            updated_hash = re.sub(entry["hashRegex"], new_line, hash_text, count=1)
            if updated_hash != hash_text:
                hash_file.write_text(updated_hash)

            # Para paquetes que fijan un `rev` (obs-pwvideo): el rev es el
            # commit del tag de la release.
            if entry.get("source") == "rev":
                commit = ""
                try:
                    req = urllib.request.Request(
                        "https://api.github.com/repos/%s/git/ref/tags/%s" % (entry["repo"], release.get("tag_name", version)),
                        headers={"Accept": "application/vnd.github+json", "User-Agent": "nixos-updates"},
                    )
                    with urllib.request.urlopen(req, timeout=15) as resp:
                        ref = json.loads(resp.read().decode())
                    commit = ref.get("object", {}).get("sha", "")
                    if ref.get("object", {}).get("type") == "tag":
                        # tag anotado: resolver a commit
                        req2 = urllib.request.Request(
                            ref["object"]["url"],
                            headers={"Accept": "application/vnd.github+json", "User-Agent": "nixos-updates"},
                        )
                        with urllib.request.urlopen(req2, timeout=15) as resp2:
                            commit = json.loads(resp2.read().decode()).get("object", {}).get("sha", commit)
                except Exception as exc:
                    print("%s: no se pudo resolver el commit del tag: %s" % (name, exc), file=sys.stderr)
                if commit and entry.get("revRegex"):
                    hash_text = hash_file.read_text()
                    updated = re.sub(entry["revRegex"], 'rev = "%s"' % commit, hash_text, count=1)
                    if updated != hash_text:
                        hash_file.write_text(updated)
            print("%s actualizado a %s (%s)" % (name, version, new_hash))
            changed += 1
        print("apps-apply: %d apps actualizadas" % changed)
        sys.exit(0 if changed >= 0 else 1)

    elif mode == "kernel":
        # Comprueba el kernel CachyOS-EAC contra el indice del repo de CachyOS
        # (cachyos.db) y lo compara con sources.json. Sin red no rompe nada.
        import re
        import tarfile
        import urllib.request
        sources_path = Path(sys.argv[2]) if len(sys.argv) > 2 else None
        local_kernel = ""
        if sources_path and sources_path.is_file():
            try:
                local_kernel = json.loads(sources_path.read_text()).get("kernelVersion", "")
            except Exception:
                local_kernel = ""
        latest = ""
        db_url = "https://cdn77.cachyos.org/repo/x86_64/cachyos/cachyos.db"
        try:
            req = urllib.request.Request(db_url, headers={"User-Agent": "nixos-updates"})
            with urllib.request.urlopen(req, timeout=30) as resp:
                db_bytes = resp.read()
            with tarfile.open(fileobj=io.BytesIO(db_bytes)) as tar:
                kernel_entries = []
                for member in tar.getmembers():
                    m = re.match(r"^linux-cachyos-eac-(\d[\d.]*)-(\d+)/desc$", member.name)
                    if m:
                        kernel_entries.append((m.group(1), m.group(2), member.name))
            if kernel_entries:
                kernel_entries.sort(key=lambda e: ([int(x) for x in e[0].split(".")], int(e[1])))
                latest = kernel_entries[-1][0]
        except Exception as exc:
            print("kernel: sin respuesta (%s)" % exc, file=sys.stderr)
        apps_file = cache_dir / "apps-updates.txt"
        entries = [l for l in read_text(apps_file).splitlines()
                   if l.strip() and not l.lstrip().startswith("Kernel CachyOS")]
        if latest and local_kernel and latest != local_kernel:
            entries.append("%-16s %-10s → %s" % ("Kernel CachyOS", local_kernel, latest))
            print("KERNEL CACyOS %s -> %s" % (local_kernel, latest))
        elif latest and local_kernel:
            print("KERNEL CACyOS al dia (%s)" % local_kernel)
        if entries:
            atomic_write(apps_file, "\n".join(entries) + "\n")
            atomic_write(cache_dir / "apps-count", str(len(entries)) + "\n")
        else:
            try:
                apps_file.unlink()
            except FileNotFoundError:
                pass
            atomic_write(cache_dir / "apps-count", "0\n")

    elif mode == "kernel-apply":
        # Reescribe sources.json del kernel CachyOS-EAC con la ultima version
        # del repo: kernel, modulos nvidia y hashes de los paquetes firmados.
        import re
        import subprocess
        import tarfile
        import urllib.request
        repo_dir = Path(sys.argv[2]) if len(sys.argv) > 2 else Path(".")
        assume_yes = "--yes" in sys.argv[3:] or sys.argv[-1] == "--yes"
        sources_path = repo_dir / "pkgs/cachyos-eac/sources.json"
        if not sources_path.is_file():
            print("kernel-apply: no existe %s" % sources_path, file=sys.stderr)
            sys.exit(2)
        sources = json.loads(sources_path.read_text())
        db_url = sources.get("mirror", "https://cdn77.cachyos.org/repo/x86_64/cachyos").rstrip("/") + "/cachyos.db"
        req = urllib.request.Request(db_url, headers={"User-Agent": "nixos-updates"})
        with urllib.request.urlopen(req, timeout=30) as resp:
            db_bytes = resp.read()
        descs = {}
        kernel_entries = []
        with tarfile.open(fileobj=io.BytesIO(db_bytes)) as tar:
            for member in tar.getmembers():
                if not member.name.endswith("/desc"):
                    continue
                data = tar.extractfile(member).read().decode("utf-8", "replace")
                fields = {}
                current = None
                for line in data.splitlines():
                    if line.startswith("%") and line.endswith("%"):
                        current = line.strip("%").lower()
                        fields[current] = []
                    elif current:
                        fields[current].append(line)
                pkgdir = member.name.rsplit("/", 1)[0]
                descs[pkgdir] = fields
                m = re.match(r"^linux-cachyos-eac-(\d[\d.]*)-(\d+)$", pkgdir)
                if m and pkgdir not in kernel_entries:
                    kernel_entries.append((m.group(1), m.group(2), pkgdir))
        if not kernel_entries:
            print("kernel-apply: el indice no trae linux-cachyos-eac", file=sys.stderr)
            sys.exit(2)
        kernel_entries.sort(key=lambda e: ([int(x) for x in e[0].split(".")], int(e[1])))
        pkgver, pkgrel, kernel_dir = kernel_entries[-1]
        if pkgver == sources.get("kernelVersion"):
            print("Kernel CachyOS al dia (%s)" % pkgver)
            sys.exit(0)
        old_kernel = sources.get("kernelVersion", "?")
        if not assume_yes:
            if not sys.stdin.isatty():
                print("Kernel CachyOS %s -> %s disponible (sin terminal; no se aplica)." % (old_kernel, pkgver))
                sys.exit(0)
            answer = input("Actualizar kernel CachyOS-EAC %s -> %s (toca arranque/Secure Boot) [s/N]: " % (old_kernel, pkgver)).strip().lower()
            if answer not in ("s", "si", "y", "yes"):
                print("Kernel CachyOS no actualizado.")
                sys.exit(0)
        if False:
            pass
        else:
            def field(pkgdir, name):
                return (descs.get(pkgdir, {}).get(name) or [""])[0].strip()
            kernel_desc = descs[kernel_dir]
            kernel_file = field(kernel_dir, "filename")
            kernel_sha = field(kernel_dir, "sha256sum")
            nvidia_dir = None
            for pkgdir in descs:
                if pkgdir.startswith("linux-cachyos-eac-nvidia-open-"):
                    nvidia_dir = pkgdir
                    break
            nvidia_version = ""
            nvidia_file = ""
            nvidia_sha = ""
            if nvidia_dir:
                nvidia_file = descs[nvidia_dir]["filename"][0].strip()
                nvidia_sha = descs[nvidia_dir]["sha256sum"][0].strip()
                for line in descs[nvidia_dir].get("depends", []):
                    m = re.search(r"nvidia-utils=([\d.]+)", line)
                    if m:
                        nvidia_version = m.group(1)
            signing_dir = next((d for d in descs if d.startswith("cachyos-eac-signing-key-")), None)
            boot_dir = next((d for d in descs if d.startswith("systemd-boot-cachyos-signed-")), None)

            def sri(hexhash):
                out = subprocess.run(
                    ["nix", "hash", "convert", "--hash-algo", "sha256", "--to", "sri", hexhash],
                    capture_output=True, text=True, timeout=60,
                )
                if out.returncode != 0:
                    raise RuntimeError(out.stderr.strip()[-200:])
                return out.stdout.strip()

            sources["kernelVersion"] = pkgver
            sources["modDirVersion"] = "%s-%s-cachyos-eac" % (pkgver, pkgrel)
            if nvidia_version:
                sources["nvidiaVersion"] = nvidia_version
            if kernel_file and kernel_sha:
                sources["packages"]["kernel"] = {"file": kernel_file, "hash": sri(kernel_sha)}
            if nvidia_file and nvidia_sha:
                sources["packages"]["nvidiaOpen"] = {"file": nvidia_file, "hash": sri(nvidia_sha)}
            if signing_dir:
                sources["packages"]["signingKey"] = {
                    "file": field(signing_dir, "filename"),
                    "hash": sri(field(signing_dir, "sha256sum")),
                }
            if boot_dir:
                sources["packages"]["bootloader"] = {
                    "file": field(boot_dir, "filename"),
                    "hash": sri(field(boot_dir, "sha256sum")),
                }
            if nvidia_version:
                # El .run oficial de NVIDIA para usuariospace (hash sha256 plano).
                run_url = ("https://us.download.nvidia.com/XFree86/Linux-x86_64/%s/"
                           "NVIDIA-Linux-x86_64-%s.run" % (nvidia_version, nvidia_version))
                print("Kernel CachyOS %s -> %s: prefetch del instalador NVIDIA..." % (old_kernel, pkgver))
                pref = subprocess.run(
                    ["nix", "store", "prefetch-file", "--json", run_url],
                    capture_output=True, text=True, timeout=1800,
                )
                if pref.returncode == 0:
                    prepared = json.loads(pref.stdout)
                    if prepared.get("hash"):
                        sources["nvidiaInstaller"] = {"hash": prepared["hash"]}
                else:
                    print("kernel-apply: no se pudo obtener el instalador NVIDIA: %s" % pref.stderr.strip()[-200:], file=sys.stderr)
            atomic_write(sources_path, json.dumps(sources, indent=2) + "\n")
            print("Kernel CachyOS actualizado a %s" % pkgver)

    elif mode == "applicability":
        record_applicability(cache_dir, sys.argv[2] if len(sys.argv) > 2 else "")

    elif mode == "bar":
        print(json.dumps(bar_status(cache_dir), ensure_ascii=False))

    elif mode == "banner":
        state = read_text(cache_dir / "state", "unknown")
        if state == "error":
            error = read_text(cache_dir / "error.txt", "La comprobación falló.")
            print("\033[31m⚠ NixOS Updates:\033[0m %s" % error)
            print("\033[90m  Ejecuta 'nixos-updates logs' para ver el detalle.\033[0m\n")
            sys.exit(0)
        if not count_file.exists():
            sys.exit(0)
        count = pending_count(cache_dir)
        if count <= 0:
            sys.exit(0)

        pkg_lines = []
        if summary_file.exists():
            for line in summary_file.read_text().splitlines():
                if " → " in line:
                    pkg_lines.append(line)

        print("\033[36m╭─ NixOS Updates\033[0m")
        if pkg_lines:
            if len(pkg_lines) <= 5:
                for pl in pkg_lines:
                    print("\033[36m│\033[0m  %s" % pl)
            else:
                for pl in pkg_lines[:4]:
                    print("\033[36m│\033[0m  %s" % pl)
                print("\033[36m│\033[0m  \033[90m... y %d más\033[0m" % (len(pkg_lines) - 4))
        print("\033[36m╰─\033[0m \033[90mEjecuta '\033[1;32mnixos-updates\033[0m\033[90m' para ver el resumen.\033[0m\n")

    elif mode == "show":
        state = read_text(cache_dir / "state", "unknown")
        if state == "checking":
            print("Buscando actualizaciones…")
        elif state == "error":
            print("Error: %s" % read_text(cache_dir / "error.txt", "La comprobación falló."))
            print("Ejecuta 'nixos-updates logs' para ver el detalle.")
            if summary_file.exists():
                print("\nÚltimo resultado válido:\n")
                print(summary_file.read_text(), end="")
        elif summary_file.exists():
            print(summary_file.read_text(), end="")
        else:
            print("No se han verificado actualizaciones aún.")
            print("Ejecuta 'nixos-updates check' para realizar la primera búsqueda.")

if __name__ == "__main__":
    main()
'';

  script = pkgs.writeShellScriptBin "nixos-updates" ''
    set -euo pipefail
    export PATH="${lib.makeBinPath [ pkgs.git pkgs.nix pkgs.coreutils pkgs.rsync pkgs.python3 ]}:$PATH"

    CACHE_DIR="$HOME/.cache/nixos-updates"
    FLAKE_DIR="$HOME/.nixos"
    FLAKE_CACHE="$CACHE_DIR/flake"
    BASE_MANIFEST="$CACHE_DIR/base-manifest.json"
    CANDIDATE_MANIFEST="$CACHE_DIR/candidate-manifest.json"
    BASE_TMP="$CACHE_DIR/.base-manifest.$$.tmp"
    CANDIDATE_TMP="$CACHE_DIR/.candidate-manifest.$$.tmp"
    DRY_TMP="$CACHE_DIR/.dry-run.$$.tmp"
    RUN_LOG="$CACHE_DIR/.check.$$.log"
    MANIFEST_APPLY="$(< ${manifestExpression})"
    HOST="''${NIXOS_HOST:-$(< /proc/sys/kernel/hostname)}"

    mkdir -p "$CACHE_DIR"

    CMD="''${1:-show}"

    write_atomic() {
      local destination="$1"
      shift
      local temporary="$CACHE_DIR/.$(${pkgs.coreutils}/bin/basename "$destination").$$.tmp"
      ${pkgs.coreutils}/bin/printf '%s\n' "$*" > "$temporary"
      ${pkgs.coreutils}/bin/mv -f "$temporary" "$destination"
    }

    record_error() {
      local message="$1"
      write_atomic "$CACHE_DIR/error.txt" "$message"
      write_atomic "$CACHE_DIR/last-check" "$(${pkgs.coreutils}/bin/date +%s)"
      write_atomic "$CACHE_DIR/state" "error"
      if [ -f "$RUN_LOG" ]; then
        ${pkgs.coreutils}/bin/mv -f "$RUN_LOG" "$CACHE_DIR/latest.log"
      fi
    }

    FINALIZED=0
    CURRENT_STEP="inicialización"
    cleanup() {
      local code=$?
      ${pkgs.coreutils}/bin/rm -f "$BASE_TMP" "$CANDIDATE_TMP" "$DRY_TMP"
      # Solo `check` puede dejar constancia de un fallo. Un lector (bar,
      # banner, count, show) que muere por SIGPIPE al cerrarse el pipe no debe
      # pintar la barra como si la comprobación hubiera fallado.
      case "$CMD" in
        check|--check|-c) ;;
        *) return 0 ;;
      esac
      if [ "$code" -ne 0 ] && [ "$FINALIZED" -eq 0 ]; then
        FINALIZED=1
        record_error "Comprobación interrumpida durante: $CURRENT_STEP"
      fi
    }
    trap cleanup EXIT
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM

    finish_error() {
      local message="$1"
      local code="''${2:-1}"
      FINALIZED=1
      record_error "$message"
      echo "󰀦 $message" >&2
      if [ -f "$CACHE_DIR/latest.log" ]; then
        echo "Últimas líneas del diagnóstico:" >&2
        ${pkgs.coreutils}/bin/tail -n 30 "$CACHE_DIR/latest.log" >&2
      fi
      exit "$code"
    }

    run_logged() {
      local failure_message="$1"
      shift
      if "$@" >> "$RUN_LOG" 2>&1; then
        return 0
      else
        local code=$?
        finish_error "$failure_message" "$code"
      fi
    }

    evaluate_manifest() {
      local output="$1"
      local failure_message="$2"
      if ${pkgs.nix}/bin/nix eval --json \
        "$FLAKE_CACHE#nixosConfigurations.$HOST.config.environment.systemPackages" \
        --apply "$MANIFEST_APPLY" > "$output" 2>> "$RUN_LOG"; then
        return 0
      else
        local code=$?
        finish_error "$failure_message" "$code"
      fi
    }

    # ¿Lo anunciado se puede aplicar ya? Mismo analizador que `gate`, sobre la
    # copia que ya tiene los inputs actualizados. Si el dry-run o el sondeo
    # fallan (sin red, evaluación rota) la comprobación no se vuelve error:
    # `applicable` queda sin escribir y la barra solo cuenta versiones.
    measure_applicability() {
      local code=0
      ${pkgs.coreutils}/bin/rm -f "$CACHE_DIR/applicable"
      local count
      count="$(< "$CACHE_DIR/count")" || return 0
      case "$count" in
        ""|0|*[!0-9]*) return 0 ;;
      esac
      echo -e "\033[34m󰂓\033[0m Midiendo si la actualización es aplicable..."
      CURRENT_STEP="medición de aplicabilidad"
      if ! /run/current-system/sw/bin/nixos-rebuild dry-run --flake "$FLAKE_CACHE#$HOST" \
        > "$DRY_TMP" 2>&1; then
        echo "El dry-run falló; la aplicabilidad queda sin medir." >> "$RUN_LOG"
        ${pkgs.coreutils}/bin/tail -n 20 "$DRY_TMP" >> "$RUN_LOG" || true
        ${pkgs.coreutils}/bin/rm -f "$DRY_TMP"
        return 0
      fi
      ${pkgs.python3}/bin/python3 ${gateScript} analyze \
        "$FLAKE_CACHE" "$DRY_TMP" "$CACHE_DIR" >> "$RUN_LOG" 2>&1 || code=$?
      ${pkgs.coreutils}/bin/rm -f "$DRY_TMP"
      ${pkgs.python3}/bin/python3 ${pythonScript} applicability "$code" \
        >> "$RUN_LOG" 2>&1 || true
    }

    finish_success() {
      local fingerprint="$1"
      write_atomic "$CACHE_DIR/fingerprint" "$fingerprint"
      write_atomic "$CACHE_DIR/last-check" "$(${pkgs.coreutils}/bin/date +%s)"
      write_atomic "$CACHE_DIR/last-success" "$(${pkgs.coreutils}/bin/date +%s)"
      ${pkgs.coreutils}/bin/rm -f "$CACHE_DIR/error.txt"
      if [ -f "$RUN_LOG" ]; then
        ${pkgs.coreutils}/bin/mv -f "$RUN_LOG" "$CACHE_DIR/latest.log"
      fi
      write_atomic "$CACHE_DIR/state" "ok"
      FINALIZED=1
    }

    case "$CMD" in
      check|--check|-c)
        exec 9>"$CACHE_DIR/check.lock"
        if ! ${pkgs.util-linux}/bin/flock -n 9; then
          echo "Ya hay una comprobación de actualizaciones en curso."
          exit 0
        fi

        case "$HOST" in
          ""|*[!A-Za-z0-9_-]*)
            finish_error "Hostname no válido para seleccionar el flake: '$HOST'"
            ;;
        esac

        : > "$RUN_LOG"
        write_atomic "$CACHE_DIR/state" "checking"
        write_atomic "$CACHE_DIR/last-check" "$(${pkgs.coreutils}/bin/date +%s)"

        echo -e "\033[36m󰍉\033[0m Buscando actualizaciones de NixOS..."
        mkdir -p "$FLAKE_CACHE"

        # Sincronizar la config local a la caché excluyendo artefactos pesados
        CURRENT_STEP="sincronización de la configuración"
        run_logged "No se pudo sincronizar la configuración local." \
          ${pkgs.rsync}/bin/rsync -a --delete \
          --exclude='.git' \
          --exclude='target' \
          --exclude='result' \
          "$FLAKE_DIR/" "$FLAKE_CACHE/"

        if [ ! -d "$FLAKE_CACHE/.git" ]; then
          run_logged "No se pudo inicializar la caché Git." \
            ${pkgs.git}/bin/git -C "$FLAKE_CACHE" init -q
        fi
        run_logged "No se pudo preparar la configuración para Nix." \
          ${pkgs.git}/bin/git -C "$FLAKE_CACHE" add -A

        base_tree="$(${pkgs.git}/bin/git -C "$FLAKE_CACHE" write-tree 2>> "$RUN_LOG")" || \
          finish_error "No se pudo calcular la huella de la configuración base."
        base_fingerprint="$base_tree $HOST"

        CURRENT_STEP="evaluación del manifiesto base"
        if [ ! -f "$BASE_MANIFEST" ] \
          || [ ! -f "$CACHE_DIR/base-fingerprint" ] \
          || [ "$(< "$CACHE_DIR/base-fingerprint")" != "$base_fingerprint" ]; then
          echo -e "\033[35m󰒓\033[0m Evaluando paquetes fijados actualmente..."
          evaluate_manifest "$BASE_TMP" \
            "No se pudo evaluar el manifiesto de paquetes fijado."
          ${pkgs.coreutils}/bin/mv -f "$BASE_TMP" "$BASE_MANIFEST"
          write_atomic "$CACHE_DIR/base-fingerprint" "$base_fingerprint"
        else
          echo "Reutilizando el manifiesto base sin cambios." >> "$RUN_LOG"
        fi

        echo -e "\033[34m󱓞\033[0m Actualizando flake inputs..."
        CURRENT_STEP="actualización de los flake inputs"
        update_code=1
        for attempt in 1 2 3; do
          echo "Intento $attempt de 3 para actualizar los inputs." >> "$RUN_LOG"
          if ${pkgs.nix}/bin/nix flake update --flake "$FLAKE_CACHE" >> "$RUN_LOG" 2>&1; then
            update_code=0
            break
          else
            update_code=$?
          fi
          [ "$attempt" -eq 3 ] || ${pkgs.coreutils}/bin/sleep "$((attempt * 5))"
        done
        if [ "$update_code" -ne 0 ]; then
          finish_error "No se pudieron actualizar los flake inputs tras 3 intentos." "$update_code"
        fi

        # El árbol incluye la configuración local y el lock candidato actualizado.
        run_logged "No se pudo registrar el lock candidato." \
          ${pkgs.git}/bin/git -C "$FLAKE_CACHE" add -A
        candidate_tree="$(${pkgs.git}/bin/git -C "$FLAKE_CACHE" write-tree 2>> "$RUN_LOG")" || \
          finish_error "No se pudo calcular la huella de la configuración."
        candidate_fingerprint="$base_tree $candidate_tree $HOST"

        # Apps locales: se comprueban siempre, aunque la config no cambie, para
        # que una versión nueva de Aurora aparezca sin esperar a un cambio.
        echo -e "\033[35m󰊠\033[0m Comprobando apps locales..."
        CURRENT_STEP="comprobación de apps locales"
        # La versión local se lee del propio recetario (o ./version), sin eval
        # del flake: así funciona también para paquetes que no están exportados.
        version_from_file() {
          if [ -f "$1/version" ]; then
            tr -d '\n' < "$1/version"
          else
            ${pkgs.gnugrep}/bin/grep -oE 'version = "[^"]+"' "$1/default.nix" | head -n1 | ${pkgs.gnused}/bin/sed -E 's/version = "([^"]+)"/\1/'
          fi
        }
        aurora_local="$(version_from_file "$FLAKE_CACHE/pkgs/aurora" 2>> "$RUN_LOG" || true)"
        ${pkgs.python3}/bin/python3 ${pythonScript} apps "Aurora" "mollie2999/Aurora" "$aurora_local" "v" >> "$RUN_LOG" 2>&1 || true
        oneclient_local="$(tr -d '\n' < "$FLAKE_CACHE/pkgs/oneclient/version" 2>> "$RUN_LOG" || true)"
        ${pkgs.python3}/bin/python3 ${pythonScript} apps "OneClient" "Polyfrost/OneLauncher" "$oneclient_local" "oneclient-" >> "$RUN_LOG" 2>&1 || true
        pwvideo_local="$(version_from_file "$FLAKE_CACHE/pkgs/obs-pwvideo" 2>> "$RUN_LOG" || true)"
        ${pkgs.python3}/bin/python3 ${pythonScript} apps "obs-pwvideo" "hoshinolina/obs-pwvideo" "$pwvideo_local" "" >> "$RUN_LOG" 2>&1 || true
        aitum_local="$(version_from_file "$FLAKE_CACHE/pkgs/obs-aitum-vertical" 2>> "$RUN_LOG" || true)"
        ${pkgs.python3}/bin/python3 ${pythonScript} apps "obs-aitum-vertical" "Aitum/obs-vertical-canvas" "$aitum_local" "" >> "$RUN_LOG" 2>&1 || true
        audiomonitor_local="$(version_from_file "$FLAKE_CACHE/pkgs/obs-audio-monitor" 2>> "$RUN_LOG" || true)"
        ${pkgs.python3}/bin/python3 ${pythonScript} apps "obs-audio-monitor" "exeldro/obs-audio-monitor" "$audiomonitor_local" "" >> "$RUN_LOG" 2>&1 || true
        ${pkgs.python3}/bin/python3 ${pythonScript} kernel "$FLAKE_CACHE/pkgs/cachyos-eac/sources.json" >> "$RUN_LOG" 2>&1 || true

        # Si ambos árboles son idénticos a los del último éxito, no es
        # necesario volver a evaluar sus listas de paquetes.
        if [ -f "$CACHE_DIR/fingerprint" ] \
          && [ -f "$CACHE_DIR/count" ] \
          && [ -f "$CACHE_DIR/summary.txt" ] \
          && [ "$(< "$CACHE_DIR/fingerprint")" = "$candidate_fingerprint" ]; then
          echo "Sin cambios desde la última comprobación." >> "$RUN_LOG"
          # El resumen se regenera con las apps locales recién consultadas.
          if [ -f "$CANDIDATE_MANIFEST" ] && [ -f "$BASE_MANIFEST" ]; then
            ${pkgs.python3}/bin/python3 ${pythonScript} compare \
              "$BASE_MANIFEST" "$CANDIDATE_MANIFEST" >> "$RUN_LOG" 2>&1 || true
          fi
          # Se vuelve a medir mientras el veredicto guardado no sea "aplicable":
          # con el mismo fingerprint un 0 antiguo no se revisaría nunca y la
          # actualización seguiría saliendo como no aplicable aun después de que
          # NixOS publique los binarios.
          applicable_state=""
          if [ -f "$CACHE_DIR/applicable" ]; then
            applicable_state="$(< "$CACHE_DIR/applicable")"
          fi
          if [ "$applicable_state" != "1" ]; then
            measure_applicability
          fi
          finish_success "$candidate_fingerprint"
          echo -e "\033[32m󰄬\033[0m Sin cambios desde la última comprobación."
          exit 0
        fi

        echo -e "\033[35m󰒓\033[0m Evaluando paquetes con los inputs nuevos..."
        CURRENT_STEP="evaluación del manifiesto candidato"
        evaluate_manifest "$CANDIDATE_TMP" \
          "No se pudo evaluar el manifiesto de paquetes candidato."
        ${pkgs.coreutils}/bin/mv -f "$CANDIDATE_TMP" "$CANDIDATE_MANIFEST"

        echo -e "\033[33m󰈙\033[0m Comparando versiones de programas..."
        CURRENT_STEP="comparación de versiones"
        run_logged "No se pudo generar el resumen de actualizaciones." \
          ${pkgs.python3}/bin/python3 ${pythonScript} compare \
          "$BASE_MANIFEST" "$CANDIDATE_MANIFEST"
        measure_applicability
        finish_success "$candidate_fingerprint"
        echo -e "\033[32m󰄬\033[0m Verificación completada.\n"
        if [ -f "$CACHE_DIR/summary.txt" ]; then
          cat "$CACHE_DIR/summary.txt"
        fi
        ;;

      apps-apply|--apps-apply)
        # Reescribe versión y hash de las apps locales con su última release.
        CURRENT_STEP="aplicación de apps locales"
        ${pkgs.python3}/bin/python3 ${pythonScript} apps-apply "$FLAKE_DIR" ${appsRegistry}
        ;;

      kernel-apply|--kernel-apply)
        # Actualiza el kernel CachyOS-EAC (pide confirmacion salvo --yes).
        CURRENT_STEP="actualización del kernel CachyOS-EAC"
        ${pkgs.python3}/bin/python3 ${pythonScript} kernel-apply "$FLAKE_DIR" "''${2:-}"
        ;;

      gate|--gate|-g)
        # ¿Se puede aplicar una actualización de inputs sin compilar nada que no
        # sea propio? Trabaja sobre una copia desechable, así que el flake.lock
        # del repo no se toca. Salida: 0 = se puede, 3 = faltan binarios.
        exec 9>"$CACHE_DIR/gate.lock"
        if ! ${pkgs.util-linux}/bin/flock -n 9; then
          echo "Ya hay otra comprobación de actualizaciones en curso."
          exit 0
        fi

        case "$HOST" in
          ""|*[!A-Za-z0-9_-]*)
            echo "Hostname no válido para seleccionar el flake: '$HOST'" >&2
            exit 2
            ;;
        esac

        WORK="$(${pkgs.coreutils}/bin/mktemp -d)"
        trap '${pkgs.coreutils}/bin/rm -rf "$WORK"' EXIT
        ${pkgs.rsync}/bin/rsync -a --delete --exclude='.git' --exclude='target' \
          --exclude='result' "$FLAKE_DIR/" "$WORK/"
        ${pkgs.git}/bin/git -C "$WORK" init -q
        ${pkgs.git}/bin/git -C "$WORK" add -A

        echo "Actualizando inputs en la copia desechable..."
        if ! ${pkgs.nix}/bin/nix flake update --flake "$WORK" >"$WORK/update.log" 2>&1; then
          echo "No se pudieron actualizar los inputs; no se aplica nada." >&2
          ${pkgs.coreutils}/bin/tail -n 5 "$WORK/update.log" >&2
          exit 2
        fi

        echo "Midiendo qué habría que construir (dry-run)..."
        /run/current-system/sw/bin/nixos-rebuild dry-run --flake "$WORK#$HOST" \
          >"$WORK/dry.txt" 2>&1 || true

        gate_code=0
        ${pkgs.python3}/bin/python3 ${gateScript} analyze \
          "$WORK" "$WORK/dry.txt" "$CACHE_DIR" || gate_code=$?
        if [ "$gate_code" -eq 3 ]; then
          echo "Actualizacion NO aplicada. Forzala con 'rebuild update force'."
        fi
        exit "$gate_code"
        ;;

      banner)
        ${pkgs.python3}/bin/python3 ${pythonScript} banner
        ;;

      bar)
        # La barra Quickshell consulta este modo periódicamente; no hace falta
        # señalarla cuando cambia el estado.
        ${pkgs.python3}/bin/python3 ${pythonScript} bar
        ;;

      count)
        if [ -f "$CACHE_DIR/count" ]; then
          cat "$CACHE_DIR/count"
        else
          echo "0"
        fi
        ;;

      logs)
        if [ -f "$CACHE_DIR/latest.log" ]; then
          cat "$CACHE_DIR/latest.log"
        else
          echo "Todavía no hay un registro de comprobación."
        fi
        ;;

      show|list|status|*)
        ${pkgs.python3}/bin/python3 ${pythonScript} show
        ;;
    esac
  '';
in
script
