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
    r"^helium",
    r"equibop", r"pear-desktop", r"cargo-target-cache", r"anydesk",
    r"^port-",
    r"win11osx-cursor",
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
