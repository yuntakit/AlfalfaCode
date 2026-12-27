"""Generación de imágenes, con permiso antes de cada una si la persona no dice otra cosa, y sin reintentos."""
from __future__ import annotations

import asyncio
import base64
import json
import os
import re
import struct
import tempfile
from decimal import Decimal
from pathlib import Path

import httpx

from ... import ajustes, contenido_externo
from ...permisos import modos, sesion
from .. import ORDEN_ESFUERZOS, configuracion
from . import imagenes_codex

URL = 'https://api.openai.com/v1/images/generations'
TARIFAS = 'https://developers.openai.com/api/docs/pricing#image-generation'
MOTIVO = 'generar_imagen'
MAX_PROMPT = 4000
MAX_RESPUESTA = 32 * 1024 * 1024
MAX_FALLO = 64 * 1024
CALIDADES = ('low', 'medium', 'high')
TAMANOS = ('1024x1024', '1024x1536', '1536x1024')
# Los tokens que OpenAI estima para una imagen de cada calidad, cuadrada y de los otros dos tamaños:
# https://developers.openai.com/api/docs/guides/image-generation#calculating-costs
_GPT_IMAGE_2_6 = {'low': (824, 664), 'medium': (1449, 1132), 'high': (1756, 1372)}
_GPT_IMAGE_2_5 = {'low': (196, 158), 'medium': (439, 343), 'high': (1756, 1372)}
# Los modelos de la API que conoce AlfalfaCode, el de por defecto el primero. La persona puede poner otro cualquiera,
# porque OpenAI los retira con pocos meses de aviso: https://developers.openai.com/api/docs/deprecations
MODELOS = {
    'gpt-image-2.6-flare': _GPT_IMAGE_2_6, 'gpt-image-2.6-sunburst': _GPT_IMAGE_2_6,
    'gpt-image-2.5-flare': _GPT_IMAGE_2_5, 'gpt-image-2.5-sunburst': _GPT_IMAGE_2_5,
}
MODELO = next(iter(MODELOS))
# USD por token, los mismos en todos: 30 por millón los de la imagen y 5 los del texto de entrada.
USD_IMAGEN, USD_TEXTO = Decimal('0.00003'), Decimal('0.000005')


PROVEEDORES = ('codex', 'openai', 'none')
SERVICIOS = {'codex': 'ChatGPT mediante Codex', 'openai': 'la API de OpenAI'}
PREFERENCIA = 'proveedor_imagen'
MODELO_CODEX = 'modelo_codex_imagen'
ESFUERZO_CODEX = 'esfuerzo_codex_imagen'
ESFUERZOS_CODEX = (*ORDEN_ESFUERZOS, 'ultra')
MODELOS_CODEX = 'modelos_codex_imagen'
CODEX_POR_DEFECTO = 'codex_por_defecto'
MODELO_OPENAI = 'modelo_openai_imagen'
# Cuándo se pide permiso. Sólo lo cambia la persona, en Ajustes o con `--image-approval`: es un ajuste de su hogar,
# un proyecto no puede traerlo.
APROBACION = 'aprobacion_imagen'
SIEMPRE, NUNCA = 'siempre', 'nunca'
APROBACIONES = (SIEMPRE, NUNCA)
ID_MODELO = re.compile(r'[A-Za-z0-9][A-Za-z0-9._-]{0,119}')


def ajustes_codex(datos):
    modelo, esfuerzo = datos.get(MODELO_CODEX), datos.get(ESFUERZO_CODEX)
    return {
        MODELO_CODEX: modelo if isinstance(modelo, str) and ID_MODELO.fullmatch(modelo) else None,
        ESFUERZO_CODEX: esfuerzo if esfuerzo in ESFUERZOS_CODEX else None,
    }


