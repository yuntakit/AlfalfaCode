"""Qué agente lanzó una sesión, si no fue la persona.

Otros agentes usan AlfalfaCode como una orden más: Claude Code encarga diez imágenes en diez carpetas temporales y
cada una salía en la barra de la app como un proyecto de la persona. Se guarda en `task.json`, `meta.lanzador`, y
sale en `--sessions` como `lanzada_por`, para que la app las junte aparte.

Los agentes se delatan en el entorno de las órdenes que lanzan. Las variables son las que comprueba `detect-agent`
de Vercel, menos las que también tiene la terminal de una persona: `CURSOR_TRACE_ID` está en toda la de Cursor y
`COPILOT_MODEL` se pone en el perfil del shell. Ante la duda, fue la persona: que una sesión suya desaparezca de su
proyecto es peor que ver un proyecto de más.
"""
from __future__ import annotations

import os
import re
import sys
import tempfile

PERSONA = 'persona'
# Lo que dicen de sí la app de Mac y la extensión de VS Code (`persona`) o un guion que quiera su nombre.
DICHO = 'ALFALFA_LANZADA_POR'
# La sesión de AlfalfaCode que corre la orden (`terminal.py`): la pone ella, así que manda sobre todo lo heredado.
SESION = 'ALFALFA_SESION'
VARIABLES = (
    ('CLAUDECODE', 'Claude Code'),
    ('CODEX_THREAD_ID', 'Codex'), ('CODEX_SANDBOX', 'Codex'), ('CODEX_CI', 'Codex'),
    ('GEMINI_CLI', 'Gemini CLI'),
    ('CURSOR_AGENT', 'Cursor'),
    ('ANTIGRAVITY_AGENT', 'Antigravity'),
    ('COPILOT_AGENT_SESSION_ID', 'GitHub Copilot'), ('COPILOT_CLI', 'GitHub Copilot'),
    ('OPENCODE', 'OpenCode'),
    ('AUGMENT_AGENT', 'Augment'),
)
# El nombre que se pone cada uno en AI_AGENT, como `claude-code_2-1-354_agent`.
DECLARADO = 'AI_AGENT'
CONOCIDOS = (('claude', 'Claude Code'), ('codex', 'Codex'), ('gemini', 'Gemini CLI'), ('cursor', 'Cursor'),
             ('antigravity', 'Antigravity'), ('github-copilot', 'GitHub Copilot'), ('opencode', 'OpenCode'))
# Una sesión de antes de guardar esto, en una carpeta temporal: de un agente o de un guion, no se sabe cuál.
SIN_NOMBRE = 'otro programa'
TEMPORALES = ('/private/tmp/', '/tmp/', '/private/var/folders/', '/var/folders/', '/private/var/tmp/', '/var/tmp/')
MAXIMO = 40


def _nombre(texto):
    """Una línea corta y sin caracteres de control: lo escribe otro programa y la app lo enseña."""
    limpio = ' '.join(''.join(c if c.isprintable() else ' ' for c in str(texto or '')).split())
    return limpio[:MAXIMO].rstrip()


def _interactiva():
    """La persona la escribió en su terminal, aunque la abriera un agente (un `tmux` arrancado por él)."""
    try:
        return sys.stdin.isatty() and sys.stdout.isatty()
    except (AttributeError, ValueError):
        return False


def agente(ambiente=None, interactiva=None):
    """El nombre del agente que lanza este proceso, o None si es la persona."""
    ambiente = os.environ if ambiente is None else ambiente
    if ambiente.get(SESION):
        return 'AlfalfaCode'
    dicho = _nombre(ambiente.get(DICHO))
    if dicho:
        return None if dicho.casefold() == PERSONA else dicho
    if _interactiva() if interactiva is None else interactiva:
        return None
    for variable, nombre in VARIABLES:
        if ambiente.get(variable):
            return nombre
    declarado = _nombre(ambiente.get(DECLARADO))
    conocido = next((nombre for clave, nombre in CONOCIDOS if declarado.casefold().startswith(clave)), None)
    return conocido or re.split(r'[_@/]', declarado)[0].strip() or None


_este = {}


def de_este_proceso():
    """`agente()`, una vez por proceso. Lo dicho se quita del entorno: si no, las órdenes de la sesión lo heredarían y
    otro agente que lanzaran pasaría por la persona."""
    if 'agente' not in _este:
        _este['agente'] = agente()
        os.environ.pop(DICHO, None)
    return _este['agente']


def _en_temporal(cwd):
    raices = TEMPORALES + (os.path.realpath(tempfile.gettempdir()) + '/',)
    return isinstance(cwd, str) and cwd.startswith(raices)


def de(task):
    """Quién lanzó la sesión guardada, o None si fue la persona."""
    meta = task.get('meta')
    lanzador = meta.get('lanzador') if isinstance(meta, dict) else None
    if lanzador is None:
        return SIN_NOMBRE if _en_temporal(task.get('cwd')) else None
    return None if lanzador == PERSONA else _nombre(lanzador) or None
