# Configuración de virtualización para nixos-pc
#
# libvirt/KVM para máquinas virtuales en nixos-pc, compatible con el kernel firmado EAC.
#
# Por qué KVM/libvirt y no VirtualBox/VMware:
# - El kernel arranca con `module.sig_enforce=1` y `lockdown=integrity`
#   (hosts/nixos-pc/eac.nix), así que solo acepta módulos firmados por la CA de CachyOS EAC.
# - `kvm`, `kvm_amd` y `vfio` son módulos in-tree del kernel y ya llegan firmados; cargan sin
#   `boot.extraModulePackages` ni ningún módulo out-of-tree.
# - VirtualBox (`vboxdrv`) y VMware (`vmmon`/`vmnet`) necesitan módulos fuera del árbol sin esa
#   firma, por eso no se pueden usar. VirtualBox queda desactivado en hosts/nixos-pc/eac.nix:78
#   (`virtualisation.virtualbox.host.enable = lib.mkForce false;`); no reactivarlo aquí.
# - Los juegos con EAC tampoco corren dentro de la VM: el invitado no expone el entorno firmado
#   que EAC espera.

{ config, pkgs, lib, ... }:

{
  # Habilitar libvirtd con QEMU usando swtpm
  virtualisation.libvirtd.enable = true;
  virtualisation.libvirtd.qemu.swtpm.enable = true;

  # UEFI/Secure Boot para invitados Windows 11: no hace falta ninguna opción extra.
  # Confirmado en el módulo nixpkgs del flake
  # (nixos/modules/virtualisation/libvirtd.nix): el submodule
  # `virtualisation.libvirtd.qemu.ovmf` fue eliminado y hoy da la aserción
  # "All OVMF images distributed with QEMU are now available by default"; además el
  # módulo genera `qemu-ovmf-metadata` y enlaza el firmware de QEMU en
  # /run/libvirt/nix-ovmf. QEMU ya distribuye los descriptores en
  # `share/qemu/firmware`, incluido `50-edk2-x86_64-secure.json`
  # (`edk2-x86_64-secure-code.fd` + `edk2-i386-vars.fd`, features `secure-boot` y
  # `requires-smm`), así que Boxes puede usar la variante "secure boot".

  # Interfaz gráfica: GNOME Boxes (sustituye a virt-manager, demasiado técnico).
  # Boxes habla libvirt, pero por defecto usa qemu:///session: corre como el usuario,
  # sin root ni el daemon del sistema, con red de usuario, y descarga él solo las
  # imágenes de sistema operativo que ofrece su catálogo. libvirtd (daemon del
  # sistema, más abajo) se mantiene para qemu:///system y `virsh -c qemu:///system`.
  environment.systemPackages = with pkgs; [
    gnome-boxes
  ];

  # Redirección USB de SPICE: permite que Boxes pase dispositivos USB a la invitada.
  virtualisation.spiceUSBRedirection.enable = true;

  # Añadir el usuario a los grupos necesarios
  # El grupo que crea NixOS para libvirt es "libvirtd" (no "libvirt").
  users.users.${config.loon.username}.extraGroups = [ "libvirtd" ];

  # Configuración del firewall para permitir la red NAT de libvirt
  # VMs get DHCP/DNS from libvirt's dnsmasq; outbound NAT goes through FORWARD, not INPUT, so internet in guests keeps working; host services stay closed to guests.
  networking.firewall.interfaces.virbr0.allowedUDPPorts = [ 53 67 ];
  networking.firewall.interfaces.virbr0.allowedTCPPorts = [ 53 ];
}
