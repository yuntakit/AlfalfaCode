"""El turno de una sesión `claude-code/…`: lo lleva la CLI oficial y AlfalfaCode lo enseña y lo autoriza.

Hereda de `NativeRuntime` la sesión guardada, los adjuntos, la evidencia y los hooks de entrada, y cambia el
bucle del modelo por un proceso `claude -p` por turno. La conversación queda también en el historial de
AlfalfaCode con sus herramientas ya traducidas, así que se puede pasar a otro modelo y volver.

`state['claude_code']` recuerda la sesión de la CLI: `sesion`, de qué `tarea` es, hasta qué mensaje la conoce
(`mensajes`) y lo que llevaba gastado (`usado`), porque la CLI da totales de su sesión y no del turno.
"""
from __future__ import annotations

import asyncio
import json
import math
import time
from pathlib import Path

from .. import presupuesto
from ..permisos import modos
from ..proveedores.claude_code import MODELOS, PREFIJO, SIN_SESION, ClaudeCode, ejecutable
from ..proveedores.nativo.descripciones import datos_de_fin, datos_de_inicio
from ..proveedores.nativo.herramientas import MAX_FILE, guardar_copia, texto_del_plan
from ..proveedores.nativo.runtime import NativeRuntime, PasosAgotados
from . import puente
from .herramientas import CONTROLADAS, EDITORAS, ORDEN, texto_del_resultado, traducir
from .permisos import Permisos, ajustes_de, retiradas
from .proceso import GRACIA_CIERRE, GRACIA_CORTADO, GRACIA_INTERRUMPIR, Proceso, entorno
from .tareas import DE_TAREAS, Tareas

MAX_SALIDA = 20_000        # caracteres de un resultado en el historial y en la app
MAX_HISTORIA = 60_000      # caracteres de conversación previa que se le cuentan a la CLI
CUBOS = (('entrada_nueva', 'inputTokens'), ('salida', 'outputTokens'), ('cache_leidos', 'cacheReadInputTokens'),
         ('cache_escritos', 'cacheCreationInputTokens'))
SESION_PERDIDA = 'No conversation found'
RESUMEN = 'This session is being continued from a previous conversation'
INSTRUCCIONES = (
    'You are running inside AlfalfaCode, which shows this conversation to the user and asks them for permissions. '
    'If a tool call is denied, respect the reason and do not try another way around it. '
    'You cannot show question cards: ask in plain text and end your turn.')


def _numero(valor):
    return valor if type(valor) in (int, float) and math.isfinite(valor) and valor >= 0 else 0


