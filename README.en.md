# AlfalfaCode

[Español](README.md) · English

AlfalfaCode is an open-source coding agent built in Peru. Use it from a native
SwiftUI app on macOS or from the terminal with `alfalfa`. Open a repository, give
the agent a task, and review its work. You can pick a model and control what the
agent can run.

## Install

The Mac app requires macOS 14 or later. Download the signed and notarized DMG
for your Mac, then drag AlfalfaCode into Applications.

- [Apple Silicon DMG](https://github.com/yuntakit/AlfalfaCode/releases/latest/download/AlfalfaCode.dmg)
- [Intel DMG](https://github.com/yuntakit/AlfalfaCode/releases/latest/download/AlfalfaCode-intel.dmg)

On Apple Silicon, Homebrew can install the app and the CLI separately:

```sh
brew install --cask 0sw2ld0/tap/alfalfacode
brew install 0sw2ld0/tap/alfalfa
```

The app bundles its own engine. For the CLI on either Mac architecture, you can
also use the [standalone installer](docs/guia/instalar.md):

```sh
curl -fsSL https://alfalfacode.cuycoders.dev/instalar.sh | sh
```

The CLI also runs on [Ubuntu 24.04 and WSL2](docs/USO.md#linux), with bubblewrap
for command isolation.

## Try your first task

In the app, open a repository and ask the agent to explain how the project is
tested. From the terminal, run this from the repository directory:

```sh
alfalfa "Explain how to run this project's tests."
```

Use the model picker to select a provider. AlfalfaCode supports Ollama locally
or in the cloud, OpenAI, Anthropic, OpenRouter, OpenCode Zen, and other
OpenAI-compatible providers. The picker also lists currently available free
models. To connect OpenRouter from the CLI:

```sh
alfalfa --connect openrouter
```

The Alfalfa provider can also be activated with a CUY courtesy code. On Intel
Macs, that provider requires a T2 chip.

See the [first-run guide](docs/guia/primera-vez.md), [provider setup](docs/guia/proveedores.md),
and [model pricing and budgets](docs/guia/catalogo.md). The detailed guides are
in Spanish.

On macOS, you can also connect your **ChatGPT plan** in **Settings → Providers**.
Choose an available ChatGPT model for inference while AlfalfaCode runs the
session and its tools locally. [Provider setup](docs/guia/proveedores.md#plan-de-chatgpt-en-macos).

## Try the approval flow

1. Open a disposable project folder in the Mac app and choose manual mode.
2. Ask the agent to run `mkdir pacai-demo-marker`. Stop the turn when its permission prompt appears.
3. Send a new task in the same session, such as asking the agent to list the project's files.

By default, macOS commands run in the Seatbelt sandbox with network access
blocked. Manual mode asks before file edits and commands that change state. The
[permissions guide](docs/guia/permisos.md) describes each mode.

## What you can do

- Run parallel subagents and queue messages while the agent is working. See [subagents](docs/guia/subagentes.md) and [message queues](docs/guia/ocupado.md).
- Resume or fork a session, search local session history, and restore earlier project states. See [sessions](docs/guia/sesiones.md) and [undo](docs/guia/deshacer.md).
- Bring project instructions, skills, hooks, and MCP servers into the workflow. See [migration](docs/guia/migrar.md) and [skills and memory](docs/guia/habilidades.md).
- MCP calls combine pending approval reasons in one prompt. For local `stdio`
  servers, session approval can cover both reasons. Set `"salida_confiable": true`
  in `mcp.json` only for a `stdio` server without network access whose output you
  fully trust. External content from other sources remains protected.
  `--approve mcp__emulador__orden,mcp__emulador__esperar` (`--aprobar`) preapproves only those
  exact local tool names for the session, without granting external-content approval.
  `--mcp emulador --light-context` limits the servers and skips project instructions
  while preserving user instructions. The initial system, instruction and tool-schema
  token estimates are shown before the first request.
  At 80% of the dollar budget, the model is told to wrap up and shown the remaining
  balance. This does not raise the cap.
  Servers without direct tools start on discovery or schema loading. Use
  `servidor:emulador` to search only that server. `npx` reuses a per-user cache under
  `$TMPDIR` unless `entorno.npm_config_cache` overrides it. Trust and reuse notices are
  logged once per tool and long outputs are truncated. On macOS, `"escritura":
  ["/path/to/data"]` grants a `stdio` server extra writable directories, excluding
  the home directory, its ancestors, `.git` and sensitive home directories such as
  `~/.alfalfa`, `~/.ssh`, `~/.gnupg`, `~/Library/Keychains` and `~/Library/LaunchAgents`.
  Parents and children of those sensitive directories are also excluded.
- `--max-steps N` (`--max-pasos`, 1–1000) sets the per-turn step limit, including when launching
  with `--pacai`. Medium effort defaults to 150. The model gets a warning near
  80%, updated on each request except in reviews and brainstorming. Reaching the limit exits the CLI with code `4`; `alfalfa.closing` reports
  `step_limit_reached` over PACAI. Use `--reanudar ID` to continue.
- Undo starts a background snapshot unless the turn is in Plan or read-only mode.
  Tools that may write, including MCP tools, wait for it. Outside Git, size estimates remain bounded.
- Empty searches and failures with no external content do not trigger extra approval.
  Open findings include the command or tool, working directory and redacted output tail.
- `python -m alfalfa --help` shows the same help as `alfalfa --help`.
- When a command prompt offers a safe prefix, answer `e` to approve the prefix
  only for the current session. Ordinary session approval still matches the
  exact command. Interpreter prefixes such as `python -m pytest` are not offered
  because they can execute project code. If a command hits a sandbox denial
  and you approve a retry outside it, AlfalfaCode remembers where to ask in
  the same session and directory, even after a one-time approval. The same
  command or a remembered safe prefix gets one prompt to run outside the
  sandbox, with no separate network prompt. This grants no permission and
  does not apply to dangerous commands or recognized scripts.
- Use the Mac app's browser and app testing tools. See the [browser guide](docs/guia/navegador.md) and [Mac app testing](docs/guia/apps-mac.md).

The macOS app can open Antigravity CLI as an external agent over ACP. You can
approve a text task sent from an AlfalfaCode chat to Antigravity. Antigravity can
also query the AlfalfaCode model you select when connecting, using MCP.
[Set up Antigravity and delegation](docs/guia/antigravity.md).

## Integrate with PACAI

Launch `alfalfa --pacai` from your client to exchange PACAI 0.3 messages over
stdin and stdout. The Mac app uses the same interface for its agent sessions.
The [PACAI integration guide](docs/USO.md#control-con-pacai-alfalfa---pacai)
covers the handshake, tool approvals, and the `alfalfa` extension.

## More information

- [Documentation index in Spanish](docs/guia/README.md)
- [Building and packaging the Mac app](alfalfa-mac/EMPAQUETADO.md)
- [Tests](docs/guia/pruebas.md)
- [Release notes and downloads](https://github.com/yuntakit/AlfalfaCode/releases)

AlfalfaCode is released under the [MIT License](LICENSE). See the
[Spanish README](README.md#procedencia) for third-party credits.
