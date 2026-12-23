"""Herramientas de AlfalfaCode dentro de Claude Code: hoy, encargar trabajo a otros modelos.

La CLI las ve como un servidor MCP «alfalfa» que vive en este proceso: sus mensajes llegan por el mismo canal
que los permisos (`mcp_message`), sin puertos ni otro programa. Cada llamada pasa por `WorkspaceTools.call`, como
la de un modelo nativo: misma validación, mismos permisos y mismos topes.
"""
from __future__ import annotations

import asyncio
import json

SERVIDOR = 'alfalfa'
PREFIJO = 'mcp__' + SERVIDOR + '__'
MAX_MODELOS = 60
VERSION_MCP = '2025-06-18'

INSTRUCCIONES = (
    'AlfalfaCode lets you delegate to models from other providers (GPT, DeepSeek, GLM, Gemini…) with '
    + PREFIJO + 'spawn_agent. Use it when the user asks another model to do something or to split the work between '
    'models; do not send their code to another provider on your own initiative. Call ' + PREFIJO + 'list_agents first '
    'to get the exact model ids the user can use. For parallel work of your own, use your own agents. Check what '
    'they return before relying on it.')
_ENCARGAR = (
    'Give a well-scoped task to a model from another provider. It works in the same folder with its own conversation '
    'and AlfalfaCode asks the user for its permissions. message: the complete task and what to report back; it does '
    'not see this conversation unless fork_context is true. model: an exact id from list_agents. agent_type: general '
    '(default, can edit and run commands) or explorador (read-only). Without background it waits and returns the '
    'report; with background: true it returns an id at once and you collect the report with wait_agent. Never give '
    'two agents the same files to edit.')


def activo(rt):
    """Sólo la conversación principal encarga: un subagente no lanza otros."""
    return getattr(rt.manager, 'subagentes', None) is not None and not rt.task.get('subagente_de')


def configuracion(rt):
    """`--mcp-config`: sólo este servidor, o ninguno."""
    servidores = {SERVIDOR: {'type': 'sdk', 'name': SERVIDOR}} if activo(rt) else {}
    return json.dumps({'mcpServers': servidores})


def nombre_propio(nombre):
    """`spawn_agent` de `mcp__alfalfa__spawn_agent`; None si no es una de estas."""
    return nombre[len(PREFIJO):] if isinstance(nombre, str) and nombre.startswith(PREFIJO) else None


def herramientas():
    from ..proveedores.nativo.herramientas import AGENT_TOOLS
    lista = []
    for spec in AGENT_TOOLS:
        f = spec['function']
        esquema, descripcion = f['parameters'], f['description']
        if f['name'] == 'spawn_agent':
            # Sin modelo heredaría el de la sesión, otro Claude Code: para eso tiene sus propios agentes.
            descripcion, esquema = _ENCARGAR, dict(esquema, required=['message', 'model'])
        elif f['name'] == 'list_agents':
            descripcion += ' It also returns the model ids you can pass to spawn_agent.'
        # A mano desde el principio: si no, la CLI las esconde tras su buscador de herramientas.
        lista.append({'name': f['name'], 'description': descripcion, 'inputSchema': esquema,
                      '_meta': {'anthropic/alwaysLoad': True}})
    return lista


def _modelos():
    """Los ids con los que este usuario puede encargar ya; aparte, los gratis, que pueden usar sus datos."""
    from .. import proveedores
    from ..proveedores.claude_code import es_de_claude_code
    filas = [f for f in proveedores.listar_modelos()[0] if isinstance(f.get('name'), str) and not f.get('falta_clave')
             and not es_de_claude_code(f['name']) and 'embed' not in f['name'].lower()]
    filas.sort(key=lambda f: f.get('recomendado') is False)
    gratis = [f['name'] for f in filas if f.get('gratis')]
    datos = {'models': [f['name'] for f in filas if not f.get('gratis')][:MAX_MODELOS]}
    if gratis:
        datos['free_models_that_may_train_on_your_data'] = gratis[:20]
    return datos


async def _llamar(rt, nombre, args):
    if nombre == 'spawn_agent':
        from .. import proveedores
        modelo = args.get('model')
        if not isinstance(modelo, str) or not modelo.strip():
            raise ValueError('Falta model: pide los disponibles con list_agents.')
        proveedor = proveedores.para_modelo(modelo)[0]
        if not proveedor.configurado():
            raise ValueError(proveedor.falta())
    if nombre in ('spawn_agent', 'send_input') and rt.antes_de_cambiar is not None:
        await rt.antes_de_cambiar()   # la instantánea de deshacer, antes de que otro agente edite
    resultado = await rt.tools.call(nombre, args)
    if nombre == 'list_agents':
        resultado = dict(resultado, **await asyncio.to_thread(_modelos))
    return resultado


async def responder(rt, mensaje):
    """La respuesta JSON-RPC a un mensaje MCP de la CLI."""
    mensaje = mensaje if isinstance(mensaje, dict) else {}
    metodo, datos = mensaje.get('method'), mensaje.get('params') or {}
    base = {'jsonrpc': '2.0', 'id': mensaje.get('id')}
    if metodo == 'initialize':
        from .. import __version__
        return dict(base, result={'protocolVersion': datos.get('protocolVersion') or VERSION_MCP,
                                  'capabilities': {'tools': {}},
                                  'serverInfo': {'name': SERVIDOR, 'version': __version__}})
    if metodo == 'tools/list':
        return dict(base, result={'tools': herramientas() if activo(rt) else []})
    if metodo == 'tools/call':
        nombre, args = datos.get('name'), datos.get('arguments')
        try:
            if not activo(rt) or nombre not in {h['name'] for h in herramientas()}:
                raise ValueError('Herramienta no disponible: ' + str(nombre)[:100])
            resultado, fallo = await _llamar(rt, nombre, args if isinstance(args, dict) else {}), False
        except (ValueError, OSError, RuntimeError, asyncio.TimeoutError) as exc:
            resultado, fallo = {'error': str(exc) or 'No se pudo completar.'}, True
        return dict(base, result={'content': [{'type': 'text', 'text': json.dumps(resultado, ensure_ascii=False)}],
                                  'isError': fallo})
    if 'id' not in mensaje or str(metodo).startswith('notifications/') or metodo == 'ping':
        return dict(base, result={})
    return dict(base, error={'code': -32601, 'message': 'Method not found'})
