"""La primera vez: con qué puede trabajar ya la persona, y los modelos «Gratis ahora» para empezar sin pegar claves.

Sin proveedor quiere decir: ninguna clave ni código en el Llavero o en las variables
estándar, ningún proveedor por defecto elegido en `proveedores.json` y ningún Ollama
instalado ni respondiendo en este Mac. Entonces, en vez de un error de conexión con Ollama, la
terminal y la app ofrecen lo que ya hay en el equipo (Claude Code), el plan de ChatGPT y los modelos
gratis del catálogo con su aviso de datos.
OpenRouter se conecta con un clic (OAuth en el navegador, `proveedores/conectar.py`);
los demás proveedores gratis dicen dónde se saca su clave.

Puede haber proveedor y aun así no poder empezar: Ollama está instalado pero cerrado, o el modelo por
defecto es de su nube y nadie inició sesión. Eso lo dice `modelo`, que entonces es None.

    sin_proveedor() -> bool
    modelo_para_empezar() -> el modelo de una sesión nueva si se puede usar ya, o None si hay que elegir uno
    opciones() -> [{id, nombre, estado, modelo}] con lo que ya está listo primero
    ofertas() -> {'sin_proveedor', 'modelo', 'opciones', 'aviso',
                  'proveedores': [{id, nombre, conectar, donde, modelos, recomendado}]}
    recomendado(proveedor) -> id del modelo gratis que se elige al conectar, o None
"""
from __future__ import annotations

import os
from pathlib import Path
from urllib.parse import urlparse

# Los gratis que se eligen al conectar, en orden, si el catálogo los sigue dando gratis.
# Nemotron 3.5 Super VL se probó con herramientas en AlfalfaCode (ventana de 1M, ve imágenes).
PREFERIDOS = {
    'openrouter': ('nvidia/nemotron-3.5-super-vl:free', 'nvidia/nemotron-3-ultra-550b-a55b:free',
                   'nvidia/nemotron-3.5-lightning:free'),
    'nvidia': ('nvidia/nemotron-3.5-super-vl-120b-a12b', 'nvidia/nemotron-3-ultra-550b-a55b'),
}
# Enrutadores y modelos sin nombre público: no se eligen solos.
_NO_ELEGIR = ('openrouter/', 'stealth/')
ESPERA_OLLAMA = 1.5
# Lo que Ollama contesta cuando un modelo no se puede usar: sin permiso, no existe o se retiró.
_NO_SE_PUEDE = (401, 403, 404, 410)
# Los estados de una opción, en el orden en que se ofrecen.
LISTO, CERRADO, SIN_SESION, CONECTAR = ESTADOS = ('listo', 'cerrado', 'sin_sesion', 'conectar')
# Cuántos proveedores gratis enseña la bienvenida de la terminal (hay decenas).
EN_LA_TERMINAL = 4


def _algo_guardado():
    from . import ajustes
    from .proveedores import compatibles_guardados, configuracion
    from .proveedores.chatgpt import ChatGPT
    from .proveedores.compatible import CONOCIDOS
    if 'por_defecto' in configuracion.leer():
        return True
    lecturas = [ajustes.ollama_clave, ajustes.openai_clave, ajustes.anthropic_clave, ajustes.alfalfa_codigo,
                ChatGPT().configurado]
    lecturas += [(lambda i=i: ajustes.clave_compatible(i)) for i in CONOCIDOS]
    for leer in lecturas:
        try:
            if leer():
                return True
        except Exception:
            continue
    try:
        return bool(compatibles_guardados())
    except Exception:
        return False


def ollama_responde(get=None):
    """¿Hay un Ollama en este Mac (o en la URL que el usuario puso)? Un usuario que fijó una URL
    remota ya eligió Ollama, responda o no."""
    from . import ajustes
    from .proveedores.ollama import LOCALES
    url = ajustes.ollama_url()
    if (urlparse(url).hostname or '') not in LOCALES:
        return True
    if get is None:
        import httpx
        get = httpx.get
    try:
        return get(url.rstrip('/') + '/api/version', timeout=ESPERA_OLLAMA, trust_env=False).status_code < 500
    except Exception:
        return False


def ollama_instalado():
    """Ollama en este Mac aunque ahora no esté abierto: entonces el error de siempre (ábrelo)
    ayuda más que la bienvenida."""
    import shutil
    return bool(shutil.which('ollama')) or any(
        p.exists() for p in (Path('/Applications/Ollama.app'), Path.home() / 'Applications' / 'Ollama.app'))


def sin_proveedor(get=None):
    # Para revisar la bienvenida en un Mac que ya tiene claves: ALFALFA_FORZAR_PRIMERA_VEZ=1.
    if os.environ.get('ALFALFA_FORZAR_PRIMERA_VEZ') == '1':
        return True
    # De lo barato a lo caro: el archivo, Ollama instalado o respondiendo, y el Llavero al final
    # (cada clave es una llamada a `security`).
    from .proveedores import configuracion
    if 'por_defecto' in configuracion.leer() or ollama_instalado() or ollama_responde(get):
        return False
    return not _algo_guardado()


