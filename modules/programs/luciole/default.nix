# Módulo "programs/luciole": explorador de archivos GUI por defecto.
#
# Luciole es nativo de Wayland y sustituye a omafiles como manejador de
# `inode/directory`. El nombre del `.desktop` tiene que ser el app_id
# (`dev.noctalia.luciole`) o Wayland no asocia la ventana con su entrada.
#
# El binario no se compila aquí: CI lo construye y lo publica en la caché
# binaria del repo, así que ni nixos-pc ni loon-laptop lo construyen.
#
# Qué NO se declara y por qué:
#  - El portal FileChooser: el paquete instala `luciole.portal` y su servicio
#    D-Bus, pero elegirlo requiere un `portals.conf` completo y eso cambia el
#    selector de archivos de todo el sistema. No se pidió.
#  - `services.gvfs`: ya lo activa modules/services/udisks2, que es lo que
#    aporta Papelera, montaje de dispositivos y backends de red.
#  - Los ayudantes de runtime (ffmpeg, poppler, 7zz, bat, terminal): el wrapper
#    del paquete ya los pone en el PATH del binario.
{ pkgs, lucioleSrc, ... }:

let
  # file-roller sigue instalado para que luciole abra archivos comprimidos,
  # pero oculto de los launchers (loon-launch respeta NoDisplay=true).
  fileRollerOculto = pkgs.file-roller.overrideAttrs (old: {
    postInstall = (old.postInstall or "") + ''
      sed -i 's/^\[Desktop Entry\]$/[Desktop Entry]\nNoDisplay=true/' \
        $out/share/applications/org.gnome.FileRoller.desktop
    '';
  });
in
{
  environment.systemPackages = [
    (pkgs.callPackage ../../../pkgs/luciole { src = lucioleSrc; })
    fileRollerOculto
    pkgs.p7zip
  ];

  xdg.mime.defaultApplications = {
    "inode/directory" = "dev.noctalia.luciole.desktop";
  };
}
