"""Los permisos de AlfalfaCode para lo que pide Claude Code (`can_use_tool`).

La CLI pregunta por cada orden y cada edición (`permissions.ask` en `ajustes_de`), y aquí se decide con lo
mismo que en una sesión nativa: el modo, `reglas.toml`, las órdenes peligrosas y lo ya aprobado en la sesión.
Las órdenes corren en el sandbox de la propia CLI, que pregunta por cada dominio nuevo.
Todo lo que no se reconoce, o falla, se niega.
"""
from __future__ import annotations

import asyncio
import json
import sys
from pathlib import Path
from uuid import uuid4

from ..permisos import modos
from ..permisos.bajo_demanda import FORCED_RM, PELIGROSO, RED, REGLA_USUARIO, SALIR, _borrado_local
from ..permisos.peligrosos import dangerous_command_match
from ..permisos.rutas import carpeta_de_claves
from .herramientas import CONTROLADAS, ORDEN, RETIRADAS, ordenes_escondidas, traducir
from .puente import activo, nombre_propio

RED_DEL_SANDBOX = 'SandboxNetworkAccess'


def ajustes_de(modo):
    """`--settings` de la CLI. `ask` gana a cualquier `allow` que el usuario tenga en Claude Code."""
    ajustes = {'permissions': {'ask': list(CONTROLADAS)},
               'sandbox': {'enabled': modo != modos.OMITIR, 'autoAllowBashIfSandboxed': False,
                           # Sin sandbox no se ejecuta «por si acaso»: la CLI falla y lo dice.
                           'failIfUnavailable': modo != modos.OMITIR}}
    if sys.platform == 'darwin':
        # Como en nuestro sandbox: las claves de los proveedores no se leen. En las reglas, una ruta
        # absoluta empieza por dos barras.
        claves = str(carpeta_de_claves())
        ajustes['permissions']['deny'] = [f'Read(/{claves}/**)', f'Edit(/{claves}/**)']
        ajustes['sandbox']['filesystem'] = {'denyRead': [claves], 'denyWrite': [claves]}
    return ajustes


# Lo que se le quita a Claude Code cuando la sesión, el modo o el tipo de subagente quitan lo nuestro.
_EQUIVALENTES = {'run_command': (ORDEN,), 'write_file': ('Write',), 'edit_file': ('Edit', 'MultiEdit', 'NotebookEdit'),
                 'read_file': ('Read',), 'search': ('Grep',), 'list_files': ('Glob',)}
_DE_SUBAGENTE = {'spawn_agent': ('Task', 'Agent', 'Workflow'), 'web_search': ('WebSearch',), 'read_web': ('WebFetch',)}


def retiradas(rt):
    """Las herramientas de Claude Code que esta sesión o este subagente no tiene."""
    mapa = dict(_EQUIVALENTES, **(_DE_SUBAGENTE if rt.task.get('subagente_de') else {}))
    fuera = [ajena for nativa, ajenas in mapa.items() if nativa in rt.excluded_tools for ajena in ajenas]
    return RETIRADAS + tuple(fuera)


