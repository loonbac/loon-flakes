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
