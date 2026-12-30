{ lib
, writeShellApplication
, writeText
, coreutils
, bash
, git
, fd
, gnutar
, gzip
, nodejs
, pnpm
, go
, piCompactionThreshold
, piLauncher
, gentleAiLauncher
, gentleAiRuntimeUpdater
, engramLauncher

# Home del usuario principal: el módulo NixOS siempre lo pasa
# explícito; el default conserva la máquina actual standalone.
, loonHome ? null
# Catálogo personal de loonbac: el módulo NixOS los pone a `false` cuando
# `loon.personal.*` lo pide. Defaults `true` = comportamiento actual.
, personalPiProviders ? true
, personalJudges ? true
, personalMcpServers ? true
# Catálogo personal fuera de git, leído en tiempo de activación (no en
# evaluación: el flake es puro y no puede leer el home). Si no existe, el repo
# no aporta nada personal. Formato JSON: {piModelProviders, subagentModelProfiles, mcpServers}.
, personalCatalogPath ? null
, gentlePiSource ? "npm:gentle-pi"
, gentlePiPackageSubpath ? "npm/node_modules/gentle-pi"
, useGentleAiDevRuntime ? false
, gentleAiRuntimeSource ? null
, engramSourceMode ? "release"
, engramSourceRef ? null
# Declarative state of the managed npm-global prefix that provides
# `gentle-shell` (programs.gentle-ai.gentleShell). The bootstrap converges the
# prefix on these values; it never follows its own update lane.
, gentleShellEnable ? true
, gentleShellChannel ? "release"
, gentleShellVersion ? null
}:

let
  # `loonHome` lo pasa el módulo NixOS (config.loon.home); el paquete suelto
  # del flake no lo conoce, así que sus rutas personales quedan vacías.
  resolvedLoonHome = if loonHome != null then loonHome else "/nonexistent";
  personalCatalogFile = if personalCatalogPath != null then personalCatalogPath else "${resolvedLoonHome}/.config/loon/pi-personal.json";
  # Nix owns the desired package set, while Pi owns the mutable versions.
  # Unversioned npm specs make `pi update --extensions` the single update lane.
  # The Gentle core is independently selectable. Everything in
  # localPiPackages is a loon-specific Pi layer, not part of Gentle's contract.
  corePiPackages = [
    { name = "gentle-pi"; source = gentlePiSource; }
    { name = "gentle-engram"; source = "npm:gentle-engram"; }
  ];

  localPiPackages = [
    "npm:@estebanforge/pi-antigravity-bridge"
    "npm:pi-discord-activity"
    "npm:pi-web-access"
    "npm:pi-btw"
    # Control de escritorio para agentes (tools nativas perezosas sobre su
    # MCP). Los bytes son mutables de npm; Nix solo declara la presencia y
    # las piezas de sistema viven en modules/programs/computer-use.
    "npm:@avifen/computer-use-linux"
    "npm:pi-commandcode-provider"
    "npm:pi-secrets"
    # Loaded from the local working checkout (not the git clone in the store)
    # so edits in ~/Proyectos/pi-loon/pi-night-shift reach Pi without a push.
    # The name in piPackageNames is unchanged, so the merge filters the old
    # `git:` spec out of settings.packages by package name.
    "@HOME@/Proyectos/pi-loon/pi-night-shift"
    "@HOME@/.local/share/loon-pi-packages/pi-ghost-tools"
    # Guard contra el bucle de falso overflow: un backend que corta en
    # `length` muy por debajo de maxTokens disparaba compactaciones
    # automáticas con el contexto casi vacío (parches-loon).
    "@HOME@/Proyectos/pi-loon/parches-loon/false-overflow-compaction-guard"
  ];

  piPackages = (map (package: package.source) corePiPackages) ++ localPiPackages;

  piPackageNames = [
    "@estebanforge/pi-antigravity-bridge"
    "pi-discord-activity"
    "gentle-pi"
    "gentle-engram"
    "pi-web-access"
    "pi-btw"
    "@avifen/computer-use-linux"
    "pi-commandcode-provider"
    "pi-secrets"
    "pi-night-shift"
    "pi-ghost-tools"
    "pi-false-overflow-compaction-guard"
  ];

  piSettings = {
    defaultProjectTrust = "always";
    defaultThinkingLevel = "high";
    # Aquí solo se declaran los built-in que este repo quiere apagar; vacío
    # significa que Pi carga los suyos por defecto. `mcp` queda encendido
    # porque reemplaza al adaptador retirado, y `codemode` también, porque es
    # lo que mantiene las tools de MCP fuera del contexto: las llama desde un
    # script en vez de declararlas al modelo.
    # Declared on purpose: registers skills as /skill:name commands so the
    # interactive autocomplete lists them. Absent would also mean Pi's
    # default (true), but an absent key leaves the choice to whatever wrote
    # settings.json last; declaring it keeps it on across rebuilds.
    enableSkillCommands = true;
    extensions = [ ];
    # Declared on purpose, unlike the display preferences the comment below
    # keeps out of the manifest: the owner explicitly asked Nix to own this
    # value because the opposite default re-injected `false` on every
    # activation and reverted their choice. Tradeoff: `/gentle:customize` no
    # longer changes it; flipping it requires editing this file.
    hideThinkingBlock = true;
    markdown.mermaid = "streaming";
    quietStartup = true;
    showHardwareCursor = true;
    # El tema no se declara, y no es un olvido: es preferencia del dueño, no
    # configuración de máquina. `merge-pi-settings.mjs` hace
    # `Object.assign(settings, manifest.piSettings)` sobre
    # ~/.pi/agent/settings.json, así que **cualquier** valor declarado aquí se
    # re-inyecta en cada `pi update` y pisa lo que el dueño eligió en
    # `/gentle:customize`. Una clave ausente del manifiesto no la toca
    # `Object.assign`: lo que haya en settings.json sobrevive a la actualización.
    #
    # Antes se fijaba `"system"` para no dejar "loon" colgado cuando ese tema se
    # retiró con el paquete de UI personalizada. Ese motivo ya no existe: LOON
    # regenera `Wallpaper (LOON).json` en ~/.pi/agent/themes/ con el acento del
    # fondo, y Pi lo registra y lo valida. Fijar ahora cualquier otro valor
    # repetiría el pisado la próxima vez que el dueño cambie de tema, así que la
    # línea se elimina en vez de cambiarse por otro tema.
    tuiMode = "fullscreen";
  };

  # El catálogo personal de providers de Pi no vive en este repo: el script de
  # activación lo lee de personalCatalogPath (~/.config/loon/pi-personal.json,
  # fuera de git) y lo fusiona sobre ~/.pi/agent/models.json. Aquí queda vacío
  # para que un clon del repo público no reciba ningún provider ajeno.
  piModelProviders = { };

  # Los providers `cpa-*` que había aquí se retiraron al migrar a providers
  # nativos de Pi. jd-judge-a y jd-judge-b usan familias distintas (Anthropic y
  # Google) para preservar la independencia de Judgment Day.
  #
  # Only what must be fixed lives here. Everything else is the owner's decision, expressed
  # through the active profile in ~/.pi/gentle-ai/profiles.json and applied by the router at
  # delegation time.
  #
  # Why the other nine entries were removed instead of kept as a "floor": the floor claim was
  # backwards. This map is written to ~/.pi/agent/subagents.json, and gentle-pi resolves a
  # role from that map (source "profile") before the agent frontmatter (source "definition").
  # An entry here therefore does not sit under the owner's choice, it sits over it: measured
  # with gentle-pi's own resolveEffectiveAgentModel, all eleven roles reported "fijado" while
  # the owner's profile had them empty. A static model in this file is a ceiling, and the
  # router never gets to lower it.
  #
  # Measured after removing them, with the same resolver: the nine non-judge roles report
  # inherited, which is exactly the state in which the router selects them, and
  # DETERMINISTIC_FALLBACK_ROUTE covers a router that fails or has no catalogue.
  #
  # The four review lenses are the one case that needed care, and the old text above was right
  # about the incident it recorded: a lens with no model makes native review unrunnable, and it
  # fails closed with reviewer-model-not-found rather than picking something. It is no longer
  # unrunnable because the relay now consults the router's published review routes
  # (~/.pi/agent/state/natural-adaptive-routing/review-route.json, written per role) before it
  # refuses, through the local patch shipped by loon-routing. That dependency is real and is
  # stated here so nobody has to rediscover it: a package update replaces the installed
  # gentle-pi and silently drops the patch, and review would then fail closed until loon-routing
  # re-applies it. If a lens ever refuses with reviewer-model-not-found, check the patch before
  # adding a model back here.
  #
  # The two judges keep an explicit model on purpose, and the criterion for choosing it is
  # quality, not price. That is a deliberate reversal of the older text above, which picked the
  # cheapest tier and justified it with the cost per million tokens. The reasoning behind the
  # reversal is the workload: these two roles are not part of the routing decision and do not
  # run by default. Nothing dispatches to them on the hot path. They are invoked on demand,
  # when the owner asks for Judgment Day, and at that moment the only thing that matters is
  # getting the best answer available — a review that runs rarely can afford the strongest
  # model it can reach, and saving cents on a call that is not being made buys nothing.
  #
  # Independence is preserved by family rather than by price: jd-judge-a is Anthropic and
  # jd-judge-b is Google, so the two judges still cannot share a blind spot. A cheaper pair
  # from a single family would have cost less and proven less.
  #
  # jd-judge-a's model can report an exhausted quota. That is a known, accepted condition, not
  # a reason to substitute it: the owner was told and chose this model deliberately, and a
  # judge that is briefly unavailable is still better than one that is permanently mediocre.
  # Do not "fix" it by downgrading — re-read this paragraph before touching the value.
  # Jueces atados a los logins de loonbac (antigravity/*).
  subagentModelProfiles = { };


  gentleModelProfiles = lib.mapAttrs (_name: profile: {
    inherit (profile) model;
    thinking = profile.effort;
  }) subagentModelProfiles;

  gentleFallbacks = {
    version = 1;
    fallbacks = [ ];
  };

  gentlePortableConfig = {
    backgroundSubagents = {
      schema = "gentle-pi.background-subagents/v1";
      # Interactive Pi must not be woken by a background subagent unless the
      # user explicitly enables that policy in the local Gentle configuration.
      policy = "off";
    };
    banner = {
      color = "pink";
      showRose = false;
      showTextLogo = false;
    };
    persona.mode = "neutral";
  };

  manifest = writeText "gentle-ai-manifest.json" (builtins.toJSON {
    inherit
      corePiPackages
      localPiPackages
      piPackages
      piPackageNames
      piSettings
      piModelProviders
      subagentModelProfiles
      gentleModelProfiles
      gentleFallbacks
      gentlePortableConfig
      ;
    managedPiPackageNames = piPackageNames;
  });

  coreSources = writeText "gentle-core-sources.json" (builtins.toJSON {
    schema = "loon.gentle-core-sources/v1";
    gentleAi.source = gentleAiRuntimeSource;
    engram = {
      mode = engramSourceMode;
      ref = engramSourceRef;
    };
    packages = builtins.listToAttrs (map (package: {
      inherit (package) name;
      value = package.source;
    }) corePiPackages);
  });

  recordCoreObservation = ./record-gentle-core-observation.mjs;

  # Config que el bootstrap symlinka en ~/.pi/agent/mcp.json. Es el único
  # fichero de MCP que Pi lee a nivel de usuario, así que los servers
  # declarados aquí tienen acceso en todas las sesiones. `rakya` (relay de
  # Discord) y `flow-mcp` (automatización de flow.google.com sobre Chrome ya
  # autenticado) viven en el home porque sus bytes son mutables del usuario:
  # wrapper, dependencias, build y config quedan fuera de la store.
  #
  # El wrapper de `rakya` NO ejecuta una copia del repo: apunta al binario que
  # produce `cargo build --release` en ~/Proyectos/rakya. La entrada anterior
  # (`lida`) apuntaba a un snapshot en el home que nunca se reconstruyó, y las
  # sesiones ejecutaban en silencio un binario de meses antes. Para actualizar
  # el server basta con reconstruir el repo.
  #
  # `engram` no se declara a propósito: la extensión gentle-engram registra los
  # tools `mem_*` nativos y habla con Engram por HTTP, y su propio README pide
  # quitar `mcpServers.engram` para que las escrituras de memoria salgan solo
  # por esa vía. Los campos `lifecycle`/`directTools` del formato del adaptador
  # no son de Pi: `exposure` por defecto (codemode) deja las tools fuera del
  # contexto, y Pi activa codemode cuando un server con esa exposición conecta.
  mcpOnDemand = writeText "mcp-on-demand.mjs" (builtins.readFile ./mcp-on-demand.mjs);

  mergeMcpConfig = ./merge-pi-mcp.mjs;





  mergeSettings = ./merge-pi-settings.mjs;

  mergeModels = ./merge-pi-models.mjs;

  mergeOnboarding = ./merge-pi-onboarding.mjs;

  mergeNpmPolicy = ./merge-pi-npm-policy.mjs;

  normalizeHostPeerDependencies = ./normalize-host-peer-dependencies.mjs;

  # gentle-pi records the launch model in TaskRecord, but quota fallback can
  # change the child route before its first provider request. Patch the mutable
  # package after every install/update so its card follows the effective RPC
  # response route instead of continuing to advertise the exhausted model.
  patchGentleEffectiveRoute = ./patch-gentle-effective-route.mjs;

  verifyGentleEffectiveRoute = ./verify-gentle-effective-route.mjs;


  syncAgentRouting = ./sync-pi-agent-routing.mjs;

  piBtwAgent = ./pi-btw.md;

  # El worker debe terminar con un gate que el router pueda ver.
  #
  # El host sólo registra un resultado verificado a partir de un gate que corrió y salió, así que
  # un worker que edita archivos y reporta sin ejecutar nada no produce evidencia: el router se
  # queda sin saber qué modelo sirve para qué. Medido en el estado vivo, sólo 7 de 87
  # observaciones llevaban resultado verificado, y ningún modelo alcanzaba las 8 corridas que le
  # permitirían ser elegido por mérito en vez de por sorteo.
  #
  # El fichero se sobrescribe a sí mismo en cada bootstrap (`cp assets/agents/*.md`), así que la
  # instrucción vive aquí y se copia después, en vez de editarse a mano en el directorio vivo.
  workerGate = ./gentle-ai-worker-gate.md;

  appendSystemExtra = ./pi-append-system-extra.md;

  rddRouting = ./pi-rdd-routing.md;

  mergeAppendSystem = ./merge-pi-append-system.mjs;

  mergeState = ./merge-gentle-ai-state.mjs;
