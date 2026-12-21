"""`alfalfa --chat`: respuestas de un modelo sin agente, sin herramientas y sin sesión.

Para las apps que sólo necesitan texto de un modelo (una presentadora que contesta en un directo,
un clasificador de comentarios…) y quieren usar las claves, los proveedores y los topes de gasto
de AlfalfaCode sin arrancar un agente en cada pregunta. No se manda el prompt del agente ni las
herramientas: el modelo recibe sólo el `sistema` y los mensajes de la petición.

Entrada por stdin y salida por stdout, en JSONL: una petición por línea y su respuesta en una
línea, en el mismo orden. Sirve igual para una sola pregunta (`echo '{…}' | alfalfa --chat`) que
para un proceso que se deja abierto y recibe muchas (así no se paga el arranque cada vez).

Petición:

    {"id": "c1", "model": "anthropic/claude-haiku-5-5", "system": "Eres Claudia…",
     "messages": [{"role": "user", "content": "¿Cómo pruebo un webhook?"}],
     "effort": "low", "max_tokens": 300, "user": "a1b2c3"}

- `model`: el de cualquier proveedor de AlfalfaCode, con su prefijo (`anthropic/…`, `openai/…`,
  `gemma4:31b-cloud` para Ollama). Sin él, el de `--model`.
- `messages`: los turnos (`role` user o assistant, `content` texto). En lugar de `messages` vale
  `prompt`, un único mensaje del usuario.
- `effort` (por defecto `low`), `max_tokens` (por defecto 512) y `think` (false para pedir que no
  razone, si el modelo deja; Opus y Haiku 5.5 bajan a `low`).
- `user`: un identificador opaco de la persona que escribió (un hash, nunca su nombre). Sólo se
  manda a Anthropic, como `metadata.user_id`.

Respuesta:

    {"id": "c1", "ok": true, "text": "…", "refusal": false, "refusal_category": null,
     "truncated": false, "model": "anthropic/claude-haiku-5-5", "input_tokens": 812,
     "output_tokens": 64, "cost_usd": 0.0001132, "ms": 930}

Con `"ok": false` llega `error` (texto) y `kind`: `request` (la petición está mal),
`budget` (un tope de gasto lo impide), `provider` (falta configurar el proveedor) o `model`
(el proveedor respondió con un error). Un rechazo de los filtros de seguridad no es un error:
`refusal: true` y `text` vacío, para que la app decida qué hacer.

Los topes son los de siempre (`--budget` para todo lo que pida este proceso, `--monthly-budget`
y sus variables de entorno) y el gasto cuenta en el registro del mes de este Mac.
"""
from __future__ import annotations

import asyncio
import json
import os
import re
import sys
import time

import httpx

from . import proveedores
from .presupuesto import Presupuesto, PresupuestoAgotado

ESFUERZOS = ('low', 'medium', 'high', 'xhigh', 'max')
ESFUERZO_POR_DEFECTO = 'low'
SALIDA_POR_DEFECTO = 512
SALIDA_MAXIMA = 32000
TIEMPO = 120
# Un identificador opaco: letras, cifras, guion y guion bajo (un hash, no un nombre).
_USUARIO = re.compile(r'^[A-Za-z0-9_-]{1,128}$')
_ROLES = ('user', 'assistant')


class PeticionMal(ValueError):
    """La línea no es una petición válida."""