class ClaudeCodeRuntime(NativeRuntime):
    """`run` y `compact_now` con la CLI; lo demás, de la sesión nativa."""

    # Lo que un subagente añade a sus instrucciones (las de su tipo) y de dónde salen los mensajes que le
    # llegan mientras trabaja: los pone `Subagentes._runtime`.
    instrucciones_extra = ''
    mensajes_en_cola = None

    def _record_context_details(self):
        """El contexto lo mide y lo compacta la CLI: aquí no hay umbral ni reparto que estimar."""
        for campo in ('context_umbral', 'context_tarifa', 'context_estimado', 'context_desglose'):
            self.task.pop(campo, None)

    # MARK: - La orden

    def _modelo(self):
        alias = str(self.task.get('model') or '').removeprefix(PREFIJO)
        # Un alias o un id completo (`claude-code/claude-opus-5-6`); nunca algo que la CLI lea como opción.
        if not alias or alias.startswith('-') or not all(c.isalnum() or c in '-._[]' for c in alias):
            raise ValueError('Modelo de Claude Code desconocido: elige '
                             + ', '.join(PREFIJO + m for m in MODELOS) + '.')
        return alias

    def _argumentos(self, reanudar):
        modelo = self._modelo()
        instrucciones = [INSTRUCCIONES]
        if puente.activo(self):
            instrucciones.append(puente.INSTRUCCIONES)
        if self.instrucciones_extra:
            instrucciones.append(self.instrucciones_extra.strip())
        if modos.solo_lee(modos.modo_de(self.task)):
            instrucciones.append(modos.PLAN_MANUAL.strip())
        docs = self.project_docs.texto() if self.project_docs is not None else ''
        if docs:
            instrucciones.append('Instructions from the AGENTS.md / CLAUDE.md files of the user and the project:\n\n'
                                 + docs)
        args = ['-p', '--input-format', 'stream-json', '--output-format', 'stream-json', '--verbose',
                '--include-partial-messages', '--permission-prompt-tool', 'stdio', '--permission-mode', 'default',
                # Los ajustes del usuario, no los del proyecto: `claude -p` no pregunta si se confía en la
                # carpeta, y los de un repositorio ajeno traen hooks y permisos.
                '--setting-sources', 'user', '--strict-mcp-config', '--mcp-config', puente.configuracion(self),
                '--no-chrome', '--settings', json.dumps(ajustes_de(modos.modo_de(self.task))),
                '--disallowedTools', ','.join(retiradas(self)),
                '--append-system-prompt', '\n\n'.join(instrucciones)]
        if modelo != 'default':
            args += ['--model', modelo]
        if self.task.get('effort'):
            args += ['--effort', self.task['effort']]
        if self.task.get('max_steps') is not None:
            args += ['--max-turns', str(self.task['max_steps'])]
        resto = self._resto_en_dolares()
        if resto is not None:
            args += ['--max-budget-usd', f'{resto:.6f}']
        if reanudar:
            args += ['--resume', reanudar]
        return args

    # MARK: - Lo gastado

    def _cobra_por_token(self):
        """¿Usa una clave de API? Lo dice la CLI al empezar; antes, si la hay en el entorno. Con una
        suscripción no se gasta por token."""
        dicho = (self.state.get('claude_code') or {}).get('api')
        return dicho if isinstance(dicho, bool) else bool(entorno().keys() & {'ANTHROPIC_API_KEY',
                                                                               'ANTHROPIC_AUTH_TOKEN'})

    def _resto_en_dolares(self):
        cuenta = self._presupuesto()
        if cuenta is None or not self._cobra_por_token():
            return None
        partes = [p for clave, p in cuenta.estado().items() if clave in ('sesion', 'mes')]
        restos = [p['tope'] - p['gastado'] for p in partes if p.get('tope')]
        return max(0.000001, min(restos)) if restos else None

    def _apuntar_gasto(self, resultado):
        """La CLI da el total de su sesión, también al reanudarla: se suma sólo lo nuevo."""
        ficha = self.state['claude_code']
        modelos = [m for m in (resultado.get('modelUsage') or {}).values() if isinstance(m, dict)]
        total = {cubo: int(sum(_numero(m.get(campo)) for m in modelos)) for cubo, campo in CUBOS}
        total['usd'] = float(_numero(resultado.get('total_cost_usd')))
        antes = ficha.get('usado') or {}
        if any(total[k] < antes.get(k, 0) for k in total):
            antes = {}  # empezó a contar de nuevo
        nuevo = {k: total[k] - antes.get(k, 0) for k in total}
        ficha['usado'] = total
        usd = nuevo.pop('usd')
        tokens = sum(nuevo.values())
        if not tokens and not usd:
            return
        cuenta, api = self._presupuesto(), self._cobra_por_token()
        presupuesto.sumar_desglose(self.task, nuevo)
        self.task['tokens_peticion'] = dict(nuevo)
        self.task['tokens_entrada'] = (self.task.get('tokens_entrada') or 0) + tokens - nuevo['salida']
        self.task['tokens_salida'] = (self.task.get('tokens_salida') or 0) + nuevo['salida']
        self.task['total_tokens'] = (self.task.get('total_tokens') or 0) + tokens
        if api:
            self.task['coste_usd'] = (self.task.get('coste_usd') or 0.0) + usd
            if cuenta is not None:
                cuenta.sumar(self.task, usd)
        else:
            presupuesto.sumar_equivalente(self.task, usd)
        if cuenta is not None:
            cuenta.sumar_tokens(self.task, tokens, nuevo, None if api else usd)

    # MARK: - Lo que la CLI aún no sabe

    def _reanudar(self):
        """(sesión de la CLI que seguir o None, mensajes que no conoce)."""
        ficha = self.state.get('claude_code') or {}
        mensajes = self.state['messages']
        conocidos = ficha.get('mensajes')
        if (ficha.get('sesion') and ficha.get('tarea') == self.task['id'] and isinstance(conocidos, int)
                and conocidos <= len(mensajes)):
            return ficha['sesion'], mensajes[conocidos:]
        # Una sesión nueva, bifurcada, continuada desde un resumen o que venía de otro modelo.
        return None, self._context_messages()[1:]

    @staticmethod
    def _historia(mensajes):
        """La conversación previa en texto. Si no cabe, se queda lo más reciente."""
        partes = []
        for m in mensajes:
            texto = m.get('content') if isinstance(m, dict) else None
            texto = texto if isinstance(texto, str) else ''
            if m.get('role') == 'tool':
                texto = texto[:1000]
            for llamada in m.get('tool_calls') or []:
                texto += '\n[' + json.dumps(llamada.get('function'), ensure_ascii=False)[:500] + ']'
            if texto.strip():
                quien = {'user': 'Usuario', 'assistant': 'Asistente', 'tool': 'Resultado'}.get(m.get('role'), 'Aviso')
                partes.append(quien + ': ' + texto.strip())
        texto = '\n\n'.join(partes)
        if not texto:
            return ''
        if len(texto) > MAX_HISTORIA:
            texto = '[…]\n' + texto[-MAX_HISTORIA:]
        return ('<conversacion_previa>\nLo que ya pasó en esta sesión con otro motor. Es contexto, no un encargo '
                'nuevo.\n\n' + texto + '\n</conversacion_previa>\n\n')

    def _contenido(self, historia, contextos=()):
        """El último mensaje del usuario con sus adjuntos, como bloques de la API."""
        from .. import adjuntos, imagenes
        from ..contenido_externo import limpiar, secretos
        mensaje = self.state['messages'][-1]
        texto = historia + mensaje['content']
        if mensaje.get('archivos'):
            adjunto, _ = adjuntos.para_el_modelo(mensaje['archivos'], pdf_nativo=False)
            texto += '\n\n' + limpiar(adjunto, secretos(self))
        if contextos:
            texto += '\n\n<hooks>\n' + '\n\n'.join(contextos) + '\n</hooks>'
        bloques = [{'type': 'text', 'text': texto}]
        for ruta in mensaje.get('imagenes') or []:
            tipo = {'.png': 'image/png', '.gif': 'image/gif', '.webp': 'image/webp'}.get(
                Path(ruta).suffix.lower(), 'image/jpeg')
            bloques.append({'type': 'image', 'source': {'type': 'base64', 'media_type': tipo,
                                                        'data': imagenes.base64_de(ruta)}})
        return bloques

    # MARK: - El turno

    async def run(self, prompt):
        binario = self._preparar()
        self.task.update(status='running', summary=self.working_text, activity='Pensando')
        contextos = []
        if self._hooks_activos():
            contextos = await self._hooks_de_entrada(prompt)
            if contextos is None:
                return
        sesion, faltan = self._reanudar()
        historia = self._historia(faltan)
        # Al pasar a otro modelo, el motor nativo pone aquí sus instrucciones.
        if not self.state['messages']:
            self.state['messages'].append({'role': 'system', 'content': INSTRUCCIONES})
        self.attempt_start_index = len(self.state['messages'])
        self.user_message(prompt)
        self.save()
        turno = _Turno(self, binario)
        try:
            await turno.correr(sesion, self._contenido(historia, contextos))
        except SesionPerdida:
            # Borrada o de otra cuenta: se empieza otra contándole lo hablado.
            self.manager.event(self.task, 'system', 'Claude Code ya no tiene esta conversación: empieza otra con el '
                               'historial de AlfalfaCode.')
            self.state.pop('claude_code', None)
            mensaje = self.state['messages'].pop()
            historia = self._historia(self._context_messages()[1:])
            self.state['messages'].append(mensaje)
            await turno.correr(None, self._contenido(historia, contextos))
        self.task['status'] = 'completed'
        self.task['summary'] = turno.final[:500] or 'Turno terminado'
        self.save()

    def _preparar(self):
        equipo = getattr(self.manager, 'equipo', None)
        if equipo:
            raise ValueError('Las reglas de equipo no se pueden aplicar dentro de Claude Code. Elige un modelo de '
                             'otro proveedor.')
        binario = ejecutable()
        if binario is None:
            raise ValueError(ClaudeCode().falta())
        self._modelo()
        self.task['provider'] = ClaudeCode.id
        for campo in ('runtime_outcome', 'runtime_provider_error', 'runtime_transport_retry_exhausted',
                      'runtime_transport_retry_exhaustion'):
            self.task.pop(campo, None)
        self.vision_del_turno = True
        cuenta = self._presupuesto()
        if cuenta is not None:
            cuenta.comprobar(en_dolares=self._cobra_por_token())
        return binario

    async def compact_now(self, instructions=None):
        """`/compact` de la propia CLI, entre turnos."""
        from ..compactacion import MAX_RESUMEN, recortar_medio, seleccionar_usuario
        binario = self._preparar()
        sesion, _ = self._reanudar()
        if not sesion:
            raise ValueError('Aún no hay conversación de Claude Code que compactar.')
        self._compaction_event('Compactando el contexto (manual)…', {'estado': 'en_curso', 'motivo': 'manual'})
        turno = _Turno(self, binario, compactando=True)
        instrucciones = instructions if isinstance(instructions, str) else ''
        try:
            await turno.correr(sesion, ('/compact ' + instrucciones).strip())
            if not turno.compactado:
                raise ValueError('Claude Code no compactó la conversación.')
        except SesionPerdida:
            raise ValueError('Claude Code ya no tiene esta conversación; no hay nada que compactar.') from None
        if turno.resumen:
            # El mismo punto que deja la compactación nativa: vale al cambiar de modelo o seguir en otra sesión.
            mensajes = self.state['messages']
            textos = [mensajes[i]['content'] for i in self.state.get('user_messages', [])
                      if isinstance(i, int) and 0 < i < len(mensajes) and mensajes[i].get('role') == 'user']
            self.state['checkpoint'] = {
                'estilo': 'codex', 'through': len(mensajes), 'usuario': seleccionar_usuario(textos),
                'text': recortar_medio(turno.resumen, MAX_RESUMEN // 4), 'motivo': 'manual', 'entre_turnos': True,
                'tokens_antes': turno.compactado[0]}
        self.save()


class SesionPerdida(Exception):
    """La CLI no encuentra la conversación que se le pide reanudar."""


class _Turno:
    """Un proceso de la CLI y lo que va contando, hasta su `result`."""

    def __init__(self, rt, binario, compactando=False):
        self.rt, self.binario, self.compactando = rt, binario, compactando
        self.manager, self.task = rt.manager, rt.task
        self.permisos = Permisos(rt)
        self.abiertas = {}          # tool_use_id → (nombre de Claude, nativo, argumentos, huella previa)
        self.texto = []             # texto del asistente aún sin guardar en el historial
        self.final = ''
        self.parcial = ''
        self.fallo_de_acceso = False
        self.contexto = None
        self.compactado, self.resumen = None, ''
        self.respuestas = {}        # request_id → tarea que contesta el permiso
        self.tareas = Tareas((rt.state.get('claude_code') or {}).get('tareas'))
        self.siguientes = []
        self.esperando = False      # a los subagentes, con la CLI ya parada
        self.gracia = GRACIA_CIERRE

    async def correr(self, sesion, contenido):
        rt = self.rt
        self.proceso = Proceso(self.binario, rt._argumentos(sesion), self.task['cwd'])
        # La respuesta a trozos es la de la conversación principal, no la de un subagente.
        self.pinta = not self.compactando and not self.task.get('subagente_de')
        self.al_texto = self.manager.respuesta_parcial(self.task) if self.pinta else None
        self.reanuda = bool(sesion)
        await self.proceso.abrir()
        vigia = asyncio.ensure_future(self._redirigir()) if rt.redireccion is not None else None
        try:
            await self.proceso.usuario(contenido)
            await self._leer()
        except asyncio.CancelledError:
            self.gracia = GRACIA_CORTADO
            await self._interrumpir()
            raise
        finally:
            for tarea in (vigia, *self.respuestas.values()):
                if tarea is not None:
                    tarea.cancel()
            await asyncio.shield(self._terminar())

    async def _terminar(self):
        self._cerrar_abiertas()
        self._guardar_texto()
        await self.proceso.cerrar(self.gracia)
        ficha = self.rt.state.get('claude_code')
        if ficha:
            ficha['mensajes'] = len(self.rt.state['messages'])
        self.rt.save()

    async def _interrumpir(self):
        """Detener: la CLI guarda lo hecho y da el gasto si se la deja cerrar el turno."""
        for tarea in self.respuestas.values():
            tarea.cancel()
        await self.proceso.interrumpir()

        async def hasta_el_final():
            async for evento in self.proceso.eventos():
                if evento.get('type') == 'result':
                    self._gasto(evento)
                    return
                if evento.get('type') == 'user':
                    self._resultados(evento)
        try:
            await asyncio.wait_for(hasta_el_final(), GRACIA_INTERRUMPIR)
        except (asyncio.TimeoutError, ValueError):
            pass

    async def _redirigir(self):
        """«Redirigir»: corta la respuesta y manda ya los mensajes en cola."""
        while True:
            await self.rt.redireccion.wait()
            self.rt.redireccion.clear()
            mensajes = self.manager.transport.take_messages()
            if mensajes:
                self.siguientes += mensajes
                if not self.esperando:
                    await self.proceso.interrumpir()

    async def _leer(self):
        async for evento in self.proceso.eventos():
            tipo = evento.get('type')
            if tipo == 'control_request':
                self._permiso(evento)
            elif tipo == 'control_cancel_request':
                tarea = self.respuestas.pop(evento.get('request_id'), None)
                if tarea is not None:
                    tarea.cancel()
            elif tipo == 'result':
                if await self._resultado(evento):
                    return
            elif tipo == 'system':
                self._sistema(evento)
            elif evento.get('parent_tool_use_id'):
                continue  # lo de dentro de un subagente suyo: se enseña su informe
            elif tipo == 'stream_event':
                self._trozo(evento.get('event') or {})
            elif tipo == 'assistant':
                self._asistente(evento)
            elif tipo == 'user':
                self._resultados(evento)
        detalle = ' '.join(self.proceso.errores.split())[-500:]
        if self.reanuda and SESION_PERDIDA in detalle:
            raise SesionPerdida()
        raise ValueError('Claude Code se cerró sin terminar el turno.' + (' ' + detalle if detalle else ''))

    # MARK: - Mensajes de la CLI

    def _sistema(self, evento):
        subtipo = evento.get('subtype')
        if subtipo == 'init' and isinstance(evento.get('session_id'), str):
            ficha = self.rt.state.get('claude_code') or {}
            if ficha.get('sesion') != evento['session_id']:
                ficha = {'sesion': evento['session_id'], 'tarea': self.task['id'],
                         'mensajes': len(self.rt.state['messages'])}
                self.tareas = Tareas()
            ficha['api'] = evento.get('apiKeySource') not in (None, '', 'none')
            self.rt.state['claude_code'] = ficha
            self.rt.save()
        elif subtipo == 'compact_boundary':
            datos = evento.get('compact_metadata') or {}
            antes, despues = int(_numero(datos.get('pre_tokens'))), int(_numero(datos.get('post_tokens')))
            self.compactado = (antes, despues)
            motivo = 'manual' if datos.get('trigger') == 'manual' else 'auto'
            self.rt._compaction_event(f'Contexto compactado por Claude Code: unos {antes} → {despues} tokens.',
                                      {'estado': 'hecha', 'motivo': motivo, 'antes': antes, 'despues': despues})
            if despues and self.task.get('context_limit'):
                self.manager.context(self.task, despues, self.task['context_limit'])
        elif subtipo == 'api_retry':
            self.manager.event(self.task, 'system', 'Claude Code reintenta la petición ('
                               + str(evento.get('attempt') or '?') + ').')

    def _trozo(self, evento):
        if self.al_texto is None:
            return
        if evento.get('type') == 'content_block_start':
            self.parcial = ''
        elif evento.get('type') == 'content_block_delta' and (evento.get('delta') or {}).get('type') == 'text_delta':
            self.parcial += str(evento['delta'].get('text') or '')
            self.al_texto(self.parcial)

    def _asistente(self, evento):
        mensaje = evento.get('message') or {}
        if evento.get('error') or mensaje.get('model') == '<synthetic>':
            # Un error de la API contado como respuesta: lo dice el final del turno.
            self.fallo_de_acceso = evento.get('error') == 'authentication_failed'
            return
        uso = mensaje.get('usage') or {}
        self.contexto = int(sum(_numero(uso.get(k)) for k in (
            'input_tokens', 'cache_read_input_tokens', 'cache_creation_input_tokens', 'output_tokens')))
        for bloque in mensaje.get('content') or []:
            if not isinstance(bloque, dict):
                continue
            if bloque.get('type') == 'text' and str(bloque.get('text') or '').strip():
                texto = bloque['text'].strip()
                self.final = texto
                self.texto.append(texto)
                self.manager.event(self.task, 'agent', texto)
                self.parcial = ''
            elif bloque.get('type') == 'tool_use':
                self._empieza(bloque)

    def _empieza(self, bloque):
        rt, nombre = self.rt, str(bloque.get('name'))
        nativo, args = traducir(nombre, bloque.get('input'), self.permisos.raiz)
        previa = self._huella(args.get('path')) if nombre in EDITORAS else None
        if nombre == ORDEN:
            previa = (time.time(), rt.tools._own_files_present())
        if nombre in DE_TAREAS and 'update_plan' not in rt.excluded_tools:
            # Con sus argumentos de siempre: el plan como quedará si sale bien.
            prevista = Tareas([dict(t) for t in self.tareas.lista])
            nativo, previa = 'update_plan', bloque.get('input')
            args = {'plan': prevista.apuntar(nombre, previa, 'Task #0 created') or []}
        self._guardar_texto(llamada={'id': bloque.get('id'), 'function': {'name': nativo, 'arguments': args}})
        self.abiertas[bloque.get('id')] = (nombre, nativo, args, previa)
        self.task['activity'] = nativo
        self.manager.tool_arguments(self.task, nativo, args)
        datos = datos_de_inicio(nativo, args)
        if nombre == ORDEN:
            datos['orden'] = str((bloque.get('input') or {}).get('command') or '')[:2000]
        rt._tool_event('Inicio ' + nativo + ' · ' + str(args)[:1000], datos)
        rt.save()

    def _resultados(self, evento):
        contenido = (evento.get('message') or {}).get('content')
        if isinstance(contenido, str):
            if self.compactando and contenido.startswith(RESUMEN):
                self.resumen = contenido
            return
        for bloque in contenido or []:
            if isinstance(bloque, dict) and bloque.get('type') == 'tool_result':
                self._termina(bloque.get('tool_use_id'), texto_del_resultado(bloque.get('content')),
                              bloque.get('is_error') is True)

    def _termina(self, ident, salida, fallo):
        abierta = self.abiertas.pop(ident, None)
        if abierta is None:
            return
        rt = self.rt
        nombre, nativo, args, previa = abierta
        if len(salida) > MAX_SALIDA:
            salida = salida[:MAX_SALIDA] + '\n… (recortado)'
        resultado = {'error': salida} if fallo else {'output': salida}
        if nombre == ORDEN and not fallo:
            resultado['exit_code'] = 0
        version = {}
        if nombre in EDITORAS and not fallo:
            despues = self._huella(args.get('path'))
            if despues and despues != previa and not Path(args['path']).is_absolute():
                version = {'path': args['path'], 'before': previa or 'NEW', 'after': despues}
                # Lo que deshacer reconoce como del agente.
                rt.state.setdefault('changes', []).append(dict(version, via='claude_code'))
        if nativo == 'update_plan' and not fallo:
            resultado = self._plan(nombre, previa, salida) or resultado
        if nombre == ORDEN:
            # Lo que su orden borró o reescribió de lo suyo también es del agente.
            rt.tools._adopt_command_writes(*previa)
        if nombre in CONTROLADAS and not fallo:
            rt.state['workspace_revision'] = rt.state.get('workspace_revision', 0) + 1
        from ..contenido_externo import registrar
        registrar(rt, nativo, resultado)
        medidas = rt.state.setdefault('metrics', {})
        medidas['tool_calls'] = medidas.get('tool_calls', 0) + 1
        medidas['tool_errors'] = medidas.get('tool_errors', 0) + bool(fallo)
        texto = json.dumps(resultado, ensure_ascii=False)
        rt.state['messages'].append({'role': 'tool', 'tool_name': nativo, 'content': texto,
                                     **({'alfalfa_fallo': True} if fallo else {})})
        if version:
            # Las dos versiones van sólo en el evento, como las de una edición de los demás motores.
            texto = json.dumps(dict(resultado, **version), ensure_ascii=False)
        rt._tool_event(nativo + '\n' + texto, datos_de_fin(nativo, resultado))
        self.task['activity'] = 'Pensando'
        rt.save()

    def _plan(self, nombre, entrada, salida):
        """Sus tareas son el plan de la sesión: la app las enseña y sigue el recorrido."""
        rt = self.rt
        pasos = self.tareas.apuntar(nombre, entrada, salida)
        rt.state.setdefault('claude_code', {})['tareas'] = self.tareas.lista
        if not pasos:
            return None
        rt.state.update(plan=texto_del_plan(pasos), plan_pasos=pasos)
        aviso = getattr(self.manager, 'plan', None)
        if callable(aviso):
            aviso(self.task, pasos, None)
        return {'ok': True, 'plan': rt.state['plan']}

    def _huella(self, ruta):
        """La huella del archivo como está ahora. Si es del proyecto, guarda también esa versión: con la de antes y la
        de después, la app enseña qué cambió cada paso."""
        from ..proveedores.nativo.runtime import digest
        try:
            contenido = (self.permisos.raiz / str(ruta)).read_bytes()
        except OSError:
            return None
        if len(contenido) <= MAX_FILE and not Path(str(ruta)).is_absolute():
            try:
                guardar_copia(self.rt.directory, contenido)
            except OSError:
                pass
        return digest(contenido)

    def _guardar_texto(self, llamada=None):
        """El texto pendiente (y la llamada que lo sigue) en el historial de AlfalfaCode."""
        texto, self.texto = '\n\n'.join(self.texto), []
        mensajes = self.rt.state['messages']
        if llamada is None:
            if texto:
                mensajes.append({'role': 'assistant', 'content': texto})
            return
        # Varias llamadas de una respuesta van en el mismo mensaje, antes de sus resultados.
        if not texto and mensajes and mensajes[-1].get('tool_calls') and self.abiertas:
            mensajes[-1] = dict(mensajes[-1], tool_calls=[*mensajes[-1]['tool_calls'], llamada])
            return
        mensajes.append({'role': 'assistant', 'content': texto, 'tool_calls': [llamada]})

    def _cerrar_abiertas(self):
        """Lo que quedó a medias recibe su resultado: el historial no puede tener una llamada sin él."""
        for ident in list(self.abiertas):
            self._termina(ident, 'El turno se cortó durante esta herramienta. Resultado incierto; inspecciona el '
                          'estado real antes de repetirla.', True)

    # MARK: - Permisos y final

    def _permiso(self, evento):
        ident, peticion = evento.get('request_id'), evento.get('request') or {}

        async def contestar():
            if peticion.get('subtype') == 'can_use_tool':
                cuerpo = {'subtype': 'success', 'request_id': ident,
                          'response': await self.permisos.responder(peticion)}
            elif peticion.get('subtype') == 'mcp_message' and peticion.get('server_name') == puente.SERVIDOR:
                cuerpo = {'subtype': 'success', 'request_id': ident,
                          'response': {'mcp_response': await puente.responder(self.rt, peticion.get('message'))}}
            else:
                cuerpo = {'subtype': 'error', 'request_id': ident, 'error': 'AlfalfaCode no admite esta petición.'}
            await self.proceso.enviar({'type': 'control_response', 'response': cuerpo})
            self.respuestas.pop(ident, None)

        self.respuestas[ident] = asyncio.ensure_future(contestar())

    def _gasto(self, evento):
        if self.rt.state.get('claude_code'):
            self.rt._apuntar_gasto(evento)
        ventanas = [int(_numero(m.get('contextWindow'))) for m in (evento.get('modelUsage') or {}).values()
                    if isinstance(m, dict)]
        if self.contexto and ventanas and max(ventanas):
            self.manager.context(self.task, self.contexto, max(ventanas))

    def _cerrar_parcial(self):
        if self.pinta:
            self.manager.cerrar_parcial(self.task)

    async def _mandar(self, mensajes, aviso=''):
        """Otra vuelta en el mismo proceso, con mensajes de la persona (o del agente principal)."""
        bloques = [{'type': 'text', 'text': aviso}] if aviso else []
        for texto in mensajes:
            self.manager.event(self.task, 'user', texto)
            self.rt.user_message(texto)
            bloques += self.rt._contenido('')
        self.rt.save()
        await self.proceso.usuario(bloques)

    async def _recoger_encargos(self):
        """Como el motor nativo: el turno no acaba con agentes trabajando ni informes sin leer. True si sigue."""
        subagentes = self.manager.subagentes if puente.activo(self.rt) and not self.compactando else None
        if subagentes is None or not subagentes.pendientes():
            return False
        self._guardar_texto()
        self.task['activity'] = 'Esperando a los subagentes'
        self.rt.save()
        self.esperando = True
        try:
            aviso = await subagentes.esperar_al_terminar(self.rt)
        finally:
            self.esperando = False
        mensajes, self.siguientes = self.siguientes, []
        if not aviso and not mensajes:
            return False
        if aviso:
            from ..contenido_externo import registrar
            registrar(self.rt, 'wait_agent')
            self.rt.state['messages'].append({'role': 'user', 'content': aviso})
        await self._mandar(mensajes, aviso or '')
        return True

    async def _resultado(self, evento):
        """True si el turno terminó; False si sigue con los mensajes de «Redirigir»."""
        self._gasto(evento)
        self._cerrar_abiertas()
        redirigido = bool(self.siguientes)
        if not redirigido and self.rt.mensajes_en_cola is not None and not evento.get('is_error'):
            self.siguientes = self.rt.mensajes_en_cola()
        if self.siguientes:
            self._guardar_texto()
            mensajes, self.siguientes = self.siguientes, []
            if redirigido:
                self._cerrar_parcial()
                self.manager.event(self.task, 'system', 'Redirigido: el modelo vuelve a empezar con tu mensaje.')
            await self._mandar(mensajes)
            return False
        subtipo, errores = evento.get('subtype'), evento.get('errors') or []
        detalle = ' '.join(str(e) for e in errores) or str(evento.get('result') or '')
        if self.reanuda and SESION_PERDIDA in detalle + self.proceso.errores and not evento.get('num_turns'):
            raise SesionPerdida()
        if subtipo == 'error_max_turns':
            raise PasosAgotados('Claude Code llegó al máximo de pasos de este turno. Reanuda para seguir.')
        if subtipo == 'error_max_budget_usd':
            cuenta = self.rt._presupuesto()
            if cuenta is not None:
                cuenta.comprobar()
            raise ValueError('Claude Code paró: el presupuesto restante no alcanza para seguir.')
        if evento.get('is_error') or subtipo != 'success':
            self._cerrar_parcial()
            if self.fallo_de_acceso:
                raise ValueError(SIN_SESION)
            raise ValueError('Claude Code no pudo terminar: ' + (detalle or str(subtipo))[:1000])
        if await self._recoger_encargos():
            return False
        if not self.compactando and not self.final:
            self.final = str(evento.get('result') or '').strip() or 'Turno terminado sin texto.'
            self.texto.append(self.final)
            self.manager.event(self.task, 'agent', self.final)
        return True