def modelos_codex():
    """Los modelos de Codex con sus esfuerzos, y lo que usa si no se elige nada. {} si no se pudo leer."""
    binario = imagenes_codex.ejecutable()
    leido = asyncio.run(imagenes_codex.catalogo(binario)) if binario else None
    if leido is None:
        return {}
    filas, puesto = leido

    def esfuerzos(fila):
        opciones = fila.get('supportedReasoningEfforts')
        opciones = opciones if isinstance(opciones, list) else []
        ofrece = [o.get('reasoningEffort') for o in opciones if isinstance(o, dict)]
        return [e for e in ESFUERZOS_CODEX if e in ofrece]

    modelos, de_fabrica = [], {}
    for fila in filas if isinstance(filas, list) else ():
        if not isinstance(fila, dict) or fila.get('hidden'):
            continue
        modelo, nombre = fila.get('model'), fila.get('displayName')
        if not isinstance(modelo, str) or not ID_MODELO.fullmatch(modelo):
            continue
        modelos.append({'modelo': modelo, 'nombre': nombre if isinstance(nombre, str) and nombre else modelo,
                        'esfuerzos': esfuerzos(fila)})
        if fila.get('isDefault'):
            de_fabrica = {'modelo': modelo, 'esfuerzo': fila.get('defaultReasoningEffort')}
    if not modelos:
        return {}
    por_defecto = {'modelo': puesto.get('model') or de_fabrica.get('modelo'),
                   'esfuerzo': puesto.get('model_reasoning_effort')}
    if por_defecto['esfuerzo'] is None and por_defecto['modelo'] == de_fabrica.get('modelo'):
        por_defecto['esfuerzo'] = de_fabrica.get('esfuerzo')
    return {MODELOS_CODEX: modelos,
            CODEX_POR_DEFECTO: {k: v for k, v in por_defecto.items() if isinstance(v, str) and v}}


def modelo_openai(datos):
    """El modelo que la persona puso para la API, o None si no hay o no se entiende: se usa `MODELO`."""
    modelo = datos.get(MODELO_OPENAI)
    return modelo if isinstance(modelo, str) and ID_MODELO.fullmatch(modelo) else None


def tokens_estimados(modelo, size, quality):
    """Los tokens que tendrá la imagen según OpenAI, o None si AlfalfaCode no conoce ese modelo."""
    por_calidad = MODELOS.get(re.sub(r'-\d{4}-\d{2}-\d{2}$', '', modelo))  # Una versión con fecha gasta lo mismo.
    if por_calidad is None:
        return None
    cuadrada, alargada = por_calidad[quality]
    return cuadrada if size == '1024x1024' else alargada


def aprobacion(datos):
    """Lo elegido, o preguntar siempre: también si el ajuste guardado no se entiende."""
    return NUNCA if datos.get(APROBACION) == NUNCA else SIEMPRE


def configurar(preferencia=None, *, codex=None, openai=None, permiso=None):
    cambia = any(valor is not None for valor in (preferencia, codex, openai, permiso))
    datos = configuracion.leer(para_cambiar=cambia)
    if preferencia is not None:
        if preferencia not in PROVEEDORES:
            raise ValueError('Proveedor de imágenes desconocido.')
        datos[PREFERENCIA] = preferencia
    if codex is not None:
        modelo, esfuerzo = (None if valor == '-' else valor for valor in codex)
        if modelo is not None and not ID_MODELO.fullmatch(modelo):
            raise ValueError('Indica un identificador de modelo de Codex válido o «-» para heredar.')
        if esfuerzo is not None and esfuerzo not in ESFUERZOS_CODEX:
            raise ValueError('Esfuerzo de Codex desconocido.')
        for campo, valor in ((MODELO_CODEX, modelo), (ESFUERZO_CODEX, esfuerzo)):
            if valor is None:
                datos.pop(campo, None)
            else:
                datos[campo] = valor
    if openai == '-':
        datos.pop(MODELO_OPENAI, None)
    elif openai is not None:
        if not ID_MODELO.fullmatch(openai):
            raise ValueError('Indica un identificador de modelo de imágenes de OpenAI válido o «-» para el de por '
                             'defecto.')
        datos[MODELO_OPENAI] = openai
    if permiso is not None:
        if permiso not in APROBACIONES:
            raise ValueError('Permiso de imágenes desconocido: usa siempre o nunca.')
        if permiso == SIEMPRE:
            datos.pop(APROBACION, None)
        else:
            datos[APROBACION] = permiso
    if cambia:
        configuracion.escribir(datos)
    elegido = datos.get(PREFERENCIA)
    if elegido not in PROVEEDORES:
        elegido = None
    proveedor = 'none'
    if elegido in (None, 'codex') and imagenes_codex.conectado():
        proveedor = 'codex'
    elif elegido == 'openai' and ajustes.openai_clave():
        proveedor = 'openai'
    modelo = modelo_openai(datos)
    return {'preferencia': elegido, 'proveedor': proveedor,
            **{campo: valor for campo, valor in ajustes_codex(datos).items() if valor is not None},
            **({MODELO_OPENAI: modelo} if modelo else {}),
            **({APROBACION: NUNCA} if aprobacion(datos) == NUNCA else {})}