def leer_peticion(linea, modelo_por_defecto=None):
    """La petición validada como un dict con `model`, `messages`, `system`… o PeticionMal."""
    try:
        datos = json.loads(linea)
    except ValueError:
        raise PeticionMal('La línea no es JSON.') from None
    if not isinstance(datos, dict):
        raise PeticionMal('Cada línea es un objeto JSON.')
    modelo = datos.get('model') or modelo_por_defecto
    if not isinstance(modelo, str) or not modelo.strip():
        raise PeticionMal('Falta `model` (o `--model` al arrancar).')
    sistema = datos.get('system')
    if sistema is not None and not isinstance(sistema, str):
        raise PeticionMal('`system` es un texto.')
    if 'messages' in datos and 'prompt' in datos:
        raise PeticionMal('Usa `messages` o `prompt`, no los dos.')
    if 'prompt' in datos:
        if not isinstance(datos['prompt'], str) or not datos['prompt'].strip():
            raise PeticionMal('`prompt` es un texto no vacío.')
        mensajes = [{'role': 'user', 'content': datos['prompt']}]
    else:
        mensajes = datos.get('messages')
        if not isinstance(mensajes, list) or not mensajes:
            raise PeticionMal('Falta `messages` (o `prompt`).')
        for mensaje in mensajes:
            if (not isinstance(mensaje, dict) or mensaje.get('role') not in _ROLES
                    or not isinstance(mensaje.get('content'), str)):
                raise PeticionMal('Cada mensaje lleva `role` (user o assistant) y `content` (texto).')
        if mensajes[-1]['role'] != 'user':
            raise PeticionMal('El último mensaje es del usuario.')
        mensajes = [{'role': m['role'], 'content': m['content']} for m in mensajes]
    esfuerzo = datos.get('effort', ESFUERZO_POR_DEFECTO)
    if esfuerzo not in ESFUERZOS:
        raise PeticionMal('`effort` es uno de: ' + ', '.join(ESFUERZOS) + '.')
    tope = datos.get('max_tokens', SALIDA_POR_DEFECTO)
    if type(tope) is not int or not 1 <= tope <= SALIDA_MAXIMA:
        raise PeticionMal('`max_tokens` es un entero entre 1 y ' + str(SALIDA_MAXIMA) + '.')
    pensar = datos.get('think')
    if pensar is not None and not isinstance(pensar, bool):
        raise PeticionMal('`think` es true o false.')
    usuario = datos.get('user')
    if usuario is not None and (not isinstance(usuario, str) or not _USUARIO.match(usuario)):
        raise PeticionMal('`user` es un identificador opaco: letras, cifras, «-» o «_», hasta 128.')
    ident = datos.get('id')
    if ident is not None and not isinstance(ident, (str, int)):
        raise PeticionMal('`id` es un texto o un número.')
    return {'id': ident, 'model': modelo.strip(), 'system': sistema, 'messages': mensajes,
            'effort': esfuerzo, 'max_tokens': tope, 'think': pensar, 'user': usuario}


def _error(ident, tipo, texto):
    return {'id': ident, 'ok': False, 'kind': tipo, 'error': texto}


def _texto_de_error(respuesta, secretos):
    try:
        datos = respuesta.json()
        texto = datos.get('error') if isinstance(datos, dict) else None
    except ValueError:
        texto = None
    texto = str(texto or ('HTTP ' + str(respuesta.status_code)))
    for secreto in secretos:
        if secreto:
            texto = texto.replace(secreto, '***')
    return texto[:500]