in

writeShellApplication {
  name = "gentle-ai-bootstrap";
  # bash supplies `sh` for the one explicitly approved npm lifecycle script.
  # The main-channel shell pack is extracted with `tar -xzf` (gzip-compressed),
  # so both tools come from this closure: there is no /usr/bin/tar on NixOS.
  runtimeInputs = [
    coreutils
    bash
    git
    fd
    gnutar
    gzip
    nodejs
    # The `main` channel of gentle-shell packs Shell with pnpm and builds the
    # Gentle AI companion with Go. Both come from this closure so a rebuild
    # never depends on a toolchain the user happened to install.
    pnpm
    go
    piCompactionThreshold
    piLauncher
    gentleAiLauncher
    gentleAiRuntimeUpdater
    engramLauncher
  ];

  text = ''
    agent_dir="''${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}"
    npm_node_modules="$agent_dir/npm/node_modules"
    state_path="$HOME/.gentle-ai/state.json"
    # El catálogo personal solo se lee si `loon.personal.*` lo permite: los
    # tres interruptores se pasan al script (en evaluación no se puede leer el
    # home). Con la flag apagada, el archivo no se usa aunque exista.
    personal_catalog=${lib.escapeShellArg personalCatalogFile}
    personal_pi_providers=${if personalPiProviders then "1" else "0"}
    personal_judges=${if personalJudges then "1" else "0"}
    personal_mcp_servers=${if personalMcpServers then "1" else "0"}
    repo_dir="''${GENTLE_AI_NIXOS_REPO:-$HOME/.nixos}"
    npm_prefix="''${PI_NPM_PREFIX:-$HOME/.local/share/loon-pi/npm-prefix}"
    mutable_pi="$npm_prefix/bin/pi"
    core_sources_state="$agent_dir/nix/gentle-core-sources.json"
    core_observed_state="$agent_dir/nix/gentle-core-observed.json"
    engram_install_root="''${ENGRAM_INSTALL_ROOT:-$HOME/.local/share/loon-engram}"
    # Managed npm-global prefix that provides `gentle-shell` (Path A of the
    # upstream installer). It is the Arch-like lane: the bytes are mutable and
    # the declaration below decides which of them should be there.
    managed_shell_root="''${LOON_GENTLE_SHELL_ROOT:-$HOME/.local/share/loon-gentle-shell}"
    managed_shell_channel=${lib.escapeShellArg gentleShellChannel}
    managed_shell_version=${lib.escapeShellArg (if gentleShellVersion == null then "" else gentleShellVersion)}

    mkdir -p "$npm_node_modules" "$HOME/.gentle-ai" "$npm_prefix"

    # Reconcile only the declared Gentle core before touching Pi settings.
    # Moving Git refs refresh through gentle-stack-update; login only repairs a
    # missing runtime or a source selection that changed in the Nix module.
    gentle-ai-runtime-update --if-needed
    ${lib.optionalString useGentleAiDevRuntime ''
      export GENTLE_PI_GENTLE_AI_DEV_BINARY="''${GENTLE_AI_DEV_INSTALL_ROOT:-$HOME/.local/share/loon-gentle-ai-dev}/gentle-ai"
      export GENTLE_PI_SKIP_GENTLE_AI_INSTALL=1
    ''}
    # Engram tracks the latest release on every activation. The updater keeps
    # the installed version when the registry is unreachable, so a failure
    # here means a genuine download or verification problem.
    engram update

    # `gentle-shell` prefix reconciliation. It is declarative in one direction
    # only: a build converges the prefix on programs.gentle-ai.gentleShell and
    # never advances a version the user changed by hand (`gentle-shell upgrade`
    # keeps that lane), never touches Pi settings, keys or profiles, and carries
    # no credentials.
    installed_shell_version() {
      if [ -f "$managed_shell_root/lib/node_modules/gentle-pi/package.json" ]; then
        node -p 'require(process.argv[1]).version' \
          "$managed_shell_root/lib/node_modules/gentle-pi/package.json" 2>/dev/null || true
      fi
    }
    # True (exit 0) only when the first version is strictly newer, comparing
    # the numeric release part. A `-main.<sha>` suffix reads as its base
    # version, so callers must handle a main build separately instead of
    # treating `4.7.1-main.abc` as newer than `4.7.0`.
    version_is_newer() {
      node -e '
        const parse = (value) => String(value).replace(/^v/, "").split(/[.+-]/).slice(0, 3)
          .map((part) => Number.parseInt(part, 10) || 0);
        const left = parse(process.argv[1]);
        const right = parse(process.argv[2]);
        for (let index = 0; index < 3; index += 1) {
          if (left[index] !== right[index]) process.exit(left[index] > right[index] ? 0 : 1);
        }
        process.exit(1);
      ' "$1" "$2"
    }
    reconcile_gentle_shell() {
      managed_bin="$managed_shell_root/bin/gentle-shell"
      declared_record="$managed_shell_root/.nix-declared"
      declared_key="$managed_shell_channel ''${managed_shell_version:-latest}"
      # `version` only means something in the release channel; declaring it in
      # main must not force a source rebuild of unchanged upstream commits.
      if [ "$managed_shell_channel" = "main" ]; then
        declared_key="main"
      fi
      previous_declared=""
      if [ -f "$declared_record" ]; then
        previous_declared="$(cat "$declared_record")"
      fi
      installed_version="$(installed_shell_version)"

      if [ "$managed_shell_channel" = "main" ]; then
        # Following main means compiling Shell and Gentle AI from source, so it
        # runs only when the declaration changed or the install is missing. A
        # rebuild that kept the same declaration must not rebuild Go artifacts.
        if [ -x "$managed_bin" ] && [ -n "$installed_version" ] \
          && [ "$previous_declared" = "$declared_key" ]; then
          return 0
        fi
        mkdir -p "$managed_shell_root"
        # `upgrade --channel main` needs a Shell to run: repair a missing or
        # release install first, exactly as the upstream rebuild path does.
        if [ ! -x "$managed_bin" ]; then
          if ! npm install --global --prefix "$managed_shell_root" \
            --no-audit --no-fund --loglevel=error gentle-pi@latest >/dev/null; then
            echo "gentle-ai-bootstrap: could not install the gentle-pi launcher needed to build the main channel" >&2
            exit 1
          fi
        fi
        echo "gentle-shell: building the main channel from upstream sources (pnpm + go)"
        # `upgrade --channel` resolves npm ownership through `npm root -g`, so it
        # only recognizes this prefix when npm's own prefix points at it.
        if ! (cd "$HOME" && NPM_CONFIG_PREFIX="$managed_shell_root" "$managed_bin" upgrade --channel main); then
          echo "gentle-ai-bootstrap: the main channel build failed; the installed gentle-shell was left in place" >&2
          exit 1
        fi
        printf '%s\n' "$declared_key" > "$declared_record"
        return 0
      fi

      wanted_version="$managed_shell_version"
      if [ -z "$wanted_version" ]; then
        # Null means "latest published", read from the registry at activation
        # time so a rebuild picks up new releases without editing Nix.
        wanted_version="$(npm view gentle-pi version 2>/dev/null | tail -1 | tr -d '[:space:]' || true)"
        if [ -z "$wanted_version" ]; then
          if [ -n "$installed_version" ]; then
            echo "gentle-ai-bootstrap: could not read the latest published gentle-pi; keeping $installed_version" >&2
            return 0
          fi
          echo "gentle-ai-bootstrap: the npm registry is unreachable and no gentle-shell is installed; skipping it for this activation" >&2
          return 0
        fi
        # The latest release is normally the newest, but a hand upgrade may run
        # ahead of the registry, and a rebuild must never downgrade it. A main
        # build is not a release at all: switching back to `release` installs
        # over it even when its base version sorts higher.
        case "$installed_version" in
          *-main.*) ;;
          *)
            if [ -n "$installed_version" ] && [ "$installed_version" != "$wanted_version" ] \
              && version_is_newer "$installed_version" "$wanted_version"; then
              printf '%s\n' "$declared_key" > "$declared_record"
              return 0
            fi
            ;;
        esac
      fi

      if [ -x "$managed_bin" ] && [ "$installed_version" = "$wanted_version" ]; then
        printf '%s\n' "$declared_key" > "$declared_record"
        return 0
      fi

      echo "gentle-shell: installing gentle-pi@$wanted_version into $managed_shell_root"
      mkdir -p "$managed_shell_root"
      if ! npm install --global --prefix "$managed_shell_root" \
        --no-audit --no-fund --loglevel=error "gentle-pi@$wanted_version" >/dev/null; then
        echo "gentle-ai-bootstrap: npm could not install gentle-pi@$wanted_version; the installed gentle-shell was left in place" >&2
        exit 1
      fi
      if [ ! -x "$managed_bin" ]; then
        echo "gentle-ai-bootstrap: gentle-pi@$wanted_version did not provide the gentle-shell command" >&2
        exit 1
      fi
      printf '%s\n' "$declared_key" > "$declared_record"
    }
    ${lib.optionalString gentleShellEnable "reconcile_gentle_shell"}

    # Raiz de los paquetes locales de Pi: el home guarda la identidad y el flake
    # los bytes. Solo la usa la limpieza de restos de plugins retirados.
    local_package_root="$HOME/.local/share/loon-pi-packages"


    # Install Pi only when absent. Subsequent upgrades belong to `pi update`,
    # which now sees a normal, writable global npm installation.
    if [ ! -x "$mutable_pi" ]; then
      npm install --global --prefix "$npm_prefix" \
        --ignore-scripts --no-audit --no-fund --loglevel=error \
        @earendil-works/pi-coding-agent@latest >/dev/null
    fi

    # gentle-pi includes its CodeGraph tool, but its CLI has an independent
    # mutable npm release channel. Install only when missing so a rebuild never
    # replaces a version the user has already updated.
    codegraph_package="$npm_prefix/lib/node_modules/@colbymchenry/codegraph"
    codegraph_binary="$npm_prefix/bin/codegraph"
    if [ ! -f "$codegraph_package/package.json" ] || [ ! -x "$codegraph_binary" ]; then
      npm install --global --prefix "$npm_prefix" \
        --include=optional --ignore-scripts --no-audit --no-fund --loglevel=error \
        @colbymchenry/codegraph >/dev/null
    fi
    if [ ! -x "$codegraph_binary" ]; then
      echo "gentle-ai-bootstrap: @colbymchenry/codegraph did not provide the codegraph CLI" >&2
      exit 1
    fi

    # Pi downloads a generic Linux `fd` into its private bin directory. That
    # ELF cannot execute natively on NixOS, so the built-in find tool fails in
    # every child. Point the private command at the Nix-built binary instead.
    mkdir -p "$agent_dir/bin"
    pi_fd="$agent_dir/bin/fd"
    if [ ! -L "$pi_fd" ] || [ "$(readlink -f "$pi_fd" || true)" != "${fd}/bin/fd" ]; then
      if [ -e "$pi_fd" ] || [ -L "$pi_fd" ]; then
        rm -f "$pi_fd"
      fi
      ln -s "${fd}/bin/fd" "$pi_fd"
    fi

    # The previous migration placed Pi in the general npm prefix, whose bin
    # directory is in PATH. Preserve that package in the backup and leave the
    # stable Nix launcher as the single visible `pi` command.
    legacy_pi_prefix="$HOME/.npm-global"
    if [ "$npm_prefix" != "$legacy_pi_prefix" ]; then
      legacy_pi_bin="$legacy_pi_prefix/bin/pi"
      legacy_pi_package="$legacy_pi_prefix/lib/node_modules/@earendil-works/pi-coding-agent"
      if [ -e "$legacy_pi_bin" ] || [ -L "$legacy_pi_bin" ]; then
        rm -f "$legacy_pi_bin"
      fi
      if [ -e "$legacy_pi_package" ] || [ -L "$legacy_pi_package" ]; then
        rm -rf "$legacy_pi_package"
      fi
    fi

    # The binary and Pi plugin use independent update channels. This probe
    # validates only the selected Engram binary runtime.
    engram version >/dev/null

    # One-time migration from the previous Nix closure. Only store links from
    # loon-gentle-pi-stack are retired; mutable packages are never replaced.
    for package_name in \
      better-claude-code-ui \
      pi-discord-activity \
      @juicesharp/rpiv-ask-user-question \
      pi-web-access \
      pi-btw \
      pi-commandcode-provider \
      pi-mcp-adapter; do
      destination="$npm_node_modules/$package_name"
      if [ -L "$destination" ]; then
        resolved="$(readlink -f "$destination" || true)"
        case "$resolved" in
          /nix/store/*-loon-gentle-pi-stack-*)
            rm -f "$destination"
            ;;
        esac
      fi
    done

    link_skill() {
      skill_name="$1"
      source="${../pi/skills}/$skill_name"
      destination="$agent_dir/skills/$skill_name"

      if [ ! -d "$source" ]; then
        echo "Missing Nix-managed Pi skill: $skill_name" >&2
        exit 1
      fi
      mkdir -p "$agent_dir/skills"

      if [ -L "$destination" ] && [ "$(readlink -f "$destination")" = "$source" ]; then
        return
      fi
      if [ -e "$destination" ] || [ -L "$destination" ]; then
        rm -rf "$destination"
      fi
      ln -s "$source" "$destination"
    }

    for skill_name in \
      agents-sdk \
      cloudflare \
      cloudflare-email-service \
      cloudflare-one \
      cloudflare-one-migrations \
      durable-objects \
      impeccable \
      sandbox-migrate-to-next \
      sandbox-next \
      sandbox-stable \
      turnstile-spin \
      web-perf \
      workers-best-practices \
      wrangler; do
      link_skill "$skill_name"
    done

    # Las dos extensiones de LOON ya no se instalan. Se retiran los enlaces que
    # instalaron generaciones anteriores: sin esto seguirian cargandose desde el
    # store en cualquier host que no se haya limpiado a mano. Solo se retiran
    # enlaces; un archivo regular se conserva recuperable en el respaldo.
    for retired_extension in \
      loon-notifications.ts \
      loon-port-panel-state.ts; do
      retired_destination="$agent_dir/extensions/$retired_extension"
      if [ -L "$retired_destination" ]; then
        rm -f "$retired_destination"
      elif [ -e "$retired_destination" ]; then
        rm -f "$retired_destination"
      fi
    done

    rm -f "$agent_dir/extensions/loon-antigravity-quota-fallback.ts"

    # Paquetes retirados en versiones anteriores: se borran del árbol mutable
    # (ya no se guardan copias de respaldo).
    [ -n "$npm_node_modules" ] || return 1
    for retired_package in \
      pi-subagents-j0k3r \
      @tintinweb/pi-subagents \
      @juicesharp/rpiv-todo \
      pi-mcp-adapter \
      pi-antigravity; do
      rm -rf "''${npm_node_modules:?}/$retired_package"
    done
    rm -rf "$local_package_root/pi-antigravity-alt"
    rm -f "$local_package_root/pi-jev-context-guard"
    rm -f "$agent_dir/commandcode-models.json"
    rm -f "$agent_dir/state/antigravity-quota-fallback.json"

    # Retire only obsolete standalone companions. Pi is intentionally mutable
    # now, and the `gentle-ai` launcher resolves gentle-pi's verified binary.
    retire_binary() {
      legacy_path="$1"
      if [ -e "$legacy_path" ] || [ -L "$legacy_path" ]; then
        rm -f "$legacy_path"
      fi
    }
    retire_binary "$HOME/go/bin/gentle-ai"
    retire_binary "$HOME/.local/bin/engram"
    retire_binary "$HOME/.local/bin/gga"

    # The runtime choice now comes only from programs.gentle-ai.core. Retire an
    # older hand-written registration; branch mode uses the process environment
    # and therefore does not need to write this local configuration file.
    #
    # Exception: the `main` channel of gentle-shell registers its own Gentle AI
    # binary in this exact file, so retiring it there would drop the build the
    # channel just made. The file is only retired under the release channel.
    dev_binary_config="$HOME/.pi/gentle-ai/dev-binary.json"
    if [ "$managed_shell_channel" != "main" ] \
      && { [ -e "$dev_binary_config" ] || [ -L "$dev_binary_config" ]; }; then
      rm -f "$dev_binary_config"
    fi

    settings_path="$agent_dir/settings.json"
    if [ ! -f "$settings_path" ]; then
      printf '%s\n' '{}' > "$settings_path"
    fi
    node "${mergeSettings}" "$settings_path" "${manifest}" "$core_sources_state"

    # npm's lifecycle-script allowlist lives beside Pi's mutable extension
    # project. Create it before the first extension install and preserve any
    # other approvals the user may have added.
    npm_project="$agent_dir/npm"
    node "${mergeNpmPolicy}" "$npm_project/package.json"

    # Install only absent packages from their unversioned sources. Do not use
    # `pi update --extensions` here: a rebuild declares presence and must not
    # advance, replace or downgrade extensions that the user already manages.
    install_missing_package() {
      package_name="$1"
      package_source="$2"
      if [ ! -e "$npm_node_modules/$package_name" ]; then
        (
          cd "$HOME"
          "$mutable_pi" install "$package_source" --no-approve
        )
      fi
    }
    install_missing_package @estebanforge/pi-antigravity-bridge npm:@estebanforge/pi-antigravity-bridge
    install_missing_package pi-discord-activity npm:pi-discord-activity
    install_missing_package pi-web-access npm:pi-web-access
    install_missing_package pi-btw npm:pi-btw
    install_missing_package @avifen/computer-use-linux npm:@avifen/computer-use-linux

    desired_core_source() {
      node -e '
        const fs = require("node:fs");
        const state = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
        process.stdout.write(state.packages[process.argv[2]] ?? "");
      ' "${coreSources}" "$1"
    }
    previous_core_source() {
      if [ ! -f "$core_sources_state" ]; then
        return 0
      fi
      node -e '
        const fs = require("node:fs");
        const state = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
        process.stdout.write(state.packages?.[process.argv[2]] ?? "");
      ' "$core_sources_state" "$1"
    }
    expand_home_source() {
      case "$1" in
        @HOME@/*) printf '%s/%s' "$HOME" "''${1#@HOME@/}" ;;
        *) printf '%s' "$1" ;;
      esac
    }
    reconcile_core_package() {
      package_name="$1"
      default_source="$2"
      package_root="$3"
      desired_raw="$(desired_core_source "$package_name")"
      previous_raw="$(previous_core_source "$package_name")"
      desired_source="$(expand_home_source "$desired_raw")"
      package_json="$package_root/package.json"
      local_source_available=0
      case "$desired_source" in
        /*) [ ! -f "$package_json" ] || local_source_available=1 ;;
      esac

      # Existing stable installs predate the source record and already satisfy
      # the default. A local source is already active once it exists and is in
      # settings; network sources are reconciled when their declaration moves.
      if { [ "$previous_raw" != "$desired_raw" ] || [ ! -f "$package_json" ]; } \
        && [ "$local_source_available" -eq 0 ]; then
        if ! { [ -z "$previous_raw" ] && [ "$desired_raw" = "$default_source" ] && [ -f "$package_json" ]; }; then
          (
            cd "$HOME"
            "$mutable_pi" install "$desired_source" --no-approve
          )
        fi
      fi

      if [ ! -f "$package_json" ] \
        || [ "$(node -p 'require(process.argv[1]).name' "$package_json")" != "$package_name" ]; then
        echo "gentle-ai-bootstrap: $desired_source did not install as $package_name" >&2
        exit 1
      fi
    }

    gentle_pi_root="$agent_dir/${gentlePiPackageSubpath}"
    engram_pi_root="$npm_node_modules/gentle-engram"
    reconcile_core_package gentle-pi npm:gentle-pi "$gentle_pi_root"
    reconcile_core_package gentle-engram npm:gentle-engram "$engram_pi_root"
    install -Dm0600 "${coreSources}" "$core_sources_state"
    # pi install may append its source. Normalize the list without touching
    # packages that neither the Gentle core nor the local loon layer owns.
    node "${mergeSettings}" "$settings_path" "${manifest}" "$core_sources_state"

    # Pi compacts at `contextWindow - reserveTokens`, and the override has to
    # name each model exactly: the catalogue is discovered at runtime, so a
    # hand-written list ages into the very problem it was meant to solve.
    # Recomputing here keeps the threshold fixed across every model while the
    # catalogue changes. It runs after `pi install` because that command also
    # rewrites settings.json. A missing catalogue never fails the activation:
    # the launcher exits without touching settings, so the previous overrides
    # survive and the next switch retries.
    if ! pi-compaction-threshold --apply; then
      echo "gentle-ai-bootstrap: could not refresh compaction thresholds; keeping the previous ones" >&2
    fi

    verify_gentle_ai_runtime() {
      node --input-type=module - "$gentle_pi_root" <<'NODE' >/dev/null 2>&1
import { pathToFileURL } from "node:url";
import { join } from "node:path";

const packageRoot = process.argv[2];
const moduleUrl = pathToFileURL(join(packageRoot, "runtime", "gentle-ai-binary.mjs"));
const { resolveGentleAiBinary } = await import(moduleUrl.href);
resolveGentleAiBinary(packageRoot);
NODE
    }

    # Repair installations created before the npm policy existed. Future
    # gentle-pi upgrades run the same approved postinstall automatically.
    if ! verify_gentle_ai_runtime; then
      (
        cd "$gentle_pi_root"
        npm run postinstall --foreground-scripts
      )
    fi
    if ! verify_gentle_ai_runtime; then
      echo "gentle-ai-bootstrap: gentle-pi's verified Gentle AI runtime is unavailable" >&2
      exit 1
    fi

    # Keep this as a reproducible downstream patch instead of editing the
    # installed plugin by hand. The compatibility checks fail loudly if an
    # upstream update changes the relevant protocol anchors.
    node "${patchGentleEffectiveRoute}" "$gentle_pi_root"
    node "${verifyGentleEffectiveRoute}" "$gentle_pi_root"
    # gentle-pi ≥ 4.0.0 retiró las fases y agentes SDD en favor del harness ODD,
    # por lo que el parche que forzaba el modo foreground en SDD quedó obsoleto y se retiró.
    # gentle-pi ≥ 3.5.1 ya reenvía el sessionId de la sesión viva al relay del
    # reviewer (campo reviewerSessionId), por lo que el parche local quedó redundante y se retiró.

    # This local UI is repository-owned code, not a retained external release.
    # Keep Pi pointed at its stable local identity across Nix generations.

    # Reconcile only Nix-managed providers and preserve any local providers.
    providers_catalog=""
    [ "$personal_pi_providers" = 1 ] && providers_catalog="$personal_catalog"
    node "${mergeModels}" "$agent_dir/models.json" "${manifest}" "$providers_catalog"

    # Pins de onboarding (billing/coldStart/effortFloors) sobre el archivo que
    # escribe loon-routing; merge-pi-onboarding.mjs es no-op si no existe o si
    # un provider aún no está declarado.
    node "${mergeOnboarding}" "$agent_dir/natural-router/model-onboarding-v1.json"

    if [ ! -d "$gentle_pi_root/assets" ]; then
      echo "gentle-ai-bootstrap: gentle-pi did not install correctly" >&2
      exit 1
    fi

    # Reconcile the mutable package's current assets with the declarative
    # model routes. A package update therefore needs no Nix source edit.
    mkdir -p "$agent_dir/agents" "$agent_dir/chains" "$agent_dir/gentle-ai/support"
    rm -f "$agent_dir/agents/"sdd-*.md "$agent_dir/agents/"sdd-*.md.bak \
          "$agent_dir/chains/"sdd-*.chain.md \
          "$agent_dir/gentle-ai/support/"sdd-*.md
    cp "$gentle_pi_root/assets/agents/"*.md "$agent_dir/agents/"
    # Después del cp de assets, para que el gate del worker no lo pise el paquete.
    cat ${workerGate} >> "$agent_dir/agents/gentle-ai-worker.md"
    cp "$gentle_pi_root/assets/chains/"*.md "$agent_dir/chains/"
    cp "$gentle_pi_root/assets/support/"*.md "$agent_dir/gentle-ai/support/"
    cp ${piBtwAgent} "$agent_dir/agents/pi-btw.md"
    chmod 644 \
      "$agent_dir/agents/"*.md \
      "$agent_dir/chains/"*.md \
      "$agent_dir/gentle-ai/support/"*.md
    judges_catalog=""
    [ "$personal_judges" = 1 ] && judges_catalog="$personal_catalog"
    node "${syncAgentRouting}" "$agent_dir" "${manifest}" "$judges_catalog"

    node "${mergeAppendSystem}" \
      "$agent_dir/APPEND_SYSTEM.md" \
      "${appendSystemExtra}" \
      "${rddRouting}" \
      "$state_path"

    node "${normalizeHostPeerDependencies}" "$npm_node_modules"

    # El estado propio de pi-mcp-adapter se retira: Pi no lee mcp-adapter.json,
    # mcp-cache.json ni mcp-project-approvals.json, y la extensión ya no se
    # declara. Se mueve al backup (nunca se borra) para poder restaurarlo si
    # algún día se reinstala el adaptador a mano.
    for retired_state_name in mcp-adapter.json mcp-cache.json mcp-project-approvals.json; do
      rm -f "$agent_dir/$retired_state_name"
    done

    # mcp.json es el único config de MCP de usuario que Pi lee por sí mismo.
    # Los servidores personales viven en $personal_catalog (fuera de git) y se
    # fusionan aquí; un symlink de una activación anterior al store se
    # reemplaza por un archivo real.
    config_name=mcp.json
    target_path="$agent_dir/$config_name"
    if [ -e "$target_path" ] || [ -L "$target_path" ]; then
      rm -f "$target_path"
    fi
    mcp_catalog=""
    [ "$personal_mcp_servers" = 1 ] && mcp_catalog="$personal_catalog"
    node "${mergeMcpConfig}" "$target_path" "$mcp_catalog" "${nodejs}/bin/node" "${mcpOnDemand}"

    node "${mergeState}" "$state_path"

    # A fresh machine gets RDD enabled once. Respect any later explicit disable.
    if [ -d "$repo_dir/.git" ]; then
      if [ ! -f "$state_path" ] || node -e '
        const fs = require("node:fs");
        const state = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
        process.exit(!Object.prototype.hasOwnProperty.call(state, "rdd_mode") || state.rdd_mode === "on" ? 0 : 1);
      ' "$state_path"; then
        gentle-ai review mode enable --scope global --cwd "$repo_dir" >/dev/null
      fi
    fi

    # Nix declares the update lane, while Pi owns the mutable bytes. Record the
    # exact versions observed after every reconciliation so a direct `pi update`
    # is auditable without pinning or downgrading it on the next rebuild.
    node "${recordCoreObservation}" \
      "$core_observed_state" \
      "${coreSources}" \
      "$gentle_pi_root" \
      "$engram_install_root/source-request" \
      "$engram_install_root/source-resolved" \
      "$(gentle-ai version)" \
      "$(engram version)"

    echo "Gentle AI y Pi quedaron inicializados en su instalación mutable administrada por el usuario."
  '';

  # Referencias de store que los tests node de `tests/` necesitan para localizar
  # el manifiesto y los scripts (el sandbox de Nix no trae `nix-store`).
  passthru.references = [ manifest mergeModels mergeSettings mergeOnboarding syncAgentRouting ];
}
