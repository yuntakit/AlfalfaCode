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
- Leer lo controla Claude Code: dentro del proyecto no pregunta, tampoco por un `.env`. En macOS, [las claves de los
  proveedores](proveedores.md#dónde-se-guardan-las-claves) no las puede leer.

El sandbox de Claude Code puede dejar una carpeta `.claude/.cc-writes` vacía en el proyecto.

## Su lista de tareas

Las tareas que Claude Code se apunta son el plan de la sesión: salen en la [miga de pan y en el canvas](plan.md), como los
pasos de cualquier otro modelo.

## Como subagente de otro modelo

En una sesión con GPT, GLM u otro modelo puedes pedir «encárgale a Claude Code que revise los permisos». El principal
lo lanza con `spawn_agent` y `model: "claude-code/default"` (o `opus`, `sonnet`…), recibe su informe y puede seguir la
conversación con `send_input`. Se ve en el panel «Subagentes» y sus tarjetas de permiso dicen que es él quien pide.

- Tiene los permisos y el modo de la sesión. Con el tipo `explorador` sólo lee, y un tipo tuyo con `tools:` limita
  también sus herramientas. No lanza otros agentes.
- Empieza sin la conversación, salvo con `fork_context`. Un mensaje que le llega mientras trabaja lo lee al acabar lo
  que hace; con `interrupt` lo deja y lo atiende ya.
- Gasta tu plan o tu cuenta de Claude, así que el modelo principal sólo debe usarlo si lo pides. Lo que gasta cuenta
  en la sesión. Con clave de API y varios a la vez, cada uno recibe como tope lo que quedaba al empezar.
- En `~/.alfalfa/agents/*.md` puedes fijarlo con `model: claude-code/opus`. Un agente que llega con el proyecto no.

## Encargar trabajo a otros modelos

En una sesión de Claude Code puedes pedir «encárgale a DeepSeek que busque todos los usos de esta función y haz tú el
cambio». Claude Code lanza a ese modelo como subagente de AlfalfaCode, recoge su informe y puede seguir hablando con él.
Varios trabajan a la vez, y el turno no acaba hasta tener sus informes.

- Sirve cualquier modelo de los proveedores que tengas configurados. Claude Code recibe la lista con sus ids exactos;
  los gratis van aparte, porque pueden usar tus datos para entrenar.
- Lo que haga el otro modelo pide permiso como en cualquier subagente. Encargarle la tarea no abre una tarjeta: el texto
  y lo que lea del proyecto van a su proveedor, así que Claude Code tiene instrucciones de hacerlo sólo si lo pides.
- Lo que gasta cuenta en la sesión y en sus topes.
- Los agentes propios de Claude Code siguen funcionando aparte, con modelos de Claude.

## Coste

Con una suscripción se enseña el equivalente en precio de API, que no es gasto y no cuenta para los topes en dólares.
Con una clave de API sí cuenta, y la CLI recibe como tope lo que queda del presupuesto.

## Qué no incluye

- Tus servidores MCP, la memoria, las pantallas (`ui`) y el navegador de AlfalfaCode, y los MCP y conectores de
  Claude Code.
- Los ajustes del proyecto (`.claude/settings.json`), porque la CLI no pregunta en este modo si confías en la carpeta.
  Los de tu usuario sí se usan. `AGENTS.md` y `CLAUDE.md` se le pasan como instrucciones.
- La lluvia de ideas, revisión con otros ojos y proyectos con reglas de equipo.
- Un mensaje escrito durante el turno espera al siguiente; «Redirigir» lo manda ya.

La CLI pide los permisos por el mismo canal que usa el SDK oficial, que Anthropic no documenta para otros programas.
Si una versión nueva lo cambia, las órdenes y ediciones se niegan en vez de ejecutarse sin preguntar.
