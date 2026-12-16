# Paquetes binarios oficiales y pre-firmados de CachyOS para Easy Anti-Cheat
# Linux v2. No recompilan ni modifican un solo byte de los binarios firmados
# (vmlinuz, *.ko.zst, systemd-bootx64.efi.signed) para preservar intacta la
# cadena criptográfica verificada por UEFI Secure Boot, TPM 2.0 y Epic Games.
{
  lib,
  stdenv,
  stdenvNoCC,
  fetchurl,
  gnutar,
  zstd,
  kmod,
  sbsigntool,
  writeText,
  writeShellApplication,
  sbctl,
  tpm2-tools,
  openssl,
  coreutils,
  findutils,
  gnugrep,
  gnused,
  gawk,
  gzip,
  libiconv,
  systemd,
}:

let
  sources = builtins.fromJSON (builtins.readFile ./sources.json);
  inherit (sources) kernelVersion modDirVersion nvidiaVersion mirror packages;

  fetchCachyPkg =
    spec:
    fetchurl {
      url = "${mirror}/${spec.file}";
      inherit (spec) hash;
    };

  signingKey = stdenvNoCC.mkDerivation {
    pname = "cachyos-eac-signing-key";
    version = kernelVersion;
    src = fetchCachyPkg packages.signingKey;
    nativeBuildInputs = [ gnutar zstd ];
    dontUnpack = true;
    dontFixup = true;

    installPhase = ''
      mkdir -p "$out/share/cachyos-eac"
      tar --zstd -xf "$src" -C "$TMPDIR" usr/share/cachyos-eac
      cp "$TMPDIR/usr/share/cachyos-eac/cachyos-eac-ca.crt" "$out/share/cachyos-eac/"
      cp "$TMPDIR/usr/share/cachyos-eac/cachyos-eac-ca.der" "$out/share/cachyos-eac/"
    '';
  };

  bootloader = stdenvNoCC.mkDerivation {
    pname = "systemd-boot-cachyos-signed";
    version = kernelVersion;
    src = fetchCachyPkg packages.bootloader;
    nativeBuildInputs = [ gnutar zstd sbsigntool ];
    dontUnpack = true;
    dontFixup = true;

    installPhase = ''
      mkdir -p "$out"
      tar --zstd -xf "$src" -C "$TMPDIR" usr/lib/systemd/boot/efi/systemd-bootx64.efi.signed
      cp "$TMPDIR/usr/lib/systemd/boot/efi/systemd-bootx64.efi.signed" "$out/systemd-bootx64.efi.signed"

      # Verificar en tiempo de build que la firma pertenezca únicamente a CachyOS EAC CA.
      sbverify --cert "${signingKey}/share/cachyos-eac/cachyos-eac-ca.crt" "$out/systemd-bootx64.efi.signed"
    '';
  };

  kernel = lib.makeOverridable (_: stdenv.mkDerivation {
    pname = "linux-cachyos-eac";
    version = kernelVersion;
    src = fetchCachyPkg packages.kernel;
    nativeBuildInputs = [ gnutar zstd kmod sbsigntool ];
    dontUnpack = true;
    dontFixup = true;

    installPhase = ''
      mkdir -p "$out/lib/modules"
      tar --zstd -xf "$src" -C "$TMPDIR" usr/lib/modules
      cp -a "$TMPDIR/usr/lib/modules/${modDirVersion}" "$out/lib/modules/${modDirVersion}"

      # bzImage es el nombre estándar que espera NixOS en x86_64-linux.
      # Se copia sin tocarlo para conservar intacta la firma PE de CachyOS.
      cp "$out/lib/modules/${modDirVersion}/vmlinuz" "$out/bzImage"
      rm -f "$out/lib/modules/${modDirVersion}/vmlinuz"

      sbverify --cert "${signingKey}/share/cachyos-eac/cachyos-eac-ca.crt" "$out/bzImage"

      depmod -b "$out" "${modDirVersion}"

      # 26.11 agrega los módulos con kmod/aggregator y exige `modules.cer`
      # (certificados kmodigest concatenados). Los precompilados de CachyOS
      # no lo traen porque firman fuera de Nix; vacío basta, nada lo consume
      # salvo ese merge. Sin él, el agregador falla con `cp: cannot stat`.
      if [ ! -e "$out/lib/modules/${modDirVersion}/modules.cer" ]; then
        touch "$out/lib/modules/${modDirVersion}/modules.cer"
      fi
    '';

    passthru = {
      inherit modDirVersion;
      version = kernelVersion;
      # 26.11 deriva `system.boot.loader.kernelFile` de
      # `config.boot.kernelPackages.kernel.target`; el binario precompilado
      # se instala como `$out/bzImage` (nombre estándar en x86_64-linux).
      target = "bzImage";
      kernelOlder = lib.versionOlder kernelVersion;
      kernelAtLeast = lib.versionAtLeast kernelVersion;
      commonMakeFlags = [ ];
      configfile = writeText "linux-cachyos-eac-${kernelVersion}-config" ''
        CONFIG_ARCH_MMAP_RND_BITS_MAX=32
        CONFIG_ARCH_MMAP_RND_COMPAT_BITS_MAX=16
      '';
      isZen = false;
      isHardened = false;
      features = {
        efiBootStub = true;
        ia32Emulation = true;
        iwmmxt = false;
        needsCifsUtils = true;
        netfilterRPFilter = true;
      };
      # Consultas de configuración que hacen módulos NixOS (ej. BPF/EFI/KVM).
      config = {
        isEnabled = _: true;
        isYes = _: true;
        isModule = _: false;
        isSet = _: true;
        getValue = _: null;
      };
    };
  }) { };

  nvidiaOpen = stdenvNoCC.mkDerivation {
    pname = "linux-cachyos-eac-nvidia-open";
    version = "${nvidiaVersion}-${kernelVersion}";
    src = fetchCachyPkg packages.nvidiaOpen;
    nativeBuildInputs = [ gnutar zstd ];
    dontUnpack = true;
    dontFixup = true;

    installPhase = ''
      mkdir -p "$out/lib/modules/${modDirVersion}"
      tar --zstd -xf "$src" -C "$TMPDIR" usr/lib/modules/${modDirVersion}/extramodules
      cp -a "$TMPDIR/usr/lib/modules/${modDirVersion}/extramodules" \
        "$out/lib/modules/${modDirVersion}/extramodules"

      # 26.11 agrega los módulos con kmod/aggregator y exige un `.ko.cer`
      # por módulo externo. CachyOS firma fuera de Nix y no los trae;
      # vacíos bastan (el estado 26.05 contenía exactamente eso).
      for ko in "$out/lib/modules/${modDirVersion}/extramodules"/*.ko*; do
        [ -e "$ko" ] || continue
        case "$ko" in *.cer) continue;; esac
        cer="''${ko%.ko*}.ko.cer"
        [ -e "$cer" ] || touch "$cer"
      done
    '';
  };

  # Binario oficial de Epic para el servicio helper de EAC Linux v2 (requerido
  # cuando el lanzador corre en Flatpak/sandbox). `dontFixup = true` conserva el
  # ELF intacto sin patchear; `programs.nix-ld` aporta `libsystemd.so.0`.
  eacService = stdenvNoCC.mkDerivation {
    pname = "easyanticheat-eos-service";
    version = "2.0.0";
    src = fetchurl {
      inherit (sources.eacService) url hash;
    };
    dontUnpack = true;
    dontFixup = true;

    installPhase = ''
      install -Dm755 "$src" "$out/bin/easyanticheat_eos"
    '';
  };

  # Verificador de requisitos EAC Linux v2 adaptado a las rutas de NixOS
  # (/boot/EFI/nixos/*-bzImage.efi y /etc/cachyos-eac/cachyos-eac-ca.crt).
  eacStatus = writeShellApplication {
    name = "eac-status";
    runtimeInputs = [
      sbctl
      sbsigntool
      tpm2-tools
      openssl
      coreutils
      findutils
      gnugrep
      gnused
      gawk
      gzip
      libiconv
      systemd
    ];
    text = ''
      EAC_CA="${signingKey}/share/cachyos-eac/cachyos-eac-ca.crt"
      EAC_CA_NAME="CachyOS EAC CA"

      if [ "$(id -u)" -ne 0 ]; then
        echo "Error: ejecuta con sudo (sudo eac-status)." >&2
        exit 1
      fi

      failed=0
      warned=0
      ok()   { echo "[ OK ] $*"; }
      fail() { echo "[FAIL] $*"; failed=$((failed + 1)); }
      warn() { echo "[WARN] $*"; warned=$((warned + 1)); }

      cn() {
        openssl x509 -inform DER -noout -subject -nameopt multiline 2>/dev/null \
          | sed -n 's/^ *commonName *= //p'
      }

      tmp=$(mktemp -d)
      trap 'rm -rf "$tmp"' EXIT
      openssl x509 -in "$EAC_CA" -outform DER -out "$tmp/eac.der"

      if sbctl status | grep -q 'Secure Boot:.*Enabled'; then
        ok "Secure Boot is enabled"
      else
        fail "Secure Boot is disabled"
      fi

      if sbctl status | grep -q 'Setup Mode:.*Disabled'; then
        ok "Setup Mode is disabled"
      else
        fail "Firmware is in Setup Mode"
      fi

      if [ "$(cat /sys/class/tpm/tpm0/tpm_version_major 2>/dev/null || true)" = "2" ]; then
        ok "TPM 2.0 found"
      else
        fail "No TPM 2.0 found"
      fi

      if [ -d /sys/class/tpm/tpm0/pcr-sha256 ]; then
        ok "SHA-256 PCR bank is active"
      else
        fail "SHA-256 PCR bank is not active"
      fi

      sbctl --disable-landlock --quiet export-enrolled-keys --dir "$tmp/keys" >/dev/null 2>&1 || true
      enrolled=0
      for der in "$tmp"/keys/DB/*.der; do
        [ -f "$der" ] || continue
        if cmp -s "$der" "$tmp/eac.der"; then
          enrolled=1
          break
        fi
      done
      if [ "$enrolled" -eq 1 ]; then
        ok "$EAC_CA_NAME is enrolled in db"
      else
        fail "$EAC_CA_NAME is not enrolled in db"
      fi

      check_sig() {
        local file="$1" sigs
        if [ ! -f "$file" ]; then
          fail "$file is missing"
          return
        fi
        sigs=$(sbverify --list "$file" 2>/dev/null | grep -c '^signature' || true)
        if sbverify --cert "$EAC_CA" "$file" >/dev/null 2>&1 && [ "$sigs" -eq 1 ]; then
          ok "$file is signed only by CachyOS"
        else
          fail "$file signature invalid (signatures=$sigs)"
        fi
      }

      check_sig /boot/EFI/systemd/systemd-bootx64.efi
      check_sig /boot/EFI/BOOT/BOOTX64.EFI

      latest_kernel=$(find /boot/EFI/nixos -maxdepth 1 -name '*-bzImage.efi' -printf '%T@ %p\n' 2>/dev/null | sort -rn | head -n1 | cut -d' ' -f2- || true)
      if [ -n "$latest_kernel" ]; then
        check_sig "$latest_kernel"
      else
        fail "No NixOS kernel found under /boot/EFI/nixos/"
      fi

      if [[ "$(uname -r)" != *-cachyos-eac ]]; then
        echo
        echo "Boot files checked. Reboot into linux-cachyos-eac to verify the running kernel."
        exit $((failed > 0))
      fi

      on_cmdline() {
        [ "$(tr ' ' '\n' < /proc/cmdline | grep "^''${1%%=*}=" | tail -n1)" = "$1" ]
      }

      for opt in \
        "lockdown=integrity" \
        "lsm=landlock,lockdown,yama,integrity,bpf" \
        "iommu.passthrough=0" \
        "module.sig_enforce=1" \
        "sysctl.kernel.kexec_load_disabled=1"; do
        if on_cmdline "$opt"; then
          ok "cmdline: $opt"
        else
          fail "cmdline missing: $opt"
        fi
      done

      if grep -q '\[integrity\]' /sys/kernel/security/lockdown 2>/dev/null; then
        ok "Lockdown is in integrity mode"
      else
        fail "Lockdown is not in integrity mode"
      fi

      if grep -q 'bpf' /sys/kernel/security/lsm 2>/dev/null; then
        ok "BPF LSM is active"
      else
        fail "BPF LSM is not active"
      fi

      if [ "$(cat /sys/module/module/parameters/sig_enforce 2>/dev/null || true)" = "Y" ]; then
        ok "Module signatures are enforced"
      else
        fail "Module signatures are not enforced"
      fi

      if [ "$(cat /proc/sys/kernel/kexec_load_disabled 2>/dev/null || true)" = "1" ]; then
        ok "kexec is disabled"
      else
        fail "kexec is not disabled"
      fi

      if [ -r /sys/kernel/btf/vmlinux ]; then
        ok "BTF is available"
      else
        fail "BTF is not available"
      fi

      if ls /sys/kernel/iommu_groups/*/type >/dev/null 2>&1 \
        && grep -qx -e DMA -e DMA-FQ /sys/kernel/iommu_groups/*/type; then
        ok "IOMMU is enabled (DMA)"
      else
        fail "IOMMU is disabled or in passthrough mode (enable AMD-Vi / IOMMU in BIOS)"
      fi

      tpm2_eventlog /sys/kernel/security/tpm0/binary_bios_measurements > "$tmp/eventlog" 2>/dev/null || true
      verified=0
      while read -r data; do
        [ "''${#data}" -gt 32 ] || continue
        echo "''${data:32}" | tr a-f A-F | basenc --base16 -d > "$tmp/authority.der" 2>/dev/null || continue
        if cmp -s "$tmp/authority.der" "$tmp/eac.der"; then
          verified=1
        else
          name=$(cn < "$tmp/authority.der")
          if [ -n "$name" ] && [[ "$name" != Microsoft* ]]; then
            warn "PCR7 also verified by: $name"
          fi
        fi
      done < <(awk '/EventNum:/ {f=0} /EV_EFI_VARIABLE_AUTHORITY/ {f=1} f && /VariableData:/ {print $2; f=0}' \
        "$tmp/eventlog" | tr -d '"')

      if [ "$verified" -eq 1 ]; then
        ok "PCR7: Boot was verified by $EAC_CA_NAME"
      else
        fail "PCR7: Boot was NOT verified by $EAC_CA_NAME"
      fi

      echo
      if [ "$failed" -gt 0 ]; then
        echo "$failed check(s) failed."
        exit 1
      elif [ "$warned" -gt 0 ]; then
        echo "All checks passed with $warned warning(s)."
      else
        echo "All checks passed! System meets Easy Anti-Cheat Linux v2 requirements."
      fi
    '';
  };
in
{
  inherit
    sources
    signingKey
    bootloader
    kernel
    nvidiaOpen
    eacService
    eacStatus
    ;
}
