# Fortnite en Epic Launcher (Flatpak) reproducible en saitina
Estado: T1–T4 completados. El usuario confirmó que Fortnite lanza y funciona con el runtime de Nix corregido (GE-Proton11-1). Pendiente solo la entrega (commit, issue, PR y merge).
Objetivo: lo que hoy vive a mano en `~/.var/app/com.epicgames.launcher` y `~/.local/share/umu` queda declarado en NixOS.
Host: `hosts/saitina` (exclusivo). Verificación final: Fortnite abre y juega tras reinstalar/reiniciar.

## Estado de entrega
Rama `feat/epic-fortnite-reproducible`. T1–T4 completados y verificados; solo falta commit final, issue, PR (`Closes`) y merge a `master`.

- Runtime activo: `GE-Proton10-34` materializado desde `epicFortnite.geRuntime` (GE-Proton11-1), marca `.nixos-epic-runtime`.
- Copia manual conservada: `GE-Proton10-34.manual-ge11-6`; copia fallida anterior: `GE-Proton10-34.nix-managed`; `GE-Proton10-34.stock` intacto. No borrar sin confirmación.
- Prefijo de Fortnite: intacto, no se copió entre equipos.


## Specs
S1: "hay que configurar eso para que sea reproducible con nixos revisalo"
S2: El runtime GE-Proton usado por el launcher sale de nixpkgs (`proton-ge-bin`, passthru `steamcompattool`), sin versión fijada a mano.
S3: El router `proton` (cd al directorio de Proton, `PROTON_EAC_RUNTIME` por defecto, UMU_ID desde umu-database.csv, sin logging) y `proton.epic` (el original de GE) se generan desde Nix.
S4: `eac_runtime` y `steamrt4` NO se copian a mano: los descarga umu en `~/.local/share/umu`. La sandbox del launcher recibe acceso de solo lectura a `~/.local/share/umu/eac_runtime`.
S5: El directorio `compat/runtime/GE-Proton10-34` del launcher es un directorio real escribible (el launcher escribe `EasyAntiCheat/Settings.json` dentro), con enlaces simbólicos a cada entrada del store. Si existe sin marca del módulo, NO se toca (es estado del usuario).
S6: El prefijo de Fortnite (5,1 GB) NO se versiona: lo crea Proton en el primer lanzamiento. Se verifica que un prefijo nuevo llega al mismo punto que el copiado.
S7: Los enlaces del prefijo copiado apuntaban a `/home/loonbac`; el módulo no los reproduce: no se copian prefijos entre equipos.
S8: Verificación: `nix build` del runtime, `nixos-rebuild dry-build --flake .#saitina`, y lanzamiento real de Fortnite tras el switch (lo confirma el usuario).

## Tasks
T1 [S2, S3] hosts/saitina/epic-fortnite.nix (nuevo): derivación que compone el runtime (proton.epic = original, proton = router, protonfixes/umu-database.csv). Route: local en saitina. Commit: pendiente.
T2 [S4, S5] hecho: `systemd.services.epic-ge-runtime` (oneshot, User=saito, HOME=/home/saito, after local-fs.target) arma `compat/runtime/GE-Proton10-34` con `cp -a` desde `geRuntime`, escribe `.nixos-epic-runtime` y crea `~/.local/share/umu`. Sin marca no toca el directorio. El runtime resuelve sus enlaces contra `pkgs.proton-ge-bin.src` (una sola ruta del store); `compatibilitytool.vdf` se copia real. Verificado: unidad `active (exited)` y runtime nuevo `/nix/store/ncq662lh0v87wigcn0ll103hs2f7j67s-epic-fortnite-ge-runtime` con referencias solo a `-source`.
T3 [S4] hecho: el override incluye `filesystems=/home/saito/Games/DATA;/home/saito/.local/share/umu/eac_runtime:ro;/nix/store/<GE>-source:ro` (la ruta sale de `epicFortnite.sandboxStorePaths`), y el default de `PROTON_EAC_RUNTIME` del router es `$HOME/.local/share/umu/eac_runtime`. Verificado en `/var/lib/flatpak/overrides/com.epicgames.launcher` y dentro del sandbox (`flatpak run --command=sh`).
T4 [S8] verificación: nix build, dry-build de saitina y prueba de lanzamiento (usuario). Route: parent. Commit: pendiente.

