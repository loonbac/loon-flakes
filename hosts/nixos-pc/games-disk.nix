# Almacenamiento ext4 exclusivo de nixos-pc. Se identifica por UUID para no
# depender del nombre que el kernel asigne a cada disco en un arranque.
{ config, pkgs, ... }:

{
  fileSystems."${config.loon.home}/Juegos" = {
    device = "/dev/disk/by-uuid/dd98ba9a-bcf5-4062-828c-099b51b4d7a4";
    fsType = "ext4";
    options = [
      "noatime"
      "nofail"
    ];
  };

  # La raíz de un ext4 nuevo pertenece a root. Se ordena después del montaje
  # (como projects-disk-permissions) para que el chown se aplique al filesystem
  # y no compita con tmpfiles en el primer arranque.
  systemd.services.games-disk-permissions = {
    description = "Permisos del disco de juegos";
    wantedBy = [ "multi-user.target" ];
    requires = [ "home-${config.loon.username}-Juegos.mount" ];
    after = [ "home-${config.loon.username}-Juegos.mount" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      ${pkgs.coreutils}/bin/chown ${config.loon.username}:users ${config.loon.home}/Juegos
      ${pkgs.coreutils}/bin/chmod 0755 ${config.loon.home}/Juegos
    '';
  };

  # `Datos` vive en el disco raíz, no en el de juegos: lo crea y lo ajusta
  # tmpfiles (sin montaje propio) para que el usuario pueda escribir.
  systemd.tmpfiles.rules = [
    "d ${config.loon.home}/Datos 0755 ${config.loon.username} users -"
  ];
}