def restringida(runtime):
    return (runtime.task.get('review') or runtime.task.get('subagente_de')
            or modos.solo_lee(modos.modo_de(runtime.task))
            or (getattr(runtime.manager, 'read_only', False)
                and not getattr(runtime.manager, 'prototype_images', False))
            # El costo de imágenes aún no está integrado en el presupuesto de equipo.
            or bool(getattr(runtime.manager, 'equipo', None)))


def _clave(proveedor):
    """Lo que se aprueba «en esta sesión»: por servicio, porque uno gasta el plan de ChatGPT y otro se cobra."""
    return json.dumps(['imagen', proveedor], separators=(',', ':'))


def sin_preguntar(runtime, proveedor):
    """Por qué esta imagen no necesita un sí, o None si hay que pedirlo.

    Quitar la pregunta en Ajustes deja las imágenes como cualquier otra acción de la sesión: el modo Manual
    sigue preguntando antes de cada cambio y, tras leer contenido externo, el encargo podría no ser de la
    persona. «Omitir permisos» quita también eso."""
    modo = modos.modo_de(runtime.task)
    if modo != modos.OMITIR and contenido_externo.contaminada(runtime):
        return None
    if sesion.aprobadas(runtime.task, [_clave(proveedor)]):
        return 'la permitiste en esta sesión'
    if aprobacion(configuracion.leer()) == NUNCA and not modos.pide_ediciones(modo):
        return 'así lo elegiste en Ajustes'
    return None


async def pedir_permiso(runtime, permiso, proveedor):
    contaminada = bool(contenido_externo.contaminada(runtime))
    if contaminada:
        permiso['justificacion'] = ('El agente leyó contenido externo. Aprueba sólo si el prompt corresponde '
                                    'a lo que pediste.')
    else:
        permiso['para_sesion'] = True
    try:
        respuesta = await asyncio.wait_for(runtime.approve(permiso), 600)
    except TimeoutError as exc:
        raise ValueError('El permiso venció. No se envió ninguna solicitud.') from exc
    if respuesta is False:
        raise ValueError('Generación rechazada. No se envió ninguna solicitud.')
    if respuesta == sesion.SESION and not contaminada:
        clave = _clave(proveedor)
        sesion.recordar(runtime.task, [clave])
        sesion.anotar(sesion.tarea_visible(runtime), 'orden', 'Generar imágenes con ' + SERVICIOS[proveedor],
                      huella=sesion.huella(clave))
        ensenar = getattr(runtime.manager, 'permisos_del_encargo', None)
        if callable(ensenar) and getattr(runtime.manager, 'transport', None) is not None:
            ensenar()


def destino(tools, path):
    if Path(path).is_absolute() or Path(path).suffix.lower() != '.png':
        raise ValueError('Indica una ruta relativa al proyecto con extensión .png.')
    archivo = tools.path(path, escritura=True)
    if archivo.exists() or not archivo.parent.is_dir():
        raise ValueError('El destino debe ser nuevo y su carpeta debe existir.')
    return archivo


def guardar_png(archivo, datos):
    # El enlace publica el PNG completo y falla si alguien creó el destino mientras tanto.
    with tempfile.NamedTemporaryFile(prefix='.alfalfa-', dir=archivo.parent) as temporal:
        temporal.write(datos)
        temporal.flush()
        os.link(temporal.name, archivo)


async def _falla_el_modelo(respuesta):
    """¿Lo que rechaza OpenAI es el modelo? La dirección es fija, así que un 404 sólo puede ser suyo.

    Su texto no se enseña: puede nombrar la organización o el proyecto de la clave."""
    if respuesta.status_code == 404:
        return True
    cuerpo = bytearray()
    try:
        async for bloque in respuesta.aiter_bytes():
            cuerpo.extend(bloque)
            if len(cuerpo) > MAX_FALLO:
                return False
        fallo = json.loads(cuerpo)['error']
        # Un 403 por el modelo pero sin ese código es la verificación de la organización: tiene su mensaje.
        return fallo.get('code') == 'model_not_found' or (respuesta.status_code == 400
                                                          and fallo.get('param') == 'model')
    except (httpx.HTTPError, ValueError, KeyError, TypeError, AttributeError):
        return False


