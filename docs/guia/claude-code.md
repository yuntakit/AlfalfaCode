# Usar Claude Code en una sesión

Una sesión con un modelo `claude-code/…` la lleva la CLI oficial de Claude Code que tienes instalada. La
conversación, los permisos, deshacer y el historial son los de AlfalfaCode. Funciona en la app de Mac, en la
terminal y con PACAI.

```bash
alfalfa --model claude-code/opus "explica cómo arranca el servidor"
alfalfa --resume ID --model claude-code/sonnet "sigue"
```

Modelos: `claude-code/default` (el que tenga Claude Code), `fable`, `opus`, `sonnet`, `haiku` o un id completo,
como `claude-code/claude-opus-5-6`. Puedes cambiar de modelo a mitad de sesión, también desde o hacia otro
proveedor: Claude Code recibe en texto lo que aún no conoce.

## Requisitos y cuenta

1. [Instala Claude Code](https://code.claude.com/docs/en/setup). Se busca en `~/.local/bin`, el `PATH`, Homebrew y
   `/usr/bin`. `ALFALFA_CLAUDE_CODE=/ruta/claude` fija otra y `ALFALFA_CLAUDE_CODE=0` lo apaga.
2. Inicia sesión en la propia CLI con `claude auth login`.

AlfalfaCode ejecuta el programa sin modificar y no lee, guarda ni reenvía sus credenciales. Tampoco le pasa la clave
de Anthropic guardada en AlfalfaCode. Si tienes `ANTHROPIC_API_KEY` en el entorno, Claude Code la usará según sus
propias reglas. El uso cuenta en tu plan o en tu cuenta de API, según cómo entraste.

## Permisos

Cada orden y cada edición pasa por AlfalfaCode, aunque los ajustes de Claude Code la permitan:

- Valen los modos, `reglas.toml`, los hooks `PreToolUse` y lo aprobado en la sesión.
- Las órdenes corren en el sandbox de Claude Code: escriben en el proyecto y preguntan por cada dominio nuevo. Salir
  de él pide permiso. En Linux necesita sus dependencias; sin sandbox, la sesión no arranca.
- Editar fuera del proyecto o un archivo delicado (`.env`, claves) pregunta en todos los modos salvo Omitir permisos.
- En Plan y con `--read-only` se retiran las herramientas que cambian algo.
- Leer lo controla Claude Code: dentro del proyecto no pregunta, tampoco por un `.env`.

El sandbox de Claude Code puede dejar una carpeta `.claude/.cc-writes` vacía en el proyecto.

## Coste

Con una suscripción se enseña el equivalente en precio de API, que no es gasto y no cuenta para los topes en dólares.
Con una clave de API sí cuenta, y desde el segundo turno la CLI recibe lo que queda del presupuesto.

## Qué no incluye

- Los servidores MCP, la memoria, las pantallas (`ui`) y el navegador de AlfalfaCode, y los MCP y conectores de
  Claude Code.
- Los ajustes del proyecto (`.claude/settings.json`), porque la CLI no pregunta en este modo si confías en la carpeta.
  Los de tu usuario sí se usan. `AGENTS.md` y `CLAUDE.md` se le pasan como instrucciones.
- Subagentes de AlfalfaCode, lluvia de ideas, revisión con otros ojos y proyectos con reglas de equipo.
- Un mensaje escrito durante el turno espera al siguiente; «Redirigir» lo manda ya.

La CLI pide los permisos por el mismo canal que usa el SDK oficial, que Anthropic no documenta para otros programas.
Si una versión nueva lo cambia, las órdenes y ediciones se niegan en vez de ejecutarse sin preguntar.
