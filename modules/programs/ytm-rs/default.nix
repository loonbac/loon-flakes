# Módulo "programs/ytm-rs": cliente nativo de YouTube Music (Rust/egui).
# El paquete es el launcher mutable de pkgs/ytm-rs: descarga la portable
# oficial a ~/.local/share/ytm-rs en el primer arranque y se autoactualiza
# ahí; un rebuild no lo toca. Sin wrapper de sink virtual: el audio sale por
# la salida normal de PipeWire.
{ pkgs, ... }:

{
  environment.systemPackages = [
    (pkgs.callPackage ../../../pkgs/ytm-rs { })
  ];
}