async def solicitar(clave, payload):
    headers = {'Authorization': ' '.join(('Bearer', clave))}
    timeout = httpx.Timeout(230, connect=10)
    try:
        async with asyncio.timeout(240), httpx.AsyncClient(trust_env=False, timeout=timeout) as client:
            async with client.stream('POST', URL, json=payload, headers=headers) as r:
                if r.status_code != 200:
                    if await _falla_el_modelo(r):
                        otro = next(m for m in MODELOS if m != payload['model'])
                        raise ValueError(
                            f'OpenAI HTTP {r.status_code}: el modelo de imágenes «{payload["model"]}» no existe, está '
                            f'retirado o tu clave no puede usarlo. Elige otro, como {otro}, en Ajustes ▸ Proveedores ▸ '
                            'Generación de imágenes en la app o con `alfalfa --openai-image-model` en la terminal. '
                            'No se generó la imagen ni se reintentó.')
                    mensaje = {
                        400: 'solicitud no admitida o moderada', 401: 'clave inválida',
                        403: 'revisa permisos o verificación de la organización',
                        429: 'límite de uso o cuota',
                    }.get(r.status_code, 'solicitud no completada; el cargo no se pudo confirmar')
                    raise ValueError(f'OpenAI HTTP {r.status_code}: {mensaje}. No se reintentó.')
                cuerpo = bytearray()
                async for bloque in r.aiter_bytes(chunk_size=65536):
                    if len(cuerpo) + len(bloque) > MAX_RESPUESTA:
                        raise ValueError('La respuesta supera el tamaño permitido; OpenAI pudo cobrar la generación.')
                    cuerpo.extend(bloque)
                return json.loads(cuerpo)
    except (TimeoutError, httpx.HTTPError) as exc:
        raise ValueError('No se pudo confirmar la generación. OpenAI pudo cobrarla; no se reintentó.') from exc
    except (json.JSONDecodeError, UnicodeError) as exc:
        raise ValueError('Respuesta de OpenAI inválida. OpenAI pudo cobrar la generación.') from exc


def datos_png(respuesta):
    try:
        datos = base64.b64decode(respuesta['data'][0]['b64_json'], validate=True)
        return datos, dimensiones_png(datos)
    except (KeyError, IndexError, TypeError, ValueError, struct.error) as exc:
        raise ValueError('OpenAI no devolvió un PNG válido; pudo cobrar la generación.') from exc


def dimensiones_png(datos):
    if len(datos) < 33 or not datos.startswith(b'\x89PNG\r\n\x1a\n\0\0\0\rIHDR'):
        raise ValueError('El servicio no devolvió un PNG válido.')
    width, height = struct.unpack('>II', datos[16:24])
    if not width or not height:
        raise ValueError('El PNG devuelto tiene dimensiones inválidas.')
    return width, height


def consumo(respuesta, estimados):
    """Los tokens que dice OpenAI y su coste estimado. Si no dice los de la imagen valen los `estimados` antes de
    pedirla; con None, el modelo no es de los conocidos y no se inventa su precio."""
    uso = respuesta.get('usage')
    if not isinstance(uso, dict):
        uso = {}

    def tokens(total, parte):
        detalles = uso.get(total + '_details')
        valor = detalles.get(parte) if isinstance(detalles, dict) else None
        if valor is None:
            valor = uso.get(total)  # Sólo entra texto y sólo sale la imagen.
        return valor if type(valor) is int and valor >= 0 else None

    totales = {k: uso[k] for k in ('input_tokens', 'output_tokens', 'total_tokens')
               if type(uso.get(k)) is int and uso[k] >= 0}
    entrada = salida = None
    if estimados is not None:
        imagen, texto = tokens('output_tokens', 'image_tokens'), tokens('input_tokens', 'text_tokens')
        salida = (estimados if imagen is None else imagen) * USD_IMAGEN
        entrada = texto * USD_TEXTO if texto is not None else None
    return totales, {'currency': 'USD', 'estimated_output': str(salida) if salida is not None else None,
                     'estimated_text_input': str(entrada) if entrada is not None else None,
                     'estimated_total': str(salida + entrada) if entrada is not None else None,
                     'pricing_url': TARIFAS}


