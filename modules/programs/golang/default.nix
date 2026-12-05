# Módulo "programs/golang": tooling de Go para los repos Go (lint).
#
# Aporta `golangci-lint` (lint, requerido por los AGENTS.md y `.golangci.yml`
# de los repos Go). El toolchain `go` en sí no vive aquí: ya está declarado en
# `modules/system/packages.nix`, así que no se duplica.
#
# `wails3` está ausente a propósito: el canal de nixpkgs fijado no lo trae
# (`wails` ahí es la línea v2), así que los proyectos Wails construyen su CLI
# desde su propio módulo o desde upstream, no desde un pin de versión aquí.
#
# `nsis` aporta `makensis`, con el que se empaqueta el instalador `.exe` de
# Windows desde Linux para las apps Go compiladas en cruz con
# `GOOS=windows GOARCH=amd64 CGO_ENABLED=0`.
{ pkgs, ... }:

{
  environment.systemPackages = [
    pkgs.golangci-lint
    pkgs.nsis
  ];
}
