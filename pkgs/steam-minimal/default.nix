# Steam mínimo como motor de Aurora: instala el cliente oficial de Valve
# (bootstrap + runtime que Steam descarga en ~/.local/share/Steam) pero sin
# entrada .desktop, sin iconos de menú y sin servicios/autostart. Aurora lo
# reutiliza en disco para Proton, Steamworks, el host headless y el runtime de
# juegos nativos; el cliente oficial no se abre ni queda en segundo plano.
{ steam, steam-unwrapped }:

let
  # El .desktop vive en steam-unwrapped/share/applications/steam.desktop y el
  # wrapper de pkgs.steam enlaza todo su share. Lo quitamos en el origen para
  # que el app launcher no muestre Steam.
  steamUnwrappedMinimal = steam-unwrapped.overrideAttrs (old: {
    postInstall = (old.postInstall or "") + ''
      # El .desktop real y el symlink que steam-unwrapped deja en lib/steam.
      rm -f "$out/share/applications/steam.desktop" "$out/lib/steam/steam.desktop"
    '';
  });
in
steam.override {
  steam-unwrapped = steamUnwrappedMinimal;
}
