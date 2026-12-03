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
, libnotify
, pipewire
, piCompactionThreshold
, piLauncher
, gentleAiLauncher
, gentleAiRuntimeUpdater
, engramLauncher

, gptFastModeShared
, piJevContextGuard
# Home del usuario principal: el módulo NixOS siempre lo pasa
# explícito; el default conserva la máquina actual standalone.
, loonHome ? "/home/loonbac"
# Catálogo personal de loonbac: el módulo NixOS los pone a `false` cuando
# `loon.personal.*` lo pide. Defaults `true` = comportamiento actual.
, personalPiProviders ? true
, personalJudges ? true
, personalMcpServers ? true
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
  # Nix owns the desired package set, while Pi owns the mutable versions.
  # Unversioned npm specs make `pi update --extensions` the single update lane.
  # The Gentle core is independently selectable. Everything in
  # localPiPackages is a loon-specific Pi layer, not part of Gentle's contract.
  corePiPackages = [
    { name = "gentle-pi"; source = gentlePiSource; }
    { name = "gentle-engram"; source = "npm:gentle-engram"; }
  ];

  localPiPackages = [
    "npm:pi-discord-activity"
    "npm:pi-web-access"
    "npm:pi-btw"
    "npm:pi-commandcode-provider"
    "npm:pi-secrets"
    # El provider de Mistral Vibe que habla POST /v1/conversations (bolsa Vibe
    # & Studio) en vez de /v1/chat/completions (bolsa API, agotada). Se declara
    # como spec `git:` **sin ref**, igual que el resto de paquetes de Pi sin
    # canal npm: no es un pin, sigue la rama por defecto del repositorio, y
    # `pi update` es la única vía que lo avanza.
    #
    # No se empaqueta en pkgs/ como pi-jev-context-guard: ese patrón existe
    # para código que vive en este repo. Este paquete vive en su propio
    # repositorio privado, y un `fetchFromGitHub` exigiría fijar un hash por
    # revisión, que es exactamente el pin manual que la política de versiones
    # prohíbe. El clon usa el credential helper de gh ya configurado en
    # ~/.gitconfig (rama main).
    #
    # La instalación es perezosa: el bootstrap solo escribe el spec en
    # settings.packages y Pi lo clona en el primer arranque que lo necesite
    # (`resolvePackageSources` → `installGit`). Si en ese momento no hay red,
    # Pi lo reporta como installFailure y sigue arrancando: la activación no
    # falla y el paquete se reintenta en el siguiente arranque.
    "git:github.com/loonbac/pi-mistral-vibe-provider"
    "@HOME@/.local/share/loon-pi-packages/pi-jev-context-guard"
    "@HOME@/.local/share/loon-pi-packages/pi-ghost-tools"
  ];

  piPackages = (map (package: package.source) corePiPackages) ++ localPiPackages;

  piPackageNames = [
    "pi-discord-activity"
    "gentle-pi"
    "gentle-engram"
    "pi-web-access"
    "pi-btw"
    "pi-commandcode-provider"
    "pi-secrets"
    "pi-mistral-vibe-provider"
    "pi-jev-context-guard"
    "pi-ghost-tools"
  ];

  piSettings = {
    defaultProjectTrust = "always";
    defaultThinkingLevel = "high";
    # Aquí solo se declaran los built-in que este repo quiere apagar; vacío
    # significa que Pi carga los suyos por defecto. `mcp` queda encendido
    # porque reemplaza al adaptador retirado, y `codemode` también, porque es
    # lo que mantiene las tools de MCP fuera del contexto: las llama desde un
    # script en vez de declararlas al modelo.
    extensions = [ ];
    hideThinkingBlock = false;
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

  # Este attrset se fusiona sobre ~/.pi/agent/models.json con Object.assign en
  # cada activación, así que toda entrada declarada aquí se re-inyecta y no
  # puede eliminarse editando el JSON a mano.
  #
  # Ningún valor secreto va aquí: el repo es público. `apiKey` se resuelve con
  # `!command` contra un archivo 0600 del home, así que la credencial vive solo
  # en ~/.config/inception/api-key y nunca entra al repo ni al store.
  # Providers con las credenciales de loonbac (inception, mistral-vibe).
  piModelProviders = lib.optionalAttrs personalPiProviders {
    inception = {
      name = "Inception Labs";
      baseUrl = "https://api.inceptionlabs.ai/v1";
      api = "openai-completions";
      apiKey = "!cat ${loonHome}/.config/inception/api-key";
      compat = {
        maxTokensField = "max_completion_tokens";
        supportsDeveloperRole = false;
        supportsReasoningEffort = true;
        thinkingFormat = "openai";
      };
      models = [
        {
          id = "mercury-3";
          name = "Mercury 3";
          reasoning = true;
          thinkingLevelMap = {
            off = "instant";
            minimal = "low";
            low = "low";
            medium = "medium";
            high = "high";
            xhigh = null;
            max = null;
          };
          input = [ "text" ];
          cost = {
            input = 0.10;
            output = 0.35;
            cacheRead = 0.01;
            cacheWrite = 0;
          };
          contextWindow = 1000000;
          maxTokens = 131072;
        }
      ];
    };

    # Mistral factura por tipo de credencial, no por endpoint: la «Clave API de
    # Vibe» consume la asignación Vibe Code, mientras una clave de Studio consume
    # la de API. Ambas van contra el mismo https://api.mistral.ai, y la de Vibe
    # no necesita cabeceras de tenant.
    #
    # Las cabeceras de tenant (`x-external-organization-id` / `-workspace-id`)
    # solo hacían falta con el `id_token` OIDC retirado: la «Clave API de Vibe»
    # funciona sin ellas (verificado con llamadas reales).
    #
    # `baseUrl` va sin `/v1`: el adaptador `mistral-conversations` añade
    # `v1/chat/completions` por su cuenta, igual que el provider `mistral`
    # nativo de Pi.
    #
    # Razonamiento: el adaptador emite `prompt_mode = "reasoning"` solo si el
    # modelo no declara `thinkingLevelMap`, y ese parámetro es el de la vía
    # Magistral antigua: estos modelos lo rechazan con 400 código 3051. Con el
    # mapa declarado el adaptador usa `reasoning_effort`, que sí aceptan y que
    # es lo que devuelve bloques `thinking` y cobra `reasoning_tokens`.
    #
    # Large 4 admite `low`, `medium` y `high` (gradación real); `none`,
    # `minimal` y `xhigh` dan 400, y el presupuesto de tokens al estilo
    # Anthropic se rechaza (`thinking` → 422 extra_forbidden). Como el modelo
    # razona por defecto incluso sin el parámetro, `off` cae a `low`.
    mistral-vibe = {
      name = "Mistral (Vibe Code)";
      baseUrl = "https://api.mistral.ai";
      api = "mistral-conversations";
      # La «Clave API de Vibe» del panel de Mistral consume la asignación Vibe
      # Code y basta por sí sola: no necesita cabeceras de tenant ni el flujo
      # OIDC. Vive fuera del store, en un archivo 0600, y se lee en cada
      # request, así que rotarla no exige rebuild.
      apiKey = "!cat ${loonHome}/.config/mistral-vibe/api-key";
      # The Vibe allowance covers any model reached through this credential
      # (verified live: 40k tokens of `mistral-large-4` moved the Vibe
      # counter), so the list is about distinct models, not about saving
      # allowance. `mistral-large-4` stays the strongest general model; the
      # other ids are the distinct models the endpoint serves, and the GLM
      # aliases `zai-glm-5` and `glm-5-latest` are deliberately absent because
      # they resolve to `zai-glm-5-3`. The `mistral-vibe-cli-*` and
      # `mistral-medium-latest` aliases all resolve to Mistral Medium 3.5 per
      # `/v1/models`: more expensive ($1.50/$7.50) and weaker than Large 4
      # ($0.70/$2.10).
      models = [
        {
          id = "mistral-large-4";
          name = "Mistral Vibe (Large 4)";
          reasoning = true;
          # Large 4 acepta `low`, `medium` y `high` (gradación real), pero ni
          # `none` ni `minimal`: el modelo razona por defecto incluso sin el
          # parámetro, así que `off` cae a `low`, el nivel más barato, en vez de
          # a un `none` que la API rechaza con 400.
          thinkingLevelMap = {
            off = "low";
            minimal = "low";
            low = "low";
            medium = "medium";
            high = "high";
            xhigh = "high";
            max = "high";
          };
          input = [ "text" "image" ];
          cost = {
            input = 0.7;
            output = 2.1;
            cacheRead = 0.07;
            cacheWrite = 0;
          };
          contextWindow = 1048576;
          maxTokens = 262144;
        }
        # `zai-glm-5` and `glm-5-latest` are aliases of `zai-glm-5-3` (same
        # model, same billing name), so only `zai-glm-5-3` is declared here.
        # Accepted `reasoning_effort` values differ per model: the GLM ids
        # take only `low`/`high`, while deepseek also accepts `none`/`xhigh`
        # and rejects `minimal`/`medium`. Each map below only emits values
        # its model accepts, so no Pi level returns a 400.
        {
          id = "deepseek-v4-1-flash-1017";
          name = "Mistral Vibe (DeepSeek V4.1 Flash)";
          reasoning = true;
          thinkingLevelMap = {
            off = "none";
            minimal = "low";
            low = "low";
            medium = "high";
            high = "high";
            xhigh = "xhigh";
            max = "high";
          };
          input = [ "text" "image" ];
          cost = {
            input = 0.3;
            output = 1.2;
            cacheRead = 0.007;
            cacheWrite = 0;
          };
          contextWindow = 1048576;
          maxTokens = 128000;
        }
        {
          id = "zai-glm-5-3";
          name = "Mistral Vibe (Z.AI GLM 5.3)";
          reasoning = true;
          thinkingLevelMap = {
            off = "low";
            minimal = "low";
            low = "low";
            medium = "high";
            high = "high";
            xhigh = "high";
            max = "high";
          };
          input = [ "text" ];
          cost = {
            input = 1.4;
            output = 4.4;
            cacheRead = 0.14;
            cacheWrite = 0;
          };
          contextWindow = 1048576;
          maxTokens = 131072;
        }
        {
          id = "zai-glm-5-3-flash";
          name = "Mistral Vibe (Z.AI GLM 5.3 Flash)";
          reasoning = true;
          thinkingLevelMap = {
            off = "low";
            minimal = "low";
            low = "low";
            medium = "high";
            high = "high";
            xhigh = "high";
            max = "high";
          };
          input = [ "text" "image" ];
          cost = {
            input = 0.15;
            output = 0.5;
            cacheRead = 0.03;
            cacheWrite = 0;
          };
          contextWindow = 1048576;
          maxTokens = 131072;
        }
      ];
    };

  };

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
  subagentModelProfiles = lib.optionalAttrs personalJudges {
    # Anthropic. The strongest reasoning model the account can reach, which is the point of a
    # role that only runs when someone explicitly asks for a second opinion.
    jd-judge-a = { model = "antigravity/claude-opus-5-5"; effort = "high"; };
    # Google, a different family from the judge above so the two never share a bias. Same
    # criterion as above: chosen for the best answer, not for the cheapest one.
    jd-judge-b = { model = "antigravity/gemini-4-argon"; effort = "high"; };
    # Everything else — the orchestrator roles, the btw side channel and the four review
    # lenses — is intentionally absent. See the note above the set for why, and for the
    # review-route dependency that has to hold before the lenses may stay absent.
    # Rutas sin agente: ni el refuter ni el validador son agentes de Pi (la review
    # nativa los ejecuta por su propio relay) y los agentes sdd-* se retiraron de
    # esta máquina, con sus ficheros borrados durante el sync. Una ruta que no
    # puede casar con ningún agente solo produce el aviso "did not match any
    # agent and was ignored" en cada arranque, así que no se declaran.
  };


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

  # Keep replaced extensions managed long enough to remove them from existing
  # settings.json files during the migration. Gentle Agents and Gentle Todo
  # are built into the pinned gentle-pi main snapshot.
  retiredPiPackageNames = [
    # Plugin de Cline retirado (2026-11-04) por decisión del dueño: deja de
    # exponer el proveedor `cline`. La fusión solo une listas, así que sin esta
    # entrada el paquete sobreviviría en settings.packages en cada activación.
    # Su predecesor `pi-cline-free` desapareció al migrar a npm; ambos nombres se
    # retiran aquí para que la fusión borre cualquiera de los dos del JSON.
    # OJO: el comando `cline` del PATH es otro producto (pkgs/cline-launcher, la
    # CLI independiente) y no está afectado.
    "cline-pi"
    "pi-cline-free"
    # Capa LOON retirada (2026-10-29): la UI personalizada y el hook de /fast
    # dejan de cargarse. Sin esta lista sobrevivirian en settings.packages,
    # porque la fusion solo une listas y nunca borra.
    "better-claude-code-ui"
    "pi-gpt-fast-mode-shared"
    "better-claude-code-ui-live"
    "pi-subagents-j0k3r"
    "@tintinweb/pi-subagents"
    "@juicesharp/rpiv-todo"
    # gentle-pi ≥ 3.5.1 ya incluye `ask_user_question`/`ask_user_choice`; mantener
    # el paquete externo provoca colisión de nombres de tool y rompe el arranque de `pi`.
    "@juicesharp/rpiv-ask-user-question"
    # Plugin Antigravity retirado (2026-11-18) por decisión del dueño. Esta
    # entrada es imprescindible y debe quedarse: es lo único que borra
    # `npm:pi-antigravity` de settings.packages en la próxima activación. La
    # fusión solo une listas y nunca borra, así que sin este filtro Pi
    # intentaría cargar un paquete que el bootstrap ya mueve al backup. El
    # servicio antigravity-keeper salió con él: solo renovaba sus cuentas OAuth.
    "pi-antigravity"
    # gentle-ai ≥ 4.2.0 retira pi-mcp-adapter: Pi ≥ 0.99 trae MCP propio y el
    # adaptador apagaba el MCP interno mientras estuvo instalado. Se mantiene en
    # esta lista para que la fusión borre la entrada vieja de settings.json en
    # la próxima activación.
    "pi-mcp-adapter"
    # Sondas de desarrollo que quedaron instaladas desde /tmp: volcaban el
    # catálogo de modelos (coste y capacidades) al arrancar cada sesión. Su
    # fuente vive en /tmp, así que al limpiarse quedan como paquete sin origen en
    # settings.json; se retiran para que la fusión las borre y no vuelvan.
    "pi-costdump"
    "pi-full"
  ];

  # Entradas de `extensions` que este repo escribió y ya no quiere. La fusión
  # solo une listas, así que retirar una entrada exige filtrarla: sin esto,
  # `-builtin:mcp` sobreviviría en el settings.json existente y Pi seguiría sin
  # cargar su MCP interno.
  #
  # `-builtin:codemode` NO se retira aquí a propósito. gentle-pi sustituye el
  # codemode builtin por su renderer compacto (extensions/quiet-tools.ts
  # registra el codemode compacto) y, solo si el usuario acepta un prompt de una
  # vez, escribe esa entrada para silenciar el aviso de Pi. Es una decisión del
  # usuario sobre su propio settings.json: filtrarla la revierte en cada
  # activación y hace que gentle-pi vuelva a preguntar. Codemode sigue activo
  # igual, porque lo aporta gentle-pi.
  retiredPiExtensions = [
    "-builtin:mcp"
    # `pi-codemode-forcer` retirado (2026-11-04): forzaba que todo el trabajo de
    # ejecución pasara por codemode. Quitar su declaración no basta, porque la
    # unión de listas del merge conservaría la entrada escrita por una
    # activación anterior. El filtro es comparación exacta de cadena contra el
    # JSON, sin acceso al sistema de ficheros, así que basta esta ruta aunque su
    # store path se recolecte. `-builtin:codemode` NO se retira: es la entrada
    # con la que el dueño silenció el aviso de gentle-pi, y codemode sigue
    # funcionando porque lo aporta gentle-pi.
    "/nix/store/3wqbih4hznkprq8pkn6is8ak8sbisjm6-codemode-forcer.ts"
    # La entrada que declaraba el paquete local retirado: la unión de listas del
    # merge la conservaría para siempre si no se filtra explícitamente.
    "@HOME@/.local/share/loon-pi-packages/pi-cline-free"
  ];

  manifest = writeText "gentle-ai-manifest.json" (builtins.toJSON {
    inherit
      corePiPackages
      localPiPackages
      piPackages
      piPackageNames
      retiredPiExtensions
      piSettings
      piModelProviders
      subagentModelProfiles
      gentleModelProfiles
      gentleFallbacks
      gentlePortableConfig
      ;
    managedPiPackageNames = piPackageNames ++ retiredPiPackageNames;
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

  recordCoreObservation = writeText "record-gentle-core-observation.mjs" ''
    import fs from "node:fs";

    const [
      outputPath,
      declaredPath,
      gentlePiRoot,
      engramRequestPath,
      engramResolvedPath,
      gentleAiVersion,
      engramVersion,
    ] = process.argv.slice(2);

    const readLine = (file) => fs.existsSync(file) ? fs.readFileSync(file, "utf8").trim() : null;
    const gentlePiPackage = JSON.parse(fs.readFileSync(`''${gentlePiRoot}/package.json`, "utf8"));
    const observation = {
      schema: "loon.gentle-core-observed/v1",
      observedAt: new Date().toISOString(),
      declared: JSON.parse(fs.readFileSync(declaredPath, "utf8")),
      installed: {
        gentlePi: {
          version: gentlePiPackage.version,
          packageRoot: gentlePiRoot,
        },
        gentleAi: { version: gentleAiVersion },
        engram: {
          version: engramVersion,
          request: readLine(engramRequestPath),
          resolved: readLine(engramResolvedPath),
        },
      },
    };

    const temporary = `''${outputPath}.tmp-''${process.pid}`;
    fs.writeFileSync(temporary, `''${JSON.stringify(observation, null, 2)}\n`, { mode: 0o600 });
    fs.renameSync(temporary, outputPath);
    fs.chmodSync(outputPath, 0o600);
  '';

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

  mcpConfig = writeText "mcp.json" (builtins.toJSON {
    # Servidores MCP del home de loonbac: solo existen en su máquina.
    mcpServers = lib.optionalAttrs personalMcpServers {
      rakya = {
        command = "${loonHome}/.local/share/loon-pi-mcp/run-rakya-mcp";
        args = [ ];
        cwd = "${loonHome}/.local/share/loon-pi-mcp";
        description = "RAKYA — Discord relay: list guilds, inspect a guild, read messages (with before/after pagination) and send a message";
      };
      flow-mcp = {
        command = "${loonHome}/.local/bin/flow-mcp";
        args = [ ];
        description = "Google Flow via the Go single-daemon MCP over headed-Chrome CDP: images, characters, scenes (video spends credits)";
      };
      # Residential proxy for pages that block this host or change by region.
      # The proxy is used ONLY inside this server: the store holds no
      # credentials and no HTTP(S)_PROXY is exported anywhere. The wrapper
      # reads DI_USER/DI_PASS from ~/mcp/dataimpulse/.env (0600) and exports
      # them into that single child process.
      dataimpulse = {
        command = "${nodejs}/bin/node";
        args = [ "${mcpOnDemand}" "--name" "dataimpulse" "--" "${loonHome}/mcp/dataimpulse/run.sh" ];
        cwd = "${loonHome}/mcp/dataimpulse";
        description = "DataImpulse residential proxy: fetch_page (clean text/raw HTML, country/city/session) and check_exit_ip";
      };
      voice-gen = {
        command = "${nodejs}/bin/node";
        args = [ "${mcpOnDemand}" "--name" "voice-gen" "--" "${loonHome}/Proyectos/mcp-voice-gen/bin/mcp-voice-gen" ];
        cwd = "${loonHome}/Proyectos/mcp-voice-gen";
        description = "High-fidelity voice cloning & emotional speech synthesis using Fish Speech on Google Colab Pro G4 Blackwell";
        timeout = 300;
      };
    };
  });





  mergeSettings = writeText "merge-pi-settings.mjs" ''
    import fs from "node:fs";
    import path from "node:path";

    const [settingsPath, manifestPath, coreSourcesStatePath] = process.argv.slice(2);
    const manifest = JSON.parse(fs.readFileSync(manifestPath, "utf8"));
    const settings = fs.existsSync(settingsPath)
      ? JSON.parse(fs.readFileSync(settingsPath, "utf8"))
      : {};

    // La configuración portable del flake es autoritativa. Credenciales,
    // modelos descubiertos y sesiones viven en archivos separados.
    const existingExtensions = Array.isArray(settings.extensions) ? settings.extensions : [];
    const retiredExtensions = new Set(manifest.retiredPiExtensions ?? []);
    Object.assign(settings, manifest.piSettings);
    // Una entrada retirada tiene que desaparecer, no solo dejar de declararse:
    // la unión conserva lo que escribió una activación anterior, así que se
    // filtra después de unir.
    const declaredExtensions = Array.isArray(manifest.piSettings?.extensions)
      ? manifest.piSettings.extensions
      : [];
    // Una extensión declarada como archivo obtiene un store path nuevo cada vez
    // que su contenido cambia, y la unión conservaría el anterior para siempre:
    // la extensión se cargaría dos veces y el JSON crecería en cada activación.
    // La identidad de una extensión gestionada es su nombre de archivo, no su hash.
    // En el store el nombre lleva el hash delante (`<hash32>-file.ts`), así que se
    // quita antes de comparar; sin eso, dos versiones nunca coinciden.
    const managedName = (entry) => {
      const base = String(entry).split("/").pop() ?? "";
      return base.replace(/^[a-z0-9]{32}-/, "");
    };
    const declaredByBasename = new Map(
      declaredExtensions.map((entry) => [managedName(entry), entry]),
    );
    settings.extensions = Array.from(new Set([
      ...existingExtensions,
      ...declaredExtensions,
    ]))
      .filter((entry) => !retiredExtensions.has(entry))
      .filter((entry) => {
        const managed = declaredByBasename.get(managedName(entry));
        return managed === undefined || managed === entry;
      });

    function packageName(spec) {
      const value = String(spec).replace(/^npm:/, "");
      if (value.startsWith("@")) {
        const slash = value.indexOf("/");
        const at = value.indexOf("@", slash);
        return at < 0 ? value : value.slice(0, at);
      }
      // A package can be kept in settings as a local path. Treat its final
      // path segment as the package name so a local checkout cannot coexist
      // with the Nix-managed npm package of the same name.
      const pathSegments = value.split("/").filter(Boolean);
      const packageSpec = value.includes("/") ? (pathSegments.at(-1) ?? value) : value;
      const at = packageSpec.indexOf("@");
      return at < 0 ? packageSpec : packageSpec.slice(0, at);
    }

    const managed = new Set(manifest.managedPiPackageNames);
    const existing = Array.isArray(settings.packages) ? settings.packages : [];
    const expandHome = (spec) => String(spec).replace(/^@HOME@/, process.env.HOME ?? "");
    const sourceIdentity = (spec) => {
      const value = expandHome(spec);
      if (/^(npm:|git:|https?:|ssh:|git\+ssh:)/.test(value)) return value;
      return path.resolve(path.dirname(settingsPath), value);
    };
    const previousCoreSources = fs.existsSync(coreSourcesStatePath)
      ? Object.values(JSON.parse(fs.readFileSync(coreSourcesStatePath, "utf8")).packages ?? {})
          .map(expandHome)
      : [];
    const desiredPackages = manifest.piPackages
      .map(expandHome)
      // Generated local packages are added on the second reconciliation after
      // their upstream npm package has been installed and cloned.
      .filter((spec) => !spec.startsWith("/") || fs.existsSync(spec));
    const coreSourceIdentities = new Set(
      [...previousCoreSources, ...manifest.corePiPackages.map(({ source }) => source)]
        .map(sourceIdentity),
    );
    settings.packages = existing
      .filter((spec) => !managed.has(packageName(spec)))
      .filter((spec) => !coreSourceIdentities.has(sourceIdentity(spec)))
      .filter((spec) => !desiredPackages.includes(spec))
      .concat(desiredPackages);

    const previous = fs.existsSync(settingsPath) ? fs.statSync(settingsPath) : null;
    const mode = previous ? previous.mode & 0o777 : 0o644;
    const temporary = `''${settingsPath}.nix-tmp-''${process.pid}`;
    const sortKeys = (value) => {
      if (Array.isArray(value)) return value.map(sortKeys);
      if (value && typeof value === "object") {
        return Object.fromEntries(
          Object.keys(value).sort().map((key) => [key, sortKeys(value[key])]),
        );
      }
      return value;
    };
    fs.writeFileSync(temporary, `''${JSON.stringify(sortKeys(settings), null, 2)}\n`, { mode });
    fs.renameSync(temporary, settingsPath);
    fs.chmodSync(settingsPath, mode);
  '';

  mergeModels = writeText "merge-pi-models.mjs" ''
    import fs from "node:fs";

    const [modelsPath, manifestPath] = process.argv.slice(2);
    const manifest = JSON.parse(fs.readFileSync(manifestPath, "utf8"));
    const models = fs.existsSync(modelsPath)
      ? JSON.parse(fs.readFileSync(modelsPath, "utf8"))
      : {};

    if (!models.providers || typeof models.providers !== "object" || Array.isArray(models.providers)) {
      models.providers = {};
    }
    Object.assign(models.providers, manifest.piModelProviders);

    const previous = fs.existsSync(modelsPath) ? fs.statSync(modelsPath) : null;
    const mode = previous ? previous.mode & 0o777 : 0o600;
    const temporary = `''${modelsPath}.nix-tmp-''${process.pid}`;
    const sortKeys = (value) => {
      if (Array.isArray(value)) return value.map(sortKeys);
      if (value && typeof value === "object") {
        return Object.fromEntries(
          Object.keys(value).sort().map((key) => [key, sortKeys(value[key])]),
        );
      }
      return value;
    };
    fs.writeFileSync(temporary, `''${JSON.stringify(sortKeys(models), null, 2)}\n`, { mode });
    fs.renameSync(temporary, modelsPath);
    fs.chmodSync(modelsPath, mode);
  '';

  mergeNpmPolicy = writeText "merge-pi-npm-policy.mjs" ''
    import fs from "node:fs";
    import path from "node:path";

    const [packageJsonPath] = process.argv.slice(2);
    const packageJson = fs.existsSync(packageJsonPath)
      ? JSON.parse(fs.readFileSync(packageJsonPath, "utf8"))
      : { name: "pi-extensions", private: true };

    // npm 11 blocks lifecycle scripts until they are explicitly approved.
    // gentle-pi's postinstall is the supported installer for its versioned,
    // checksum-verified Gentle AI binary, so approve that package alone.
    if (!packageJson.allowScripts || typeof packageJson.allowScripts !== "object" || Array.isArray(packageJson.allowScripts)) {
      packageJson.allowScripts = {};
    }
    packageJson.allowScripts["gentle-pi"] = true;

    fs.mkdirSync(path.dirname(packageJsonPath), { recursive: true });
    const temporary = `''${packageJsonPath}.nix-tmp-''${process.pid}`;
    fs.writeFileSync(temporary, `''${JSON.stringify(packageJson, null, 2)}\n`, { mode: 0o644 });
    fs.renameSync(temporary, packageJsonPath);
  '';

  normalizeHostPeerDependencies = writeText "normalize-host-peer-dependencies.mjs" ''
    import fs from "node:fs";
    import path from "node:path";

    const [nodeModulesDir] = process.argv.slice(2);
    if (!nodeModulesDir) process.exit(0);

    // Host-provided packages must be declared as peerDependencies with a "*"
    // range. A physical copy in dependencies bypasses Pi's extension module
    // mapping (compiled ESM) and creates duplicate runtime modules, so Pi emits
    // an extension warning. Upstream manifests keep regressing to dependencies,
    // so this repo normalizes them on every activation instead of patching the
    // installed tree by hand.
    const rules = [
      ["gentle-pi", "@earendil-works/pi-tui"],
      ["gentle-engram", "typebox"],
    ];

    for (const [pkg, dep] of rules) {
      const packagePath = path.join(nodeModulesDir, pkg, "package.json");
      try {
        if (!fs.existsSync(packagePath)) continue;
        const d = JSON.parse(fs.readFileSync(packagePath, "utf8"));
        if (d.dependencies && d.dependencies[dep]) {
          delete d.dependencies[dep];
          d.peerDependencies = d.peerDependencies || {};
          d.peerDependencies[dep] = "*";
          fs.writeFileSync(packagePath, JSON.stringify(d, null, 2) + "\n");
        }
      } catch {}
    }
  '';

  # gentle-pi records the launch model in TaskRecord, but quota fallback can
  # change the child route before its first provider request. Patch the mutable
  # package after every install/update so its card follows the effective RPC
  # response route instead of continuing to advertise the exhausted model.
  patchGentleEffectiveRoute = writeText "patch-gentle-effective-route.mjs" ''
    import fs from "node:fs";
    import path from "node:path";

    const [packageRoot] = process.argv.slice(2);
    if (!packageRoot) throw new Error("missing gentle-pi package root");

    const packageJson = JSON.parse(fs.readFileSync(path.join(packageRoot, "package.json"), "utf8"));
    if (packageJson.name !== "gentle-pi" || typeof packageJson.version !== "string") {
      throw new Error("gentle-pi effective-route patch: incompatible package.json");
    }

    const relativePath = "lib/agents-protocol.ts";
    const target = path.join(packageRoot, relativePath);
    let text = fs.readFileSync(target, "utf8");
    const marker = "LOON_EFFECTIVE_ROUTE_PATCH_V4";
    if (text.includes(marker)) process.exit(0);

    const legacyUiRequest = '\t\tcase "extension_ui_request":\n'
      + '\t\t\treturn DIALOG_METHODS.has(String(event.method)) ? [{ type: TASK_EVENT.ASK, request: askRequest(event) }] : [];';
    const rpcStatusRoute = '\t\tcase "extension_ui_request": {\n'
      + '\t\t\tif (event.method === "setStatus" && event.statusKey === "loon-effective-subagent-route") {\n'
      + '\t\t\t\tconst model = childMetadata(event.statusText, 161);\n'
      + '\t\t\t\treturn model.state === "observed" && model.value.includes("/")\n'
      + '\t\t\t\t\t? [{ type: TASK_EVENT.EFFECTIVE_ROUTE, model: model.value }] : [];\n'
      + '\t\t\t}\n'
      + '\t\t\treturn DIALOG_METHODS.has(String(event.method)) ? [{ type: TASK_EVENT.ASK, request: askRequest(event) }] : [];\n'
      + '\t\t}';

    const modernUiRequest = '\t\tcase "extension_ui_request":\n'
      + '\t\t\tif (event.method === "notify" && typeof event.message === "string" && event.message.startsWith(MISSING_TOOLS_NOTE_PREFIX)) return [{ type: TASK_EVENT.NOTE, text: clean(event.message) }];\n'
      + '\t\t\treturn DIALOG_METHODS.has(String(event.method)) ? [{ type: TASK_EVENT.ASK, request: askRequest(event) }] : [];';
    const modernRpcStatusRoute = '\t\tcase "extension_ui_request": {\n'
      + '\t\t\tif (event.method === "setStatus" && event.statusKey === "loon-effective-subagent-route") {\n'
      + '\t\t\t\tconst model = childMetadata(event.statusText, 161);\n'
      + '\t\t\t\treturn model.state === "observed" && model.value.includes("/")\n'
      + '\t\t\t\t\t? [{ type: TASK_EVENT.EFFECTIVE_ROUTE, model: model.value }] : [];\n'
      + '\t\t\t}\n'
      + '\t\t\tif (event.method === "notify" && typeof event.message === "string" && event.message.startsWith(MISSING_TOOLS_NOTE_PREFIX)) return [{ type: TASK_EVENT.NOTE, text: clean(event.message) }];\n'
      + '\t\t\treturn DIALOG_METHODS.has(String(event.method)) ? [{ type: TASK_EVENT.ASK, request: askRequest(event) }] : [];\n'
      + '\t\t}';

    const v3Marker = "LOON_EFFECTIVE_ROUTE_PATCH_V3";
    if (text.includes(v3Marker)) {
      text = text.replace(v3Marker, marker);
      if (text.includes(legacyUiRequest)) {
        text = text.replace(legacyUiRequest, rpcStatusRoute);
      } else if (text.includes(modernUiRequest)) {
        text = text.replace(modernUiRequest, modernRpcStatusRoute);
      }
      fs.writeFileSync(target, text);
      process.exit(0);
    }

    const v2Marker = "LOON_EFFECTIVE_ROUTE_PATCH_V2";
    if (text.includes(v2Marker)) {
      text = text.replace(v2Marker, marker);
      if (text.includes(legacyUiRequest)) {
        text = text.replace(legacyUiRequest, rpcStatusRoute);
      } else if (text.includes(modernUiRequest)) {
        text = text.replace(modernUiRequest, modernRpcStatusRoute);
      }
      fs.writeFileSync(target, text);
      process.exit(0);
    }

    const v1Marker = "LOON_EFFECTIVE_ROUTE_PATCH_V1";
    if (text.includes(v1Marker)) {
      text = text.replace(v1Marker, marker);
      const legacyThinking = '\t\tcase TASK_EVENT.EFFECTIVE_THINKING:\n'
        + '\t\t\treturn { ...resumed, thinking: event.thinking };';
      const effectiveThinking = '\t\tcase TASK_EVENT.EFFECTIVE_THINKING:\n'
        + '\t\t\t// Ignore the fallback extension restoring the launch effort after agent_end.\n'
        + '\t\t\treturn task.result === null && task.error === null\n'
        + '\t\t\t\t? { ...resumed, thinking: event.thinking } : resumed;';
      const count = text.split(legacyThinking).length - 1;
      if (count === 1) text = text.replace(legacyThinking, effectiveThinking);
      if (text.includes(legacyUiRequest)) {
        text = text.replace(legacyUiRequest, rpcStatusRoute);
      } else if (text.includes(modernUiRequest)) {
        text = text.replace(modernUiRequest, modernRpcStatusRoute);
      }
      fs.writeFileSync(target, text);
      process.exit(0);
    }

    function replaceOnce(from, to) {
      const count = text.split(from).length - 1;
      if (count !== 1) {
        throw new Error(
          "gentle-pi effective-route patch: expected one occurrence in "
          + relativePath + ", found " + count,
        );
      }
      text = text.replace(from, to);
    }

    replaceOnce(
      '\tRESPONSE_OBSERVATION: "response_observation",',
      '\tRESPONSE_OBSERVATION: "response_observation",\n'
        + '\t// ' + marker + ': observational route used only by the task card.\n'
        + '\tEFFECTIVE_ROUTE: "effective_route",\n'
        + '\tEFFECTIVE_THINKING: "effective_thinking",',
    );
    replaceOnce(
      'export interface ResponseObservationEvent { type: typeof TASK_EVENT.RESPONSE_OBSERVATION; observation: ChildResponseObservation }\n\nexport type TaskEvent = ResponseObservationEvent | TextEvent',
      'export interface ResponseObservationEvent { type: typeof TASK_EVENT.RESPONSE_OBSERVATION; observation: ChildResponseObservation }\n'
        + 'export interface EffectiveRouteEvent { type: typeof TASK_EVENT.EFFECTIVE_ROUTE; model: string }\n'
        + 'export interface EffectiveThinkingEvent { type: typeof TASK_EVENT.EFFECTIVE_THINKING; thinking: string }\n\n'
        + 'export type TaskEvent = EffectiveRouteEvent | EffectiveThinkingEvent | ResponseObservationEvent | TextEvent',
    );
    replaceOnce(
      'function childTokens(value: unknown): ChildTokenMeasurement {',
      'function effectiveRoute(message: Raw): string | undefined {\n'
        + '\tif (message.role !== "assistant") return undefined;\n'
        + '\tconst provider = childMetadata(message.provider, 32);\n'
        + '\tconst model = childMetadata(message.model, 128);\n'
        + '\treturn provider.state === "observed" && model.state === "observed"\n'
        + '\t\t? provider.value + "/" + model.value\n'
        + '\t\t: undefined;\n'
        + '}\n\n'
        + 'function childTokens(value: unknown): ChildTokenMeasurement {',
    );
    replaceOnce(
      '\tswitch (event.type) {\n\t\tcase "message_update": {',
      '\tswitch (event.type) {\n'
        + '\t\tcase "message_start": {\n'
        + '\t\t\tconst model = effectiveRoute((event.message as Raw | undefined) ?? {});\n'
        + '\t\t\treturn model ? [{ type: TASK_EVENT.EFFECTIVE_ROUTE, model }] : [];\n'
        + '\t\t}\n'
        + '\t\tcase "thinking_level_changed": {\n'
        + '\t\t\tconst thinking = clean(event.level);\n'
        + '\t\t\treturn ["off", "minimal", "low", "medium", "high", "xhigh", "max"].includes(thinking)\n'
        + '\t\t\t\t? [{ type: TASK_EVENT.EFFECTIVE_THINKING, thinking }] : [];\n'
        + '\t\t}\n'
        + '\t\tcase "message_update": {',
    );
    replaceOnce(
      '\t\t\tconst events: TaskEvent[] = [];\n\t\t\tif (usage) {',
      '\t\t\tconst events: TaskEvent[] = [];\n'
        + '\t\t\tconst model = effectiveRoute(message ?? {});\n'
        + '\t\t\tif (model) events.push({ type: TASK_EVENT.EFFECTIVE_ROUTE, model });\n'
        + '\t\t\tif (usage) {',
    );
    replaceOnce(
      '\t\tcase TASK_EVENT.USAGE:\n\t\t\treturn { ...resumed, tokens: task.tokens + event.tokens, cost: task.cost + event.cost };',
      '\t\tcase TASK_EVENT.USAGE:\n'
        + '\t\t\treturn { ...resumed, tokens: task.tokens + event.tokens, cost: task.cost + event.cost };\n'
        + '\t\tcase TASK_EVENT.EFFECTIVE_ROUTE:\n'
        + '\t\t\treturn { ...resumed, model: event.model };\n'
        + '\t\tcase TASK_EVENT.EFFECTIVE_THINKING:\n'
        + '\t\t\t// Ignore the fallback extension restoring the launch effort after agent_end.\n'
        + '\t\t\treturn task.result === null && task.error === null\n'
        + '\t\t\t\t? { ...resumed, thinking: event.thinking } : resumed;',
    );
    if (text.includes(modernUiRequest)) {
      replaceOnce(modernUiRequest, modernRpcStatusRoute);
    } else {
      replaceOnce(legacyUiRequest, rpcStatusRoute);
    }

    fs.writeFileSync(target, text);
  '';

  verifyGentleEffectiveRoute = writeText "verify-gentle-effective-route.mjs" ''
    import assert from "node:assert/strict";
    import fs from "node:fs";
    import path from "node:path";

    const [packageRoot] = process.argv.slice(2);
    const source = fs.readFileSync(path.join(packageRoot, "lib", "agents-protocol.ts"), "utf8");
    for (const expected of [
      "LOON_EFFECTIVE_ROUTE_PATCH_V4",
      'EFFECTIVE_ROUTE: "effective_route"',
      'EFFECTIVE_THINKING: "effective_thinking"',
      'case "message_start"',
      'case "thinking_level_changed"',
      'event.statusKey === "loon-effective-subagent-route"',
      "model: event.model",
      "task.result === null && task.error === null",
    ]) assert.ok(source.includes(expected), "missing effective-route patch fragment: " + expected);
  '';


  syncAgentRouting = writeText "sync-pi-agent-routing.mjs" ''
    import crypto from "node:crypto";
    import fs from "node:fs";
    import path from "node:path";

    const [agentDir, manifestPath] = process.argv.slice(2);
    const manifest = JSON.parse(fs.readFileSync(manifestPath, "utf8"));
    const profiles = manifest.subagentModelProfiles;
    const configPath = path.join(agentDir, "subagents.json");

    function writeJson(targetPath, value) {
      fs.mkdirSync(path.dirname(targetPath), { recursive: true });
      const temporary = `''${targetPath}.nix-tmp-''${process.pid}`;
      fs.writeFileSync(temporary, `''${JSON.stringify(value, null, 2)}\n`, { mode: 0o644 });
      fs.renameSync(temporary, targetPath);
      fs.chmodSync(targetPath, 0o644);
    }

    writeJson(configPath, { model_profiles: profiles });
    writeJson(path.join(agentDir, "gentle-fallbacks.json"), manifest.gentleFallbacks);

    const gentleDir = path.join(path.dirname(agentDir), "gentle-ai");
    writeJson(path.join(gentleDir, "models.json"), manifest.gentleModelProfiles);
    writeJson(
      path.join(gentleDir, "background-subagents.json"),
      manifest.gentlePortableConfig.backgroundSubagents,
    );
    writeJson(path.join(gentleDir, "banner.json"), manifest.gentlePortableConfig.banner);
    writeJson(path.join(gentleDir, "persona.json"), manifest.gentlePortableConfig.persona);

    // Every agent is visited, not only those with a profile. When the map is empty there are
    // no entries to iterate, so a model pin left by an earlier activation would survive and
    // keep routing the agent — the file would look dynamic while the frontmatter still
    // decided. Stripping unconditionally makes "no entry" mean "no pin", which is what lets
    // the router be the selector.
    const agentsDirectory = path.join(agentDir, "agents");
    for (const entry of fs.readdirSync(agentsDirectory, { withFileTypes: true })) {
      if (!entry.isFile() || !entry.name.endsWith(".md")) continue;
      const agentPath = path.join(agentsDirectory, entry.name);
      const lines = fs.readFileSync(agentPath, "utf8").split("\n");
      const closing = lines.indexOf("---", 1);
      if (lines[0] !== "---" || closing < 0) continue;

      const frontmatter = lines
        .slice(1, closing)
        .filter((line) => !/^(model|thinking):/.test(line));
      const profile = profiles[entry.name.replace(/\.md$/, "")];
      if (profile) {
        const description = frontmatter.findIndex((line) => line.startsWith("description:"));
        const insertion = description < 0 ? frontmatter.length : description + 1;
        frontmatter.splice(
          insertion,
          0,
          `model: ''${profile.model}`,
          `thinking: ''${profile.effort}`,
        );
      }

      const updated = ["---", ...frontmatter, "---", ...lines.slice(closing + 1)].join("\n");
      fs.writeFileSync(agentPath, updated, { mode: 0o644 });
    }

    // gentle-pi uses this manifest to distinguish its managed assets from
    // user-created files. Record the final contents after adding model routes.
    const managedAssets = {};
    for (const relativeDir of ["agents", "chains", "gentle-ai/support"]) {
      const directory = path.join(agentDir, relativeDir);
      if (!fs.existsSync(directory)) continue;
      for (const entry of fs.readdirSync(directory, { withFileTypes: true })) {
        if (!entry.isFile() || !entry.name.endsWith(".md")) continue;
        if (relativeDir === "agents" && entry.name === "pi-btw.md") continue;
        const relativePath = path.posix.join(relativeDir, entry.name);
        const contents = fs.readFileSync(path.join(directory, entry.name));
        managedAssets[relativePath] = crypto.createHash("sha256").update(contents).digest("hex");
      }
    }
    writeJson(
      path.join(agentDir, "gentle-ai", "managed-assets.json"),
      { schemaVersion: 1, assets: managedAssets },
    );
  '';

  piBtwAgent = writeText "pi-btw.md" ''
    ---
    name: pi-btw
    description: Dedicated model route for Pi BTW side questions.
    ---

    This agent entry is the gentle-pi model route for the `@narumitw/pi-btw` `/btw` extension.
    Choose its model and thinking level from `/gentle:models`; pi-btw reads the resulting route from gentle-pi.
  '';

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
  workerGate = writeText "gentle-ai-worker-gate.md" ''
    ## Cierra con un gate que el router pueda ver

    Termina ejecutando al menos un comando de verificación en primer plano, y que sea el último
    cuyo resultado reportes. Una corrida que termina sin uno no le enseña nada al router adaptativo
    sobre el modelo que hizo el trabajo: el host registra un resultado verificado sólo a partir de
    un gate que realmente corrió y salió, así que un worker que edita tres ficheros y reporta sin
    ejecutar un test no produce evidencia alguna.

    Un gate es un comando que falla ruidosamente ante un árbol roto: un runner de tests
    (`npm test`, `node --test`, `pnpm vitest`, `pytest`, `cargo test`, `go test`), o un gate
    estático (`tsc --noEmit`, `eslint`, `cargo clippy`, `nix flake check`). `git status`, `ls`,
    `cat` y `npm install` no son gates: salen con cero por razones ajenas al trabajo, y el host no
    los cuenta.

    Esto no amplía tu autorización. Ejecuta un gate sólo cuando el padre haya autorizado ese
    comando exacto o su clase; si la tarea no autoriza ninguna comprobación ejecutable, o el cambio
    es documentación o no tiene gate con sentido, dilo explícitamente en `validation` y en `risks`
    en vez de inventar uno o afirmar una corrida que no observaste. Una ausencia reportada es útil;
    un aprobado fabricado no lo es.
  '';

  appendSystemExtra = writeText "pi-append-system-extra.md" ''
    ## Investigación web

    - Para leer cualquier página pública, usar `mcp__dataimpulse__fetch_page` (la tool MCP
      `fetch_page` del server `dataimpulse`) en vez de WebFetch/fetch_content.
    - Excepción: si es documentación pública que no bloquea, WebFetch/fetch_content es más rápido y no consume gigas. El proxy es para lo que bloquea o lo que cambia por región.
    - Si el contenido depende del país (precios, stock, disponibilidad, búsquedas), pasar `country` explícito siempre. Nunca asumir el país por defecto.
    - Si hay más de un request al mismo sitio (paginado, login, flujo de 2 pasos), usar el mismo `session` en todos. Una IP por tarea, no una IP por request.
    - Ante un 403 no reintentar igual: cambiar de país o fijar `session`.
    - Ante un 503 `NO_RAY`, sacar el targeting de ciudad y dejar solo país.
    - No configurar `HTTP_PROXY` ni `HTTPS_PROXY` globalmente: el proxy se usa únicamente dentro de `mcp__dataimpulse__fetch_page` y `mcp__dataimpulse__check_exit_ip`.

    ## Cambio de tarea y continuidad

    **Codemode: backticks en scripts.** El sandbox de codemode (QuickJS) parsea el script como
    módulo JavaScript. Si necesitas backticks en un string de shell, usa el hex escape
    backslash-x-6-0 (que representa el caracter backtick). Un backtick sin escapar dentro de
    un string rompe el parsing. El forcer genera snippets con este escape automáticamente.
    Si generas código manualmente, sigue el mismo patrón.

    El usuario trabaja en sesiones largas, y arrastrar contexto ajeno es lo que más encarece el
    trabajo: cada llamada relee todo lo anterior. Tu obligación es detectar el cambio de tema y
    proponer un corte limpio.

    **Señales de que empieza otra tarea** (basta una, pero confirma con la segunda):

    - Pide algo que no depende de lo hecho en esta sesión: otro proyecto, otro repo, otro problema.
    - El objetivo declarado cambia de dominio (de NixOS a una app web, de precios a diseño de UI).
    - Aparece un «además», «otra cosa», «ahora quiero», «cambiando de tema».
    - Vuelve sobre un asunto ya cerrado aquí sin relación con el hilo activo.

    **Qué hacer, en este orden:**

    1. **No abandones a mitad de una tarea autorizada.** Si hay trabajo en curso, termínalo o deja
       el estado explícito antes de cortar.
    2. **Guarda el cierre en Engram** con `mem_save`: título con verbo, `type` adecuado
       (`decision`, `config`, `bugfix`, `discovery`, `pattern`), `scope` (`project` por defecto) y
       contenido con **What / Why / Where / Learned**. Incluye rutas exactas, commits y el
       comando que verifica el resultado. Si el trabajo fue largo, añade `mem_session_summary` con
       Goal, Instructions, Discoveries, Accomplished, Next Steps y Relevant Files.
    3. **Recomienda abrir sesión nueva**, en una o dos frases, con el motivo real: contexto limpio,
       menos tokens releídos y caché que no arrastra lo anterior. Ofrece el resumen guardado como
       punto de partida.
    4. **Sigue si el usuario dice que continúes.** La recomendación es informativa, nunca un bloqueo.

    No lo propongas en cada mensaje ni por una pregunta de seguimiento: solo cuando la tarea es
    realmente otra. Si es una duda breve sobre lo ya hecho, respóndela aquí y sigue.
  '';

  rddRouting = writeText "pi-rdd-routing.md" ''
    ## Implementation Routing

    Route work for the requested outcome with the smallest useful topology. Every change takes exactly one implementation route: direct inline, delegated direct, or ODD workflow.

    - **Direct inline:** decide or verify from 1–3 files inline. Keep one mechanical, already-understood file change inline only when it needs no research and has no unresolved design decision.
    - **Delegated direct:** delegate one narrow exploration when understanding needs 4+ files; delegate one writer for 2+ non-trivial files. Reading that prepares a write and broad research also delegate.
    - **ODD workflow:** use ODD when structured outcome, task breakdown, and evidence tracking are required.
    - File count, changed lines, size, or perceived risk alone never forces a heavier route without ambiguity.
    - These are implementation routes, not a ban on per-action delegation. Tests, builds, installs, and review actors may still use fresh workers without changing the selected route.

    ### Receipt-driven development is user-owned

    The user controls receipt-driven development with a kill switch: `gentle-ai review mode enable|disable|status`.

    - `status` is read-only. It reports the deciding source and the effective mode, and changes nothing.
    - When the user asks to stop using receipt-driven development, run `disable`. Do not argue, do not work around it, and do not propose alternatives first.
    - While it is disabled, keep implementing organically through direct inline, delegated direct, or ODD: do not start reviews, do not retry, do not reactivate it, and do not fall back to any retired path.
    - Delivery under a disabled switch follows ordinary repository policy and reports `disabled/unmanaged`, never a fabricated approval.
    - Never enable receipt-driven development on the user's behalf unless the user explicitly asks for it.
  '';

  mergeAppendSystem = writeText "merge-pi-append-system.mjs" ''
    import fs from "node:fs";

    const [targetPath, extraPath, routingPath, statePath] = process.argv.slice(2);
    const begin = "<!-- nixos:pi-portable-instructions -->";
    const end = "<!-- /nixos:pi-portable-instructions -->";
    const routingBegin = "<!-- gentle-ai:agent-routing -->";
    const routingEnd = "<!-- /gentle-ai:agent-routing -->";
    const extra = fs.readFileSync(extraPath, "utf8").trim();
    const routing = fs.readFileSync(routingPath, "utf8").trim();
    const state = fs.existsSync(statePath)
      ? JSON.parse(fs.readFileSync(statePath, "utf8"))
      : {};
    let content = fs.existsSync(targetPath) ? fs.readFileSync(targetPath, "utf8") : "";

    content = content.replace(new RegExp(`\\n?''${begin}[\\s\\S]*?''${end}\\n?`, "g"), "\n");
    content = content.replace(
      new RegExp(`\\n?''${routingBegin}[\\s\\S]*?''${routingEnd}\\n?`, "g"),
      "\n",
    );
    const legacyHeading = content.indexOf("\n## Investigación web\n");
    if (legacyHeading >= 0) content = content.slice(0, legacyHeading);
    content = content.trimEnd();

    const blocks = [];
    if (state.rdd_mode === "on") {
      blocks.push(`''${routingBegin}\n''${routing}\n''${routingEnd}`);
    }
    blocks.push(`''${begin}\n''${extra}\n''${end}`);
    const managed = blocks.join("\n\n");
    fs.writeFileSync(targetPath, `''${content ? `''${content}\n\n` : ""}''${managed}\n`, { mode: 0o644 });
  '';

  mergeState = writeText "merge-gentle-ai-state.mjs" ''
    import fs from "node:fs";

    const [statePath] = process.argv.slice(2);
    const state = fs.existsSync(statePath)
      ? JSON.parse(fs.readFileSync(statePath, "utf8"))
      : {};

    for (const key of ["installed_agents", "components"]) {
      const wanted = key === "installed_agents" ? ["pi"] : ["engram"];
      const current = Array.isArray(state[key]) ? state[key] : [];
      state[key] = [...new Set([...current, ...wanted])];
    }
    state.selection_configured = true;
    state.preset = "full-gentleman";
    state.community_tools_configured = true;
    state.persona = "gentleman";

    const previous = fs.existsSync(statePath) ? fs.statSync(statePath) : null;
    const mode = previous ? previous.mode & 0o777 : 0o600;
    const temporary = `''${statePath}.nix-tmp-''${process.pid}`;
    fs.writeFileSync(temporary, `''${JSON.stringify(state, null, 2)}\n`, { mode });
    fs.renameSync(temporary, statePath);
    fs.chmodSync(statePath, mode);
  '';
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
    repo_dir="''${GENTLE_AI_NIXOS_REPO:-$HOME/.nixos}"
    npm_prefix="''${PI_NPM_PREFIX:-$HOME/.local/share/loon-pi/npm-prefix}"
    mutable_pi="$npm_prefix/bin/pi"
    backup_dir="$agent_dir/backups/nix-gentle-ai/$(date +%Y%m%d%H%M%S)"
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

    # Raiz de los paquetes locales de Pi. Solo el guard de contexto Jev queda
    # enlazado aqui: los bytes son del flake y el home guarda la identidad.
    local_package_root="$HOME/.local/share/loon-pi-packages"
    mkdir -p "$local_package_root"

    # El guard de contexto Jev vivía como directorio copiado a mano en el home:
    # el repo tenía su fuente pero nada la desplegaba, así que un cambio en
    # pkgs/pi-jev-context-guard no llegaba nunca a Pi. Se enlaza como el resto:
    # los bytes son del flake y el home solo guarda la identidad.
    jev_guard_source="$local_package_root/pi-jev-context-guard"
    if [ ! -L "$jev_guard_source" ] || [ "$(readlink -f "$jev_guard_source" || true)" != "${piJevContextGuard}" ]; then
      if [ -e "$jev_guard_source" ] || [ -L "$jev_guard_source" ]; then
        mkdir -p "$backup_dir/local-packages"
        mv "$jev_guard_source" "$backup_dir/local-packages/pi-jev-context-guard"
      fi
      ln -s "${piJevContextGuard}" "$jev_guard_source"
    fi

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
        mkdir -p "$backup_dir/bin"
        mv "$pi_fd" "$backup_dir/bin/fd"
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
        mkdir -p "$backup_dir/legacy-pi/bin"
        mv "$legacy_pi_bin" "$backup_dir/legacy-pi/bin/pi"
      fi
      if [ -e "$legacy_pi_package" ] || [ -L "$legacy_pi_package" ]; then
        mkdir -p "$backup_dir/legacy-pi/lib/node_modules/@earendil-works"
        mv "$legacy_pi_package" "$backup_dir/legacy-pi/lib/node_modules/@earendil-works/pi-coding-agent"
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
            mkdir -p "$(dirname "$backup_dir/store-links/$package_name")"
            mv "$destination" "$backup_dir/store-links/$package_name"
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
        mkdir -p "$backup_dir/skills"
        mv "$destination" "$backup_dir/skills/$skill_name"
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
        mkdir -p "$backup_dir/extensions"
        mv "$retired_destination" "$backup_dir/extensions/$retired_extension"
      fi
    done

    rm -f "$agent_dir/extensions/loon-antigravity-quota-fallback.ts"

    # Remove the replaced subagent/todo implementations from the mutable Pi
    # tree. Keep them recoverable in the same backup area used for migrations.
    retire_package() {
      package_name="$1"
      destination="$npm_node_modules/$package_name"
      if [ -e "$destination" ] || [ -L "$destination" ]; then
        mkdir -p "$(dirname "$backup_dir/$package_name")"
        mv "$destination" "$backup_dir/$package_name"
      fi
    }
    retire_package "pi-subagents-j0k3r"
    retire_package "@tintinweb/pi-subagents"
    retire_package "@juicesharp/rpiv-todo"
    # Pi ≥ 0.99 trae MCP propio y gentle-ai retira el adaptador, así que su
    # árbol deja de declararse y sale del camino mutable (recuperable desde el
    # backup de esta activación si algún día se reinstala a mano).
    retire_package "pi-mcp-adapter"
    # Plugin Antigravity retirado (2026-11-18): su árbol mutable sale del camino
    # de carga y queda recuperable desde el backup de esta activación. No basta
    # con dejar de declararlo, porque la instalación anterior seguiría en
    # node_modules y Pi la cargaría igual.
    retire_package "pi-antigravity"
    rm -rf "$local_package_root/pi-antigravity-alt"
    rm -f "$agent_dir/commandcode-models.json"
    rm -f "$agent_dir/state/antigravity-quota-fallback.json"

    # Retire only obsolete standalone companions. Pi is intentionally mutable
    # now, and the `gentle-ai` launcher resolves gentle-pi's verified binary.
    retire_binary() {
      legacy_path="$1"
      if [ -e "$legacy_path" ] || [ -L "$legacy_path" ]; then
        mkdir -p "$backup_dir/legacy-binaries"
        mv "$legacy_path" "$backup_dir/legacy-binaries/$(basename "$legacy_path")"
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
      mkdir -p "$backup_dir/gentle-ai"
      mv "$dev_binary_config" "$backup_dir/gentle-ai/dev-binary.json"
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
    install_missing_package pi-discord-activity npm:pi-discord-activity
    install_missing_package pi-web-access npm:pi-web-access
    install_missing_package pi-btw npm:pi-btw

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
    node "${mergeModels}" "$agent_dir/models.json" "${manifest}"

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
    node "${syncAgentRouting}" "$agent_dir" "${manifest}"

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
      retired_state_path="$agent_dir/$retired_state_name"
      if [ -e "$retired_state_path" ] || [ -L "$retired_state_path" ]; then
        mkdir -p "$backup_dir/pi-mcp-adapter"
        mv "$retired_state_path" "$backup_dir/pi-mcp-adapter/$retired_state_name"
      fi
    done

    # mcp.json es el único config de MCP de usuario que Pi lee por sí mismo.
    config_name=mcp.json
    target_path="$agent_dir/$config_name"
    if ! [ -L "$target_path" ] && [ -e "$target_path" ]; then
      mkdir -p "$(dirname "$backup_dir/$config_name")"
      mv "$target_path" "$backup_dir/$config_name"
    elif [ -L "$target_path" ] && [ "$(readlink -f "$target_path" || true)" != "${mcpConfig}" ]; then
      mkdir -p "$(dirname "$backup_dir/$config_name")"
      mv "$target_path" "$backup_dir/$config_name"
    fi
    if [ ! -L "$target_path" ]; then
      ln -s "${mcpConfig}" "$target_path"
    fi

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
}