class Charla:
    """Atiende peticiones de `--chat` con los proveedores y los topes de AlfalfaCode."""

    def __init__(self, home, modelo_por_defecto=None, presupuesto=None, presupuesto_mes=None, para_modelo=None):
        self.modelo_por_defecto = modelo_por_defecto
        # La «sesión» de los topes es este proceso: --budget limita todo lo que pida.
        self.task = {'id': 'chat-' + str(os.getpid()), 'coste_usd': 0.0}
        self.avisos = []
        self.presupuesto = Presupuesto(home, self.task, sesion=presupuesto, mes=presupuesto_mes,
                                       aviso=lambda texto, datos: self.avisos.append(texto))
        # Las pruebas lo cambian para no salir a la red.
        self._para_modelo = para_modelo or proveedores.para_modelo

    async def responder(self, peticion):
        """La respuesta (dict) a una petición ya validada por `leer_peticion`."""
        from . import catalogo
        ident = peticion['id']
        try:
            proveedor, nombre = self._para_modelo(peticion['model'])
        except Exception as exc:  # noqa: BLE001 — un proveedor desconocido es un error de la petición
            return _error(ident, 'request', str(exc))
        if not proveedor.configurado():
            return _error(ident, 'provider', proveedor.falta())
        precio = catalogo.con_tramo(proveedor.precio(nombre), proveedor.id, nombre)
        if precio:
            try:
                self.presupuesto.comprobar()
            except PresupuestoAgotado as exc:
                return _error(ident, 'budget', str(exc))
        mensajes = ([{'role': 'system', 'content': peticion['system']}] if peticion['system'] else []) \
            + peticion['messages']
        cuerpo = {'model': nombre, 'messages': mensajes, 'stream': False,
                  'options': {'num_predict': peticion['max_tokens']}}
        if peticion['think'] is not None:
            cuerpo['think'] = peticion['think']
        if peticion['user'] and proveedor.id == 'anthropic':
            cuerpo['alfalfa_usuario'] = peticion['user']
        inicio = time.monotonic()
        try:
            async with proveedor.cliente(httpx.Timeout(TIEMPO, connect=10),
                                         tarea={'effort': peticion['effort']}) as cliente:
                respuesta = await cliente.post('/api/chat', json=cuerpo)
        except ValueError as exc:
            return _error(ident, 'provider', str(exc))
        except httpx.HTTPError as exc:
            return _error(ident, 'model', 'No se pudo hablar con ' + proveedor.nombre + ': '
                          + type(exc).__name__ + '.')
        ms = int((time.monotonic() - inicio) * 1000)
        if respuesta.status_code >= 400:
            return dict(_error(ident, 'model', _texto_de_error(respuesta, proveedor.secretos())),
                        status=respuesta.status_code)
        try:
            datos = respuesta.json()
        except ValueError:
            return _error(ident, 'model', 'Respuesta del modelo que no es JSON.')
        mensaje = datos.get('message') if isinstance(datos.get('message'), dict) else {}
        rechazo = datos.get('alfalfa_rechazo') if isinstance(datos.get('alfalfa_rechazo'), dict) else None
        entrada, salida = datos.get('prompt_eval_count'), datos.get('eval_count')
        coste = None
        if isinstance(entrada, int) and isinstance(salida, int):
            cache = datos.get('alfalfa_cache') if type(datos.get('alfalfa_cache')) is int else 0
            escrita = datos.get('alfalfa_cache_escritura')
            escrita = escrita if type(escrita) is int else 0
            coste = catalogo.coste(precio, entrada, salida, cache, escrita)
        if coste:
            self.task['coste_usd'] += coste
            self.presupuesto.sumar(self.task, coste)
        resultado = {'id': ident, 'ok': True,
                     'text': '' if rechazo is not None else str(mensaje.get('content') or ''),
                     'refusal': rechazo is not None,
                     'refusal_category': rechazo.get('categoria') if rechazo else None,
                     'truncated': datos.get('done_reason') == 'length',
                     'model': proveedores.con_prefijo(proveedor.id, nombre),
                     'input_tokens': entrada if isinstance(entrada, int) else None,
                     'output_tokens': salida if isinstance(salida, int) else None,
                     'cost_usd': round(coste, 8) if coste is not None else None,
                     'ms': ms}
        if self.avisos:
            resultado['warning'] = ' '.join(self.avisos)
            self.avisos.clear()
        return resultado

    async def atender(self, linea):
        """La respuesta a una línea de la entrada, también si está mal."""
        try:
            peticion = leer_peticion(linea, self.modelo_por_defecto)
        except PeticionMal as exc:
            ident = None
            try:
                datos = json.loads(linea)
                ident = datos.get('id') if isinstance(datos, dict) else None
            except ValueError:
                pass
            return _error(ident if isinstance(ident, (str, int)) else None, 'request', str(exc))
        try:
            return await self.responder(peticion)
        except Exception as exc:  # noqa: BLE001 — una petición rota no tumba el proceso
            return _error(peticion['id'], 'model', 'Fallo inesperado: ' + type(exc).__name__ + '.')


async def servir(charla, entrada, salida):
    """Lee JSONL de `entrada` hasta EOF y escribe una respuesta por línea en `salida`."""
    lector = asyncio.get_running_loop()
    while True:
        linea = await lector.run_in_executor(None, entrada.readline)
        if not linea:
            return
        if not linea.strip():
            continue
        respuesta = await charla.atender(linea)
        salida.write(json.dumps(respuesta, ensure_ascii=False) + '\n')
        salida.flush()


def orden(args, home):
    """`alfalfa --chat`: devuelve el código de salida."""
    try:
        charla = Charla(home, args.modelo, args.presupuesto, args.presupuesto_mes)
    except ValueError as exc:
        print('AlfalfaCode · Error: ' + str(exc), file=sys.stderr)
        return 2
    asyncio.run(servir(charla, sys.stdin, sys.stdout))
    return 0