## Log
L1 (petición original del usuario, verbatim): "hay que configurar eso para que sea reproducible con nixos revisalo"
L2 (contexto): el usuario confirmó que Fortnite abre y juega con el estado manual actual (GE 11-6, router con cd y PROTON_EAC_RUNTIME, prefijo copiado).
L3 (hallazgo): nixpkgs trae GE-Proton11-1, no 11-6. Se prueba 11-1 antes de cualquier pin; un pin a 11-6 requiere autorización explícita del usuario.
L4 (hallazgo): el paquete `proton-ge-bin` directo es un aviso; el árbol real está en `passthru.steamcompattool`.
L7 (orquestador): el escritor de T2/T3 falló tres veces (dos colgados sin escribir, uno con provider_unavailable). El repo queda con T1 y el aviso; T2/T3 siguen pendientes.
L8 (T2/T3): implementados y aplicados en saitina. `nix build` del runtime OK, `nixos-rebuild dry-build` OK, switch aplicado (generación `cnjysk9iyq0b0zad9q5n1bgx7jf290gr`). Migración: el runtime manual se renombró a `GE-Proton10-34.manual-ge11-6` (no se borró nada); `GE-Proton10-34.stock` intacto.
L9 (pendiente T4): el runtime declarado es GE-Proton11-1 (nixpkgs), no 11-6. El usuario debe cerrar y reabrir el launcher y probar Fortnite; si 11-1 falla, se evalúa un pin autorizado a 11-6 o volver al runtime manual renombrado.
L10 (fallo T4 y causa raíz): con el runtime de Nix, Fortnite salió con `exit_code=127` a los 5 s (`EpicGamesLauncher_2026-12-03_22-06-19.log`); con el manual 11-6 había jugado 71 min y salido con 0 (`..._20-44-39.log`). El launcher registra el spawn de `.../GE-Proton10-34/proton`, pero dentro del sandbox de Flatpak `/nix/store` **no existe** (Flatpak crea un `/nix` privado y vacío): los enlaces del runtime (`proton.epic`, `protonfixes/`, `files/`) quedaban rotos y el `exec` del router terminaba en 127. Comprobado con `flatpak run --command=sh com.epicgames.launcher -c 'ls /nix/store/...-steamcompattool/proton'` → «No such file or directory». Corrección: `geRuntime` resuelve cada enlace contra `pkgs.proton-ge-bin.src` (una sola ruta del store; `compatibilitytool.vdf` se copia real) y el override expone esa ruta en solo lectura (`epicFortnite.sandboxStorePaths`). Verificado dentro del sandbox: `proton.epic` ejecutable e `import protonfixes` OK. El runtime manual se restauró como `GE-Proton10-34`; el de Nix quedó en `GE-Proton10-34.nix-managed`.
L11 (decisión de reversión): tras el 127 el usuario pidió revertir; no se tocó el prefijo ni se borró nada. El usuario confirmó después que el runtime manual GE 11-6 volvía a abrir Fortnite sin fallos.
L12 (T4 confirmado): con el runtime de Nix corregido (GE-Proton11-1) el usuario confirmó «lanza y funciona normal». Evidencia: `EpicGamesLauncher_2026-12-03_22-16-16.log` registra `Proton launch ... GE-Proton10-34`, spawn de `FortniteBootstrapper.exe` y `Game session ended exit_code=0 duration_ms=88101 early_exit=false`. La corrección del sandbox (L10) queda validada en vivo.
