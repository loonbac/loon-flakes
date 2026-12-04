# Módulo "programs/gtk": tema de iconos y colores custom para apps GTK.
#
# - Instala Papirus (tema de iconos completo: iconos por tipo de archivo —
#   PDF, imágenes, código, carpetas — en vez del fallback genérico de hicolor).
# - Papirus-Dark para el modo oscuro.
# - Instala adw-gtk3: tema GTK3 (adw-gtk3 / adw-gtk3-dark) para que apps GTK3
#   como virt-manager tengan un tema oscuro instalado de verdad (GTK_THEME en
#   modules/users apunta a adw-gtk3-dark). Su gtk-3.0 define las variables
#   accent_bg_color/accent_fg_color/accent_color que accent-wallpaper
#   sobreescribe con el acento del wallpaper.
# - gtk.css gestionado por NixOS: se instala en /etc/gtk-4.0/gtk.css y
#   ~/.config/gtk-4.0/gtk.css se crea del usuario (tmpfiles `d` + `f`).
#   accent-wallpaper sobreescribe el archivo con el color de acento del
#   wallpaper. Igual para gtk-3.0: ~/.config/gtk-3.0/gtk.css se crea vacío
#   del usuario (tmpfiles `d` + `f`) y accent-wallpaper lo sobreescribe con
#   las variables accent_bg_color/accent_fg_color/accent_color que el tema
#   adw-gtk3 define.
{ config, lib, pkgs, ... }:

{
  environment.systemPackages = with pkgs; [
    papirus-icon-theme
    adw-gtk3
  ];

  # Tema de iconos global (org.gnome.desktop.interface) — se aplica a
  # Nautilus y demás apps GTK.
  programs.dconf.profiles."user".databases = [
    {
      settings = {
        "org/gnome/desktop/interface" = {
          icon-theme = "Papirus-Dark";
        };
      };
    }
  ];

  # gtk.css base: el archivo del usuario lo gestiona accent-wallpaper (que
  # lo sobreescribe con el acento del wallpaper). Este `f` crea el default
  # solo si no existe (no pisa lo que accent-wallpaper escriba).
  environment.etc."gtk-4.0/gtk.css".source = ./gtk.css;

  systemd.tmpfiles.rules = [
    # El dir y el archivo deben ser del usuario (accent-wallpaper los escribe).
    "d ${config.loon.home}/.config/gtk-4.0 0755 ${config.loon.username} users -"
    "f ${config.loon.home}/.config/gtk-4.0/gtk.css 0644 ${config.loon.username} users -"
    # Lo mismo para GTK3 (virt-manager): el archivo del usuario lo escribe
    # accent-wallpaper con el acento del wallpaper.
    "d ${config.loon.home}/.config/gtk-3.0 0755 ${config.loon.username} users -"
    "f ${config.loon.home}/.config/gtk-3.0/gtk.css 0644 ${config.loon.username} users -"
  ];
}
