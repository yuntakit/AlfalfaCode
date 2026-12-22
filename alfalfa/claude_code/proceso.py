"""El proceso `claude -p` de un turno: mensajes JSON por línea en los dos sentidos.

Los mensajes de salida son los documentados de `--output-format stream-json`. Las preguntas de permiso
(`control_request` / `control_response`) son las del SDK oficial de Agentes, que Anthropic no documenta para
otros programas: por eso lo desconocido se rechaza y, si el formato cambiara, la CLI niega en vez de conceder.
"""
from __future__ import annotations

import asyncio
import json
import os
import signal
from uuid import uuid4

from ..permisos.rutas import entorno_de_agente

# Una línea lleva a veces una imagen leída o un archivo entero.
MAX_LINEA = 64 * 1024 * 1024
MAX_ERRORES = 4000
# Al detener, las dos juntas caben en los 3 s que tiene la app para cerrar (stdio.GRACIA_CIERRE).
GRACIA_INTERRUMPIR = 2.0
GRACIA_CORTADO = 0.5
GRACIA_CIERRE = 5.0
# Las de una sesión de Claude Code que hubiera lanzado AlfalfaCode: la nueva no es hija suya.
_DE_OTRA_SESION = ('CLAUDECODE', 'CLAUDE_CODE_ENTRYPOINT', 'CLAUDE_CODE_SESSION_ID', 'CLAUDE_CODE_CHILD_SESSION')


def entorno():
    """El del usuario sin sus otros secretos. La autenticación es la de Claude Code; la clave de Anthropic
    guardada en AlfalfaCode no se le pasa."""
    env = entorno_de_agente('claude')
    for nombre in _DE_OTRA_SESION:
        env.pop(nombre, None)
    # Los conectores de claude.ai harían cosas fuera del Mac sin los permisos MCP de AlfalfaCode.
    env['ENABLE_CLAUDEAI_MCP_SERVERS'] = 'false'
    return env


class Proceso:
    def __init__(self, ejecutable, argumentos, cwd):
        self.orden = [str(ejecutable), *argumentos]
        self.cwd, self.proc, self.errores = str(cwd), None, ''
        self._lector = None

    async def abrir(self):
        try:
            self.proc = await asyncio.create_subprocess_exec(
                *self.orden, cwd=self.cwd, env=entorno(), start_new_session=True, limit=MAX_LINEA,
                stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE)
        except OSError as exc:
            raise ValueError('No se pudo iniciar Claude Code: ' + str(exc)) from None
        self._lector = asyncio.ensure_future(self._leer_errores())
        return self

    async def _leer_errores(self):
        while trozo := await self.proc.stderr.read(8192):
            self.errores = (self.errores + trozo.decode('utf-8', 'replace'))[-MAX_ERRORES:]

    async def enviar(self, mensaje):
        try:
            self.proc.stdin.write(json.dumps(mensaje, ensure_ascii=False).encode() + b'\n')
            await self.proc.stdin.drain()
        except (BrokenPipeError, ConnectionResetError):
            pass  # Ya salió: lo cuenta el final de su salida.

    async def usuario(self, contenido):
        await self.enviar({'type': 'user', 'message': {'role': 'user', 'content': contenido},
                           'parent_tool_use_id': None, 'session_id': ''})

    async def interrumpir(self):
        await self.enviar({'type': 'control_request', 'request_id': uuid4().hex, 'request': {'subtype': 'interrupt'}})

    async def eventos(self):
        while True:
            try:
                linea = await self.proc.stdout.readline()
            except ValueError:
                raise ValueError('Claude Code mandó un mensaje demasiado grande.') from None
            if not linea:
                return
            try:
                evento = json.loads(linea)
            except ValueError:
                continue
            if isinstance(evento, dict):
                yield evento

    async def cerrar(self, gracia=GRACIA_CIERRE):
        """Cierra la entrada, espera un poco y termina el grupo entero: nada suyo sigue tras el turno."""
        if self.proc is None:
            return
        self.proc.stdin.close()

        async def vaciar():
            while await self.proc.stdout.read(65536):
                pass
            await self.proc.wait()
        try:
            await asyncio.wait_for(vaciar(), gracia)
        except (asyncio.TimeoutError, ValueError):
            pass
        finally:
            try:
                os.killpg(self.proc.pid, signal.SIGKILL)
            except (ProcessLookupError, PermissionError):
                pass
            await self.proc.wait()
            self._lector.cancel()
            await asyncio.gather(self._lector, return_exceptions=True)
