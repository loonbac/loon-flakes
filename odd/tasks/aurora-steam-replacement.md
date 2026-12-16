# aurora-steam-replacement — reemplazar Steam por Aurora

Sustituir el cliente Steam (`programs.steam`) en nixos-pc por Aurora
(`github.com/mollie2999/Aurora`), cliente nativo en Rust. El motor de Valve
(`steamclient.so`, `steam-runtime`) sigue disponible en disco solo como
dependencia privada de Aurora: no se instala ni expone el cliente `steam`.

## Specs

S1. «ok, veo que el problema es steam, reemplazaremos steam, borra todo lo
relacionado con steam en este flake, instalaremos https://github.com/mollie2999/Aurora»
— se retira `programs.steam.enable` del flake y se instala Aurora como
cliente de juegos en nixos-pc.

S2. «la cosa es no tener steam y aurora a la vez» — no deben coexistir el
cliente Steam gráfico y Aurora. `steam`, `steam-run` y `steam.desktop` dejan de
estar en `environment.systemPackages` / `/run/current-system/sw`.

S3. «si depende de steam instalalo de manera que no lo usemos como cliente solo
que aurora lo use y ya» — Aurora reutiliza el root de Valve en disco
(`~/.local/share/Steam`, con `STEAM_ROOT` como override). El root se provee de
forma privada: si falta el runtime (`ubuntu12_32/steam-runtime/run.sh`), el
wrapper de Aurora extrae `bootstraplinux_ubuntu12_32.tar.xz` de
`steam-unwrapped` en ese root sin exponer `steam`/`steam.desktop`; los datos de
juegos existentes no se tocan.

S4. Consecuencias de `programs.steam.enable` que Aurora sí necesita (gráficos
32-bit para Proton, udev de mandos, audio 32-bit) quedan declaradas explícitas
en `hosts/nixos-pc/gaming.nix` (`hardware.graphics.enable32Bit = true`,
`services.pipewire.alsa.support32Bit = true`, `hardware.steam-hardware.enable = true`).

S5. El paquete Aurora se publica en la caché binaria del repo (`cache.yml`) y
`nixos-updates` lo considera propio (`THIRD_PARTY` con `r"^aurora"`).

## Tasks

| ID | Specs | Route | Estado |
| --- | --- | --- | --- |
| T1 | S1 S3 | writer | pkgs/aurora/default.nix: tarball v1.0.0-rc7 `sha256-JZb9HPmmue3nzPZSJV5RoIuXq4vnMG35SeFEXpvdXOY=`, binarios juntos en libexec, wrapper con seed de STEAM_ROOT, desktop + icono |
| T2 | S1 | writer | modules/programs/aurora/default.nix + registro en modules/programs/default.nix |
| T3 | S1 S2 S4 | writer | hosts/nixos-pc/gaming.nix: quitar programs.steam.enable; programs.aurora.enable; declarar 32-bit/udev/audio |
| T4 | S1 S5 | writer | flake.nix (packages.${system}.aurora), cache.yml, pkgs/nixos-updates THIRD_PARTY |
| T5 | S1-S5 | verify | evaluar ambos hosts en nixos-laptop; comprobar ausencia de steam cliente y presencia de aurora |

## Log

L1 (usuario, literal): «ok, veo que el problema es steam, reemplazaremos steam,
borra todo lo relacionado con steam en este flake, instalaremos
https://github.com/mollie2999/Aurora»

L2 (usuario, literal): «la cosa es no tener steam y aurora a la vez, si depende
de steam instalalo de manera que no lo usemos como cliente solo que aurora lo
use y ya»

E1. Aurora no tiene flake ni soporte Nix propio; publica tarball de release
`Aurora-Linux-x86_64.tar.gz` (rc7, glibc ≤ 2.35). Debe instalarse con sus
sidecars (`steamhost`, overlay Vulkan, helper html, `libSDL3.so.0`, DLLs
`steamclient*.dll`) junto al binario `aurora` porque se buscan con
`current_exe().parent()`.

E2. Aurora sondea el root de Steam en `$STEAM_ROOT`, `~/.local/share/Steam`,
`~/.steam/steam`, Flatpak y exige `steamapps/`; `steamhost` hace `dlopen` de
`<root>/linux64/steamclient.so` y usa `<root>/ubuntu12_32/steam-runtime/run.sh`.
El root actual de la máquina ya contiene esos archivos y Proton; partida limpia
se siembra con el tarball de `steam-unwrapped`.

E3. `programs.steam.enable` era la única fuente de
`hardware.graphics.enable32Bit`, `hardware.steam-hardware.enable` y
`services.pipewire.alsa.support32Bit`; al retirarlo se re-declaran explícitos.

E4. `programs.steam` retirado: nixos-pc deja de instalar `steam`/`steam-run`/`steam.desktop` (systemPackages sin nombres steam). Aurora 1.0.0-rc7 empaquetado en `pkgs/aurora/default.nix` con `autoPatchelfIgnoreMissingDeps = [ "libsteam_api.so" ]` (dependencia opcional dlopen de `libSDL3.so.0`), wrapper que siembra el runtime privado (`bootstraplinux_ubuntu12_32.tar.xz` de `steam-unwrapped`) en `$STEAM_ROOT`/`~/.local/share/Steam` cuando falta `ubuntu12_32/steam-runtime/run.sh`, y `LD_LIBRARY_PATH` con las libs dlopen. Se usa `pkgsUnfree.callPackage` porque `steam-unwrapped` es unfree. Verificado: `nix flake check --no-build` verde; `nix build .#aurora` OK; `aurora --version` arranca en Wayland y detecta el mando.

E5. Se declaran explícitos `hardware.graphics.enable32Bit`, `services.pipewire.alsa.support32Bit` y `hardware.steam-hardware.enable` en `hosts/nixos-pc/gaming.nix`, antes provistos solo por `programs.steam.enable`.
