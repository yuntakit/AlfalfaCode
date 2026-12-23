"""Las herramientas de Claude Code con los nombres y argumentos de AlfalfaCode.

Es la vuelta de `hooks/nombres.py`: así la app agrupa, describe y dibuja las llamadas de Claude Code como
las de cualquier otro motor, y deshacer reconoce cuáles tocan archivos. Una sin equivalente conserva su
nombre y sus argumentos.
"""
from __future__ import annotations

import shlex
from pathlib import Path

from ..hooks.nombres import NoRepresentable, argv_literal
from .puente import nombre_propio

ORDEN = 'Bash'
EDITORAS = ('Edit', 'MultiEdit', 'Write', 'NotebookEdit')
# Las que siempre pasan por los permisos de AlfalfaCode, digan lo que digan los ajustes de Claude Code.
CONTROLADAS = (ORDEN, *EDITORAS)
# Fuera de estas sesiones: siguen vivas al cerrar el turno, hablan con otras sesiones de Claude Code,
# cambian la sesión de carpeta o de modo por su cuenta, o esperan una tarjeta que AlfalfaCode no tiene.
RETIRADAS = ('AskUserQuestion', 'CronCreate', 'CronDelete', 'CronList', 'ScheduleWakeup', 'RemoteTrigger',
             'PushNotification', 'Monitor', 'EnterWorktree', 'ExitWorktree', 'EnterPlanMode', 'ExitPlanMode',
             'ListAgents', 'SendMessage', 'SendToProject', 'SendToProjectContext')
_DE_LA_SHELL = frozenset({'eval', 'exec', 'command', 'builtin', 'source', '.', 'time', 'coproc'})


def argv_de(orden):
    """La orden como argv: literal si no usa la shell; si no, la shell que la interpreta."""
    try:
        argv = argv_literal(orden)
    except NoRepresentable:
        argv = None
    # `X=1 git push` o `eval "git push"`: sin la shell delante, las reglas verían un programa que no es.
    if argv is None or '=' in argv[0] or argv[0] in _DE_LA_SHELL:
        return ['bash', '-lc', str(orden or '')]
    return argv


_ANTES_DE_OTRA = frozenset({'if', 'then', 'elif', 'else', 'while', 'until', 'do', '!', '{', 'eval', 'exec'})


def ordenes_escondidas(orden):
    """Los argv que van tras `then`, `do`, `eval`, `exec`…, que las reglas por prefijo no ven solas. Claude Code
    escribe shell mucho más que un motor nativo; de más no importa, porque sólo sirven para prohibir o preguntar."""
    lector = shlex.shlex(str(orden or '').replace('\n', ' ; '), posix=True, punctuation_chars=True)
    lector.commenters = ''
    try:
        palabras = list(lector)
    except ValueError:
        return []
    tramos, encontradas = [[]], []
    for palabra in palabras:
        if palabra and set(palabra) <= set('();<>|&'):
            tramos.append([])
        else:
            tramos[-1].append(palabra)
    for tramo in tramos:
        resto = list(tramo)
        while resto and resto[0] in _ANTES_DE_OTRA:
            resto.pop(0)
        if resto and len(resto) < len(tramo):
            encontradas.append(argv_de(' '.join(resto) if 'eval' in tramo[:-len(resto)] else shlex.join(resto)))
    return encontradas


def ruta_de(raiz, ruta):
    """Relativa al proyecto si está dentro (con los enlaces resueltos); si no, absoluta."""
    destino = (Path(raiz) / str(ruta or '')).resolve()
    base = Path(raiz).resolve()
    return str(destino.relative_to(base)) if destino.is_relative_to(base) else str(destino)


def traducir(nombre, entrada, raiz):
    """(nombre, argumentos) de AlfalfaCode para una llamada de Claude Code."""
    e = entrada if isinstance(entrada, dict) else {}
    if nombre_propio(nombre):
        return nombre_propio(nombre), e
    if nombre == ORDEN:
        proposito = str(e.get('description') or '').strip() or 'Ejecutar una orden'
        return 'run_command', {'argv': argv_de(e.get('command')), 'purpose': proposito}
    if nombre == 'Read':
        return 'read_file', {'path': ruta_de(raiz, e.get('file_path')),
                             **{k: e[k] for k in ('offset', 'limit') if k in e}}
    if nombre == 'Write':
        ruta = ruta_de(raiz, e.get('file_path'))
        nuevo = not (Path(raiz) / ruta).exists()
        return 'write_file', {'path': ruta, 'content': e.get('content'),
                              **({'expected_sha256': 'NEW'} if nuevo else {})}
    if nombre == 'Edit':
        return 'edit_file', {'path': ruta_de(raiz, e.get('file_path')), 'old': e.get('old_string'),
                             'new': e.get('new_string'),
                             **({'replace_all': True} if e.get('replace_all') is True else {})}
    if nombre == 'MultiEdit':
        cambios = [c for c in e.get('edits') or [] if isinstance(c, dict)]
        return 'edit_file', {'path': ruta_de(raiz, e.get('file_path')),
                             'old': '\n'.join(str(c.get('old_string') or '') for c in cambios),
                             'new': '\n'.join(str(c.get('new_string') or '') for c in cambios)}
    if nombre == 'NotebookEdit':
        return 'edit_file', {'path': ruta_de(raiz, e.get('notebook_path')), 'old': '',
                             'new': str(e.get('new_source') or '')}
    if nombre == 'Grep':
        return 'search', {'query': str(e.get('pattern') or ''), 'path': ruta_de(raiz, e.get('path'))}
    if nombre == 'Glob':
        return 'list_files', {'path': ruta_de(raiz, e.get('path')), 'pattern': str(e.get('pattern') or '')}
    if nombre == 'WebSearch':
        return 'web_search', {'query': str(e.get('query') or '')}
    if nombre == 'WebFetch':
        return 'read_web', {'url': str(e.get('url') or '')}
    if nombre in ('Task', 'Agent'):
        return 'spawn_agent', {'description': str(e.get('description') or ''), 'message': str(e.get('prompt') or '')}
    return str(nombre), e


def texto_del_resultado(contenido):
    """El texto de un `tool_result`: una cadena o una lista de bloques (las imágenes se nombran)."""
    if isinstance(contenido, str):
        return contenido
    partes = []
    for bloque in contenido if isinstance(contenido, list) else []:
        if isinstance(bloque, dict):
            partes.append(str(bloque.get('text') or '') if bloque.get('type') == 'text'
                          else '[' + str(bloque.get('type')) + ']')
    return '\n'.join(partes)