async def generar(tools, args):
    runtime = tools.runtime
    if restringida(runtime):
        raise ValueError('Generación de imágenes deshabilitada en esta sesión.')
    prompt = args['prompt'].strip()
    if not 1 <= len(prompt) <= MAX_PROMPT:
        raise ValueError(f'El prompt debe tener entre 1 y {MAX_PROMPT} caracteres.')
    archivo = destino(tools, args['path'])
    ruta = archivo.relative_to(tools.root).as_posix()
    size, quality = args.get('size', '1024x1024'), args.get('quality', 'medium')
    proveedor = runtime.image_provider
    if proveedor not in ('codex', 'openai'):
        raise ValueError('No tienes una herramienta para generar imágenes desde un prompt.')
    con_codex = proveedor == 'codex'
    valores = set(contenido_externo.secretos(runtime))
    if con_codex:
        codex = imagenes_codex.ejecutable()
        if codex is None:
            raise ValueError('Instala Codex CLI o la app de ChatGPT e inicia sesión en Codex con ChatGPT.')
        modelo = 'codex'
        opciones_codex = ajustes_codex(configuracion.leer())
        modelo_codex, esfuerzo_codex = opciones_codex[MODELO_CODEX], opciones_codex[ESFUERZO_CODEX]
        proposito = 'Enviar este prompt a Codex y generar un PNG usando tu plan de ChatGPT.'
        if modelo_codex is not None or esfuerzo_codex is not None:
            proposito += (f' Modelo de Codex: {modelo_codex or "predeterminado"}.'
                          f' Esfuerzo: {esfuerzo_codex or "predeterminado"}.')
    else:
        modelo = modelo_openai(configuracion.leer()) or MODELO
        estimados = tokens_estimados(modelo, size, quality)
        clave = ajustes.openai_clave()
        if not clave:
            raise ValueError('Configura la clave de OpenAI en Ajustes o mediante OPENAI_API_KEY; no la pegues '
                             'en el chat.')
        valores.add(clave)
        proposito = f'Enviar este prompt a OpenAI y generar un PNG con {modelo}. '
        if estimados is None:
            proposito += f'AlfalfaCode no sabe cuánto gasta este modelo: mira su tarifa en {TARIFAS}.'
        else:
            proposito += (f'Salida: USD {estimados * USD_IMAGEN:.3f} estimados ({estimados} tokens a USD 30 por '
                          'millón) + tokens de texto de entrada (USD 5 por millón). No es el cargo final.')
    if prompt != contenido_externo.limpiar(prompt, valores) or ruta != contenido_externo.limpiar(ruta, valores):
        raise ValueError('El prompt o la ruta contienen datos sensibles. No se envió el encargo.')
    permiso = {'argv': ['generate_image', ruta, modelo, size, quality, prompt],
               'purpose': proposito, 'motivo': MOTIVO, 'motivos': [MOTIVO]}
    porque = sin_preguntar(runtime, proveedor)
    if porque is None:
        await pedir_permiso(runtime, permiso, proveedor)
    else:
        # Sin tarjeta, pero siempre a la vista: qué se envía, a quién y lo que cuesta.
        runtime.manager.event(runtime.task, 'system',
                              'Imagen sin preguntar, ' + porque + ': ' + ruta + '. ' + proposito)
    destino(tools, ruta)
    if con_codex:
        datos = await imagenes_codex.generar(codex, prompt, size, quality, model=modelo_codex, effort=esfuerzo_codex)
        width, height = dimensiones_png(datos)
        detalle = {'provider': 'codex', 'requested_size': size, 'requested_quality': quality}
    else:
        respuesta = await solicitar(clave, {'model': modelo, 'prompt': prompt, 'size': size, 'quality': quality,
                                           'n': 1, 'output_format': 'png'})
        datos, (width, height) = datos_png(respuesta)
        uso, estimacion = consumo(respuesta, estimados)
        detalle = {'quality': quality, 'usage': uso, 'estimated_cost': estimacion}
    try:
        guardar_png(destino(tools, ruta), datos)
    except (OSError, ValueError) as exc:
        raise ValueError('El servicio generó la imagen, pero no se pudo guardar sin sobrescribir el destino. '
                         'La generación pudo tener costo; no se reintentó.') from exc
    from .herramientas import digest
    sha = digest(datos)
    runtime.state.setdefault('changes', []).append({'path': ruta, 'before': 'NEW', 'after': sha, 'via': MOTIVO})
    runtime.save()
    return {'path': ruta, 'model': modelo, 'format': 'png', 'width': width, 'height': height,
            'bytes': len(datos), 'sha256': sha, **detalle}