def _pregunta_a_ollama(ollama, ruta, datos):
    """El código con que contesta Ollama, o None si no se pudo saber."""
    import httpx
    try:
        return httpx.post(ollama.url() + ruta, json=datos, headers=ollama.cabeceras(), timeout=ESPERA_OLLAMA,
                          trust_env=False).status_code
    except Exception:
        return None


def _usa_su_nube(ollama):
    """¿Puede usar los modelos de Ollama Cloud? El de este equipo los tiene en su lista aunque nadie haya
    iniciado sesión, y entonces fallan al primer mensaje."""
    return ollama.alcance() != 'local' or _pregunta_a_ollama(ollama, '/api/me', {}) not in (401, 403)


def _ollama_puede(modelo):
    """¿Se puede usar ya ese modelo de Ollama? False sólo si Ollama está cerrado o lo dice él. Una red lenta o
    caída no es motivo para pedir otro."""
    from .proveedores.ollama import Ollama
    if not ollama_responde():
        return False
    ollama = Ollama()
    if _pregunta_a_ollama(ollama, '/api/show', {'model': modelo}) in _NO_SE_PUEDE:
        return False
    return not modelo.endswith('cloud') or _usa_su_nube(ollama)


def modelo_para_empezar():
    """El modelo de una sesión nueva sin `--model` si se puede usar ya; None si antes hay que elegir uno."""
    if os.environ.get('ALFALFA_FORZAR_PRIMERA_VEZ') == '1':
        return None
    from .proveedores import separar
    from .terminal import SinProveedorPorDefecto, modelo_por_defecto
    try:
        modelo = modelo_por_defecto()
    except SinProveedorPorDefecto:
        return None
    ident, nombre = separar(modelo)
    # Los demás ya comprobaron su clave o su programa: si fallan, lo explica su proveedor.
    return modelo if ident != 'ollama' or _ollama_puede(nombre) else None


def _de_ollama(ollama):
    """(estado, modelo) de Ollama, o None si en este equipo no hay nada que ofrecer de él."""
    from .terminal import MODELO_POR_DEFECTO
    if not ollama_responde():
        return (CERRADO, None) if ollama_instalado() else None
    nube = _usa_su_nube(ollama)
    sirven = [fila['name'] for fila in ollama.modelos()
              if 'tools' in (fila.get('capabilities') or ('tools',)) and 'embed' not in fila['nombre'].lower()
              and (nube or not fila['nombre'].endswith('cloud'))]
    if not sirven:
        return None if nube else (SIN_SESION, None)
    return LISTO, MODELO_POR_DEFECTO if MODELO_POR_DEFECTO in sirven else sirven[0]


def _de_claude_code(claude):
    if not claude.configurado():
        return None
    return (SIN_SESION, None) if claude.con_sesion() is False else (LISTO, claude.id + '/' + claude.modelo_por_defecto)


def _de_chatgpt(chatgpt):
    from .proveedores import configuracion, llavero
    try:
        conectado = chatgpt.configurado()
    except Exception:
        conectado = False  # lo guardado no se puede leer: se conecta otra vez
    if not conectado:
        return (CONECTAR, None) if llavero.disponible() else None
    modelo = configuracion.de(chatgpt.id).get('modelo') or chatgpt.recomendado()
    return (LISTO, chatgpt.id + '/' + modelo) if modelo else None


def _con_su_clave(proveedor):
    from .proveedores import configuracion
    if not proveedor.configurado():
        return None
    modelo = configuracion.de(proveedor.id).get('modelo') or getattr(proveedor, 'modelo_por_defecto', None)
    return (LISTO, proveedor.id + '/' + modelo) if modelo else None


def opciones():
    """Con qué puede trabajar esta persona sin buscar una clave: lo que ya está listo y, después, lo que sólo pide
    un paso (abrir Ollama, iniciar sesión en Claude Code o en Ollama, conectar su plan de ChatGPT).

    `modelo` es con el que se empieza, o None hasta dar ese paso. Un modelo gratis nunca sale aquí por su cuenta:
    puede usar los datos para entrenar, y eso lo enseñan las ofertas."""
    from . import proveedores
    propias = {'ollama': _de_ollama, 'claude-code': _de_claude_code, 'chatgpt': _de_chatgpt}
    filas = []
    for proveedor in proveedores.disponibles():
        try:
            hallado = propias.get(proveedor.id, _con_su_clave)(proveedor)
        except Exception:
            continue
        if hallado:
            filas.append({'id': proveedor.id, 'nombre': proveedor.nombre, 'estado': hallado[0], 'modelo': hallado[1]})
    # Ollama, el último de los listos: su modelo local puede quedarse corto para programar.
    return sorted(filas, key=lambda f: (ESTADOS.index(f['estado']), f['id'] == 'ollama'))