class Permisos:
    def __init__(self, rt):
        self.rt, self.retiradas = rt, frozenset(retiradas(rt))
        self.raiz = Path(rt.task['cwd']).resolve()
        self.orden = (['bash'], 'Orden de Claude Code')
        # Una tarjeta cada vez: la terminal sólo puede preguntar una cosa.
        self.turno = asyncio.Lock()

    async def responder(self, peticion):
        """La respuesta a un `can_use_tool`: permitir con su entrada, o negar con el motivo."""
        nombre, entrada = peticion.get('tool_name'), peticion.get('input')
        entrada = entrada if isinstance(entrada, dict) else {}
        try:
            if nombre == RED_DEL_SANDBOX:
                # Sin el cerrojo: llega mientras la orden ya aprobada corre.
                permitido = await self._red(entrada)
                return ({'behavior': 'allow', 'updatedInput': entrada} if permitido else
                        {'behavior': 'deny', 'message': 'El proyecto bloquea ese dominio.'})
            if nombre_propio(nombre):
                if not activo(self.rt):
                    raise ValueError('Un subagente no puede lanzar ni manejar otros agentes.')
                # Encargar no pide permiso, como en un modelo nativo: lo pide lo que haga el otro agente.
                return {'behavior': 'allow', 'updatedInput': entrada}
            async with self.turno:
                entrada = await self._decidir(nombre, entrada, peticion)
            return {'behavior': 'allow', 'updatedInput': entrada}
        except (ValueError, OSError, asyncio.TimeoutError) as exc:
            return {'behavior': 'deny', 'message': str(exc) or 'Permiso denegado.'}

    async def _decidir(self, nombre, entrada, peticion):
        if nombre in self.retiradas or not isinstance(nombre, str) or not nombre:
            raise ValueError('Esa herramienta no está disponible aquí.')
        if nombre in CONTROLADAS:
            entrada = await self._hook(nombre, entrada, peticion)
            if self.rt.antes_de_cambiar is not None:
                await self.rt.antes_de_cambiar()
            await (self._orden(entrada) if nombre == ORDEN else self._edicion(nombre, entrada))
            return entrada
        await self._otra(nombre, entrada, peticion)
        return entrada

    async def _hook(self, nombre, entrada, peticion):
        """Los hooks PreToolUse de AlfalfaCode también vigilan a Claude Code. Lo que reescriban pasa
        después por los mismos permisos."""
        if not self.rt._hooks_activos():
            return entrada
        nativo, args = traducir(nombre, entrada, self.raiz)
        antes = await self.rt.hooks.antes(nativo, args, str(peticion.get('tool_use_id') or uuid4().hex))
        if antes.bloquear:
            motivo = (antes.motivo or '')[:2000]
            self.rt.manager.event(self.rt.task, 'system', 'Hooks · PreToolUse bloqueó ' + nativo + ': ' + motivo[:500])
            raise ValueError('Un hook PreToolUse bloqueó esta herramienta: ' + motivo + ' No se ejecutó.')
        return {**entrada, **antes.entrada} if isinstance(antes.entrada, dict) else entrada

    async def _orden(self, entrada):
        from ..contenido_externo import autorizar
        rt, politica = self.rt, self.rt.command_policy
        if not isinstance(entrada.get('command'), str) or not entrada['command'].strip():
            raise ValueError('La orden está vacía.')
        _, args = traducir(ORDEN, entrada, self.raiz)
        argv = args['argv']
        # Una regla «prohibida» lanza aquí, antes que nada y en cualquier modo.
        regla, texto, equipo = politica._rules(argv)
        for escondida in ordenes_escondidas(entrada['command']):
            otra, su_texto, _ = politica._rules(escondida)
            if otra == 'preguntar':
                regla, texto = otra, su_texto
        await autorizar(rt, 'run_command', args)
        modo = modos.modo_de(rt.task)
        fuera = entrada.get('dangerouslyDisableSandbox') is True or modo == modos.OMITIR
        peligrosa = dangerous_command_match(argv)
        peligro = peligrosa if fuera else (peligrosa and dangerous_command_match(argv, dentro_del_sandbox=True))
        if regla == 'permitida' and politica.reglas.cubre_toda(argv):
            peligro = None
        if (modo == modos.TURBO and peligro == FORCED_RM and not fuera and regla != 'preguntar'
                and _borrado_local(argv, self.raiz, self.raiz)):
            peligro = None
        motivos = []
        if fuera and not (regla == 'permitida' and not peligrosa and politica.reglas.fuera_del_sandbox(argv)):
            motivos.append(SALIR)
        if peligro:
            motivos.append(PELIGROSO)
        if regla == 'preguntar':
            motivos.append(REGLA_USUARIO)
        if not motivos and regla != 'permitida' and modos.pide_ordenes(modo):
            from ..permisos.terminal import solo_lectura
            if not solo_lectura(argv, self.raiz):
                motivos.append(modos.MOTIVO_MODO)
        if motivos:
            await politica._ask(rt, argv, args, motivos, uuid4().hex[:16], None, danger=peligro,
                                justification='Claude Code pide ejecutarla fuera de su sandbox.' if fuera else None,
                                rule=texto if regla == 'preguntar' else None, equipo=equipo,
                                reglas=politica.reglas, carpeta=str(self.raiz))
        self.orden = (argv, args['purpose'])

    async def _red(self, entrada):
        host = str(entrada.get('host') or '').strip().lower()
        if not host:
            raise ValueError('Falta el dominio.')
        argv, proposito = self.orden
        return await self.rt.command_policy._dominio(self.rt, argv, {'purpose': proposito}, uuid4().hex[:16], host,
                                                     entrada.get('port') or 443)

    async def _edicion(self, nombre, entrada):
        from ..contenido_externo import autorizar, diff_de_edicion, limpiar, secretos
        from ..permisos import sesion
        from ..permisos.rutas import privado_del_espacio, sensible
        rt = self.rt
        campo = 'notebook_path' if nombre == 'NotebookEdit' else 'file_path'
        if not isinstance(entrada.get(campo), str) or not entrada[campo]:
            raise ValueError('La edición no dice qué archivo cambia.')
        nativo, args = traducir(nombre, entrada, self.raiz)
        await autorizar(rt, nativo, args)
        ruta = args['path']
        temporal = getattr(rt.manager, 'temporal', None)
        dentro = not Path(ruta).is_absolute()
        en_temporal = temporal is not None and Path(ruta).is_relative_to(Path(temporal).resolve())
        delicada = dentro and (sensible(ruta) or any(privado_del_espacio(p) for p in Path(ruta).parts))
        if (dentro or en_temporal) and not delicada and not modos.pide_ediciones(modos.modo_de(rt.task)):
            return
        claves = sesion.claves_de_edicion([ruta]) if dentro and not delicada else []
        if claves and sesion.aprobadas(rt.task, claves):
            rt.manager.event(rt.task, 'system', 'Edición aprobada en esta sesión: ' + ruta[:300])
            return
        diff = diff_de_edicion(rt, nativo, args)
        donde = '' if dentro or en_temporal else ' (fuera del proyecto)'
        respuesta = await rt.approve(limpiar({
            'argv': [nativo, ruta], 'purpose': 'Editar ' + ruta + donde, 'motivo': modos.MOTIVO_EDICION,
            'motivos': [modos.MOTIVO_EDICION], **({'diff': diff} if diff else {}),
            **({'para_sesion': True} if claves else {})}, secretos(rt)))
        if claves and respuesta == sesion.SESION:
            sesion.recordar(rt.task, claves)

    async def _otra(self, nombre, entrada, peticion):
        """Lo demás que la CLI pregunta por sí misma: leer fuera del proyecto, una web, una habilidad…"""
        from ..contenido_externo import limpiar, secretos
        nativo, args = traducir(nombre, entrada, self.raiz)
        detalle = ' '.join(str(peticion.get('description') or '').split())[:200]
        web = nativo in ('read_web', 'web_search')
        motivo = RED if web else modos.MOTIVO_MODO
        await self.rt.approve(limpiar({
            'argv': [nativo, json.dumps(args, ensure_ascii=False)[:4000]],
            'purpose': 'Claude Code quiere usar ' + nombre + (': ' + detalle if detalle else ''),
            'motivo': motivo, 'motivos': [motivo], **({'red': True} if web else {})}, secretos(self.rt)))