def _elegible(ficha):
    return not ficha['id'].startswith(_NO_ELEGIR)


def recomendado(proveedor, gratis=None):
    """El modelo gratis que se elige al conectar `proveedor` (sin prefijo), o None."""
    from . import catalogo
    if gratis is None:
        gratis = [f for d, f in catalogo.gratis_ahora() if d['id'] == proveedor]
    por_id = {f['id']: f for f in gratis}
    for ident in PREFERIDOS.get(proveedor, ()):
        if ident in por_id:
            return ident
    candidatos = [f for f in gratis if _elegible(f)]
    if not candidatos:
        return None
    mejor = max(candidatos, key=lambda f: (bool(f.get('herramientas')), f.get('ventana') or 0, f.get('fecha') or ''))
    return mejor['id']


def ofertas(get=None):
    """Lo que se enseña la primera vez: con qué puede empezar ya la persona y los gratis por proveedor,
    OpenRouter primero."""
    from . import catalogo
    from .proveedores.compatible import Compatible
    from .proveedores.conectar import CONECTABLES
    por_proveedor = {}
    for datos, ficha in catalogo.gratis_ahora(red=True):
        por_proveedor.setdefault(datos['id'], (datos, []))[1].append(ficha)
    filas = []
    for ident, (datos, fichas) in por_proveedor.items():
        try:
            compatible = Compatible(ident)
            donde = compatible.donde()
            variable = compatible.variable()
        except Exception:
            donde, variable = datos.get('doc'), None
        elegido = recomendado(ident, fichas)
        filas.append({
            'id': ident, 'nombre': datos['nombre'], 'conectar': ident in CONECTABLES,
            'donde': donde, 'variable': variable,
            'recomendado': ident + '/' + elegido if elegido else None,
            'modelos': [{'name': ident + '/' + f['id'], 'nombre': f.get('nombre') or f['id'],
                         'ventana': f.get('ventana'), 'vision': f.get('vision')} for f in fichas],
        })
    filas.sort(key=lambda f: (not f['conectar'], -len(f['modelos']), f['nombre'].lower()))
    modelo = modelo_para_empezar()
    return {'sin_proveedor': sin_proveedor(get), 'modelo': modelo, 'opciones': [] if modelo else opciones(),
            'aviso': catalogo.AVISO_GRATIS, 'proveedores': filas}


def _paso(opcion):
    """Una opción en la terminal: qué hay que escribir para empezar con ella."""
    ident, estado = opcion['id'], opcion['estado']
    if estado == LISTO:
        return f'  {opcion["nombre"]}: alfalfa --default-provider {ident}'
    if estado == CONECTAR:
        return f'  {opcion["nombre"]}: alfalfa --connect {ident}  (se abre el navegador)'
    if ident == 'claude-code':
        return '  Claude Code, sin sesión iniciada: claude auth login'
    return '  Ollama, ' + ('cerrado: ábrelo' if estado == CERRADO else 'sin sesión iniciada: ollama signin')


def texto(datos):
    """La bienvenida de la terminal."""
    lineas = ['AlfalfaCode · ' + ('No hay ningún proveedor configurado todavía.' if datos['sin_proveedor']
                                  else 'Falta elegir con qué modelo trabajar.'), '']
    if datos['opciones']:
        lineas += ['Con tu cuenta o lo que ya tienes:', *map(_paso, datos['opciones']), '']
    if datos['proveedores']:
        lineas.append('Gratis ahora (' + datos['aviso'].lower().replace('gratis: ', '') + '):')
        for fila in datos['proveedores'][:EN_LA_TERMINAL]:
            # El recomendado primero: es con el que se empieza.
            modelos = sorted(fila['modelos'], key=lambda m: m['name'] != fila.get('recomendado'))
            nombres = ', '.join(m['nombre'] for m in modelos[:3])
            mas = f' y {len(modelos) - 3} más' if len(modelos) > 3 else ''
            lineas.append(f'  {fila["nombre"]}: {nombres}{mas}.')
            if fila['conectar']:
                lineas.append(f'    Sin pegar claves: alfalfa --connect {fila["id"]}  '
                              '(se abre el navegador; la cuenta es gratis)')
            else:
                lineas.append(f'    Con su clave gratis{" de " + fila["donde"] if fila["donde"] else ""}: '
                              f'alfalfa --save-key {fila["id"]}')
        resto = len(datos['proveedores']) - EN_LA_TERMINAL
        if resto > 0:
            lineas.append(f'  Y {resto} proveedores más con modelos gratis: alfalfa --catalog')
        lineas.append('')
    lineas += ['Otras formas:',
               '  Ollama en este Mac (modelos locales): https://ollama.com/download',
               '  Tu clave de OpenAI o de Claude: alfalfa --save-key openai (o anthropic)',
               '  Un código de cortesía del servicio Alfalfa: alfalfa --activate-code']
    return '\n'.join(lineas)
