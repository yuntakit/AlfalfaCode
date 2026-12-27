"""Las órdenes de terminal para configurar proveedores.

    alfalfa --providers [--json]            estado, sin secretos
    alfalfa --save-key openai            lee la clave por la entrada estándar
    alfalfa --save-key anthropic         (la de Claude)
    alfalfa --save-key openrouter        (o cualquier compatible con OpenAI del catálogo)
    alfalfa --delete-key openai
    alfalfa --catalog [--json]               estado del catálogo de models.dev y los gratis ahora
    alfalfa --first-run [--json]            con qué se puede empezar ya y los gratis ahora
    alfalfa --connect openrouter [--json]    conecta OpenRouter en el navegador (OAuth), sin pegar la clave
    alfalfa --connect chatgpt               conecta el plan de ChatGPT para inferencia
    alfalfa --disconnect chatgpt            desconecta el plan de ChatGPT
    alfalfa --default-provider openai
    alfalfa --openai-image-model MODELO     con qué modelo genera imágenes la API de OpenAI («-»: el de por defecto)
    alfalfa --image-approval nunca          genera imágenes sin pedir permiso («siempre» vuelve a pedirlo)
    alfalfa --set-url alfalfa https://…     (o «-» para quitarla)
    alfalfa --activate-code                  lee el código CUY-…@servicio por la entrada y lo ata a este equipo
    alfalfa --quota [--json]                  % usado este mes del servicio Alfalfa
    alfalfa --web-search [MODO] [--json]        buscador web: auto, ollama, searxng o apagado
    alfalfa --set-searxng URL               SearXNG del modo searxng («-» vuelve a la de CuySearch Manager)
    alfalfa --install-web-search               instala la librería cuysearch si falta (tras un `git pull`)
    alfalfa --report [--json]               manda un reporte de error; lee por la entrada una línea
                                              JSON {texto, contacto?, registro?, diagnostico?} o, en la
                                              terminal, pregunta qué pasó
"""
from __future__ import annotations

import getpass
import json
import os
import sys

from . import PREFIJOS, configuracion, disponibles, llavero
from .compatible import es_compatible
from .conectar import ErrorAlConectar
from .ollama import validar_url

# Qué proveedor guarda qué en el Llavero; cada uno su cuenta.
CON_CLAVE = ('ollama', 'openai', 'anthropic')
VARIABLES = {'ollama': 'OLLAMA_API_KEY', 'openai': 'OPENAI_API_KEY', 'anthropic': 'ANTHROPIC_API_KEY'}
CON_URL = ('ollama', 'alfalfa')


def estado():
    filas = []
    for proveedor in disponibles():
        try:
            filas.append(proveedor.estado())
        except Exception as exc:
            filas.append({'id': proveedor.id, 'nombre': proveedor.nombre, 'configurado': False,
                          'error': type(exc).__name__})
    return {'por_defecto': configuracion.por_defecto(), 'proveedores': filas}


def _leer_secreto(proveedor, entrada):
    if entrada.isatty():
        return getpass.getpass('Clave de ' + proveedor + ' (no se ve al escribir): ')
    return entrada.readline()


def _salida(resultado, como_json, texto):
    if como_json:
        print(json.dumps(dict(version=2, **resultado), ensure_ascii=False))
    else:
        print(texto)


def orden(args, entrada=None):
    entrada = entrada or sys.stdin
    como_json = bool(getattr(args, 'json', False))
    try:
        preferencia_imagen = getattr(args, 'proveedor_imagen', None)
        ajustes_imagen_codex = getattr(args, 'ajustes_imagen_codex', None)
        modelo_imagen_openai = getattr(args, 'modelo_imagen_openai', None)
        permiso_imagen = getattr(args, 'permiso_imagen', None)
        if any(valor is not None for valor in (preferencia_imagen, ajustes_imagen_codex, modelo_imagen_openai,
                                               permiso_imagen)):
            from ..importadas.orden import EN_SESION
            from .nativo import imagenes
            if permiso_imagen == imagenes.NUNCA and os.environ.get(EN_SESION):
                raise ValueError('Dentro de una sesión de AlfalfaCode no se quita el permiso de las imágenes: un '
                                 'agente no se da permisos. Hazlo tú en Ajustes ▸ Proveedores o en tu terminal.')
            datos = imagenes.configurar(preferencia_imagen or None, codex=ajustes_imagen_codex,
                                        openai=modelo_imagen_openai, permiso=permiso_imagen)
            codex = imagenes.modelos_codex() if datos['proveedor'] == 'codex' else {}
            de_codex = codex.get(imagenes.CODEX_POR_DEFECTO, {})
            # Los que se pueden elegir, para quien pinta un selector. En los de OpenAI, el de por defecto el primero.
            _salida({'tipo': 'proveedor_imagen', **datos, **codex,
                     'modelos_openai_imagen': list(imagenes.MODELOS)}, como_json,
                    'Proveedor de imágenes disponible: ' + datos['proveedor']
                    + '\nModelo de la API de OpenAI para imágenes: '
                    + datos.get(imagenes.MODELO_OPENAI, imagenes.MODELO + ' (predeterminado)')
                    + '\nModelo de Codex que prepara el pedido de la imagen: '
                    + datos.get(imagenes.MODELO_CODEX, 'predeterminado'
                                + (' (' + de_codex['modelo'] + ')' if 'modelo' in de_codex else ''))
                    + '\nEsfuerzo de Codex para imágenes: ' + datos.get(imagenes.ESFUERZO_CODEX, 'predeterminado'
                                + (' (' + de_codex['esfuerzo'] + ')' if 'esfuerzo' in de_codex else ''))
                    + ''.join('\n  ' + m['modelo'] + ': ' + ', '.join(m['esfuerzos'])
                              for m in codex.get(imagenes.MODELOS_CODEX, ()))
                    + '\nPedir permiso antes de generar una imagen: ' + imagenes.aprobacion(datos))
            return 0
        if getattr(args, 'activar_codigo', False):
            from .alfalfa import Alfalfa
            if entrada.isatty():
                codigo = input('Código de cortesía (CUY-…@servicio): ')
            else:
                codigo = entrada.readline()
            from .alfalfa import este_equipo
            hecho = Alfalfa().activar(codigo)
            texto = ('Código activado en ' + este_equipo() + (' para ' + hecho['nombre'] if hecho.get('nombre') else '')
                     + '. Modelos: ' + ', '.join(hecho['modelos']) + '.')
            if hecho.get('modelo'):
                texto += '\nEs tu proveedor por defecto: las sesiones nuevas usan ' + hecho['modelo'] + '.'
            if hecho.get('variable'):
                texto += ('\nAquí no hay Llavero: para usarlo, pon el código (sin lo que va tras la arroba) en la '
                          'variable de entorno ' + hecho['variable'] + ' (docs/USO.md).')
            _salida({'tipo': 'activado', 'servicio': 'alfalfa', **hecho}, como_json, texto)
            return 0
        if getattr(args, 'cuota', False):
            from .alfalfa import Alfalfa
            filas = Alfalfa().cuota()
            _salida({'tipo': 'cuota', 'servicio': 'alfalfa', 'cuotas': filas}, como_json,
                    '\n'.join(f"Servicio Alfalfa · {f['nombre']}: {f['usado_pct']:g} % usado "
                              f"(se renueva el {f['renueva']})"
                              for f in filas) or 'Sin cuota.')
            return 0
        if (getattr(args, 'buscador', None) is not None or getattr(args, 'fijar_searxng', None)
                or getattr(args, 'instalar_buscador', False)):
            from .nativo import web
            modo = args.buscador or None
            if args.instalar_buscador:
                datos = web.instalar()
            elif modo or args.fijar_searxng:
                datos = web.configurar(modo, args.fijar_searxng)
            else:
                datos = web.estado()
            _salida({'tipo': 'buscador', **datos}, como_json,
                    'Buscador web: ' + datos['modo']
                    + (' · ' + datos['searxng_url'] if datos['modo'] == 'searxng' else '')
                    + ('' if datos['libreria'] or datos['remoto'] else ' (falta la librería cuysearch)') + '.')
            return 0
        if getattr(args, 'reportar', False):
            from .alfalfa import Alfalfa
            pedido = _leer_reporte(entrada)
            registro = pedido.get('registro') or ''
            if pedido.get('diagnostico'):
                registro = _diagnostico() + ('\n\n' + registro if registro else '')
            hecho = Alfalfa().reportar(pedido.get('texto'), pedido.get('contacto'), registro)
            _salida({'tipo': 'reporte', **hecho}, como_json,
                    'Reporte enviado' + (f" (#{hecho['id']})" if hecho.get('id') else '') + '. Gracias.'
                    if hecho['enviado'] else
                    'No se pudo enviar: ' + hecho['motivo'] + ' Escríbenos a ' + hecho['soporte'] + '.')
            return 0
        if getattr(args, 'primera_vez', False):
            from .. import primera_vez
            datos = primera_vez.ofertas()
            _salida({'tipo': 'primera_vez', **datos}, como_json,
                    'Las sesiones nuevas empiezan con ' + datos['modelo'] + '.' if datos['modelo'] else
                    primera_vez.texto(datos))
            return 0
        if getattr(args, 'conectar', None):
            # Desde la bienvenida (sin proveedor, o con --make-default si lo hay y no sirve) se elige también
            # el modelo; con --key-only (la hoja de la clave de la app) o si ya había otro, sólo se conecta.
            from .. import primera_vez
            elegir = getattr(args, 'dejar_por_defecto', False) or (
                not getattr(args, 'solo_clave', False) and primera_vez.sin_proveedor())
            hecho = conectar_ahora(args.conectar, como_json, elegir=elegir)
            _salida({'tipo': 'conectado', **hecho, **estado()}, como_json, _texto_conectado(hecho))
            return 0
        if getattr(args, 'catalogo', False):
            datos = _catalogo()
            _salida({'tipo': 'catalogo', **datos}, como_json, _texto_catalogo(datos))
            return 0
        if args.guardar_clave:
            proveedor = args.guardar_clave
            compatible = proveedor not in CON_CLAVE and es_compatible(proveedor)
            if proveedor not in CON_CLAVE and not compatible:
                raise ValueError('Proveedor sin clave: ' + proveedor)
            if compatible:
                from .compatible import Compatible
                # La clave queda atada a la URL de ahora: si el catálogo la cambia, no la sigue.
                url = Compatible(proveedor).url()
            if not llavero.disponible():
                # Antes de pedirla: en Linux se escribía la clave para luego oír que no había dónde guardarla.
                variable = Compatible(proveedor).variable() if compatible else VARIABLES[proveedor]
                raise llavero.LlaveroNoDisponible(
                    'Aquí no hay Llavero de macOS: la clave de ' + proveedor + ' va en la variable de entorno '
                    + variable + ' (docs/USO.md, «Linux»).')
            # Como el código de cortesía: la primera que se guarda es con la que se trabaja. Si no, el primer
            # encargo se iba a Ollama y pedía instalarlo.
            from .. import primera_vez
            primera = proveedor != 'ollama' and primera_vez.sin_proveedor()
            llavero.guardar(proveedor, _leer_secreto(proveedor, entrada))
            if compatible:
                configuracion.cambiar(proveedor, 'url', url)
                configuracion.cambiar(proveedor, 'guardada', True)
            if primera:
                configuracion.cambiar(None, 'por_defecto', proveedor)
            _salida({'tipo': 'proveedores', **estado()}, como_json,
                    'Clave de ' + proveedor + ' guardada y cifrada.'
                    + (' Es tu proveedor por defecto: las sesiones nuevas lo usan.' if primera else ''))
        elif getattr(args, 'desconectar', None):
            from .chatgpt import desconectar
            confirmada = desconectar()
            texto = 'Cuenta de ChatGPT desconectada de AlfalfaCode.'
            if not confirmada:
                aviso = 'No se confirmó la revocación remota. Puedes revocar el acceso en Ajustes de ChatGPT.'
                _salida({'tipo': 'error', 'texto': texto + ' ' + aviso}, como_json, texto + ' ' + aviso)
                return 1
            _salida({'tipo': 'proveedores', **estado()}, como_json, texto)
        elif args.borrar_clave:
            proveedor = args.borrar_clave
            if proveedor not in CON_CLAVE + ('alfalfa',) and not es_compatible(proveedor):
                raise ValueError('Proveedor sin clave: ' + proveedor)
            llavero.borrar(proveedor)
            if proveedor not in CON_CLAVE + ('alfalfa',):
                configuracion.cambiar(proveedor, 'guardada', None)
            _salida({'tipo': 'proveedores', **estado()}, como_json,
                    'Clave de ' + proveedor + ' borrada.')
        elif args.proveedor_por_defecto:
            configuracion.cambiar(None, 'por_defecto', args.proveedor_por_defecto)
            _salida({'tipo': 'proveedores', **estado()}, como_json,
                    'Proveedor por defecto: ' + args.proveedor_por_defecto + '.')
        elif args.fijar_url:
            proveedor, url = args.fijar_url
            if proveedor not in CON_URL and not es_compatible(proveedor):
                raise ValueError('Proveedor sin URL configurable: ' + proveedor)
            if url == '-':
                valor = None
            elif proveedor in CON_URL:
                valor = validar_url(url, 'proveedores.json', proveedor)
            else:
                from urllib.parse import urlsplit
                partes = urlsplit(url.strip())
                validar_url(partes.scheme + '://' + partes.netloc, 'proveedores.json', proveedor)
                if partes.query or partes.fragment or partes.username or partes.password:
                    raise ValueError('La URL de ' + proveedor + ' no lleva credenciales, consulta ni fragmento.')
                valor = url.strip().rstrip('/')
            configuracion.cambiar(proveedor, 'url', valor)
            _salida({'tipo': 'proveedores', **estado()}, como_json,
                    'URL de ' + proveedor + ': ' + (valor or 'la de siempre') + '.')
        else:
            datos = estado()
            lineas = ['Proveedor por defecto: ' + datos['por_defecto']]
            for fila in datos['proveedores']:
                lineas.append(('✓ ' if fila.get('configurado') else '· ') + fila['nombre']
                              + (' · ' + fila['url'] if fila.get('url') else ''))
            _salida({'tipo': 'proveedores', **datos}, como_json, '\n'.join(lineas))
        return 0
    except (ValueError, OSError, llavero.LlaveroNoDisponible, ErrorAlConectar) as exc:
        if como_json:
            print(json.dumps({'version': 2, 'tipo': 'error', 'texto': str(exc)}, ensure_ascii=False))
        else:
            print('AlfalfaCode · Error: ' + str(exc), file=sys.stderr)
        return 1


def conectar_ahora(proveedor, como_json=False, **opciones):
    """`conectar.conectar` avisando de la URL: en JSON (la app la enseña por si el navegador no
    se abrió) o en la terminal."""
    from .conectar import conectar

    def al_abrir(url):
        if como_json:
            print(json.dumps({'version': 2, 'tipo': 'conectando', 'proveedor': proveedor, 'url': url},
                             ensure_ascii=False), flush=True)
        else:
            nombre = 'ChatGPT' if proveedor == 'chatgpt' else 'OpenRouter'
            print(f'Abriendo {nombre} en el navegador para autorizar AlfalfaCode.\n'
                  'Si no se abre, entra en:\n  ' + url + '\nEsperando…', file=sys.stderr, flush=True)
    return conectar(proveedor, al_abrir=al_abrir, **opciones)


def _texto_conectado(hecho):
    if hecho.get('proveedor') == 'chatgpt':
        if hecho.get('modelo'):
            return ('Plan de ChatGPT conectado. Modelo por defecto: ' + hecho['modelo']
                    + '. Prueba: alfalfa "tu encargo"')
        return ('Plan de ChatGPT conectado. Elige un modelo en el selector o usa '
                '`alfalfa --models` y luego `--model chatgpt/<modelo>`.')
    texto = 'OpenRouter conectado; la clave quedó guardada y cifrada.'
    if hecho.get('modelo'):
        from .. import catalogo
        texto += (' Modelo por defecto: ' + hecho['modelo'] + ' (' + catalogo.AVISO_GRATIS.lower() + ').'
                  ' Prueba: alfalfa "tu encargo"')
    else:
        texto += ' El proveedor y el modelo por defecto no cambian; elige uno con --model openrouter/<modelo>.'
    return texto


def _catalogo():
    """Fecha y origen del catálogo y los modelos gratis ahora, por proveedor."""
    from .. import catalogo
    datos = catalogo.cargar(red=True)
    por_proveedor = {}
    for proveedor, ficha in catalogo.gratis_ahora():
        por_proveedor.setdefault(proveedor['id'], {'nombre': proveedor['nombre'], 'modelos': []})
        por_proveedor[proveedor['id']]['modelos'].append(ficha['id'])
    return {'fuente': catalogo.URL, 'fecha': datos.get('fecha') or 0, 'origen': datos.get('origen'),
            'proveedores': len(datos['proveedores']),
            'modelos': sum(len(p['modelos']) for p in datos['proveedores'].values()),
            'gratis': sum(len(p['modelos']) for p in por_proveedor.values()),
            'gratis_por_proveedor': por_proveedor, 'aviso': catalogo.AVISO_GRATIS}


def _texto_catalogo(datos):
    import time
    origen = {'red': 'recién bajado', 'cache': 'copia guardada', 'paquete': 'copia mínima del paquete'}
    fecha = time.strftime('%Y-%m-%d %H:%M', time.localtime(datos['fecha'])) if datos['fecha'] else '—'
    lineas = [f"Catálogo de models.dev ({origen.get(datos['origen'], datos['origen'])}, {fecha}): "
              f"{datos['proveedores']} proveedores, {datos['modelos']} modelos.",
              f"Gratis ahora: {datos['gratis']} modelos. {datos['aviso']}."]
    for ident, fila in sorted(datos['gratis_por_proveedor'].items(), key=lambda f: -len(f[1]['modelos'])):
        lineas.append(f"  {fila['nombre']} ({ident}): {len(fila['modelos'])}")
    return '\n'.join(lineas)


def _leer_reporte(entrada):
    """{texto, contacto?, registro?, diagnostico?}: una línea JSON, o preguntando en la terminal."""
    if entrada.isatty():
        return {'texto': input('¿Qué pasó? '), 'contacto': input('Tu correo, si quieres respuesta (opcional): '),
                'diagnostico': True}
    linea = entrada.readline().strip()
    try:
        pedido = json.loads(linea)
    except ValueError:
        return {'texto': linea}
    if not isinstance(pedido, dict):
        raise ValueError('El reporte tiene que ser un objeto JSON.')
    return pedido


def _diagnostico():
    """Versión, sistema y estado de los proveedores, sin secretos. Nunca conversaciones."""
    import platform

    from .. import __version__
    lineas = ['AlfalfaCode ' + __version__ + ' · Python ' + platform.python_version()]
    datos = estado()
    lineas.append('Proveedor por defecto: ' + str(datos['por_defecto']))
    for fila in datos['proveedores']:
        lineas.append(('✓ ' if fila.get('configurado') else '· ') + str(fila.get('nombre'))
                      + (' · error ' + fila['error'] if fila.get('error') else ''))
    return '\n'.join(lineas)


def argumentos(grupo):
    from .nativo.imagenes import MODELOS as MODELOS_DE_IMAGEN
    grupo.add_argument('--image-provider', '--proveedor-imagen', dest='proveedor_imagen',
                       nargs='?', const='', choices=('', 'codex', 'openai', 'none'),
                       help='Consultar o elegir el proveedor de generación de imágenes')
    grupo.add_argument('--codex-image-settings', '--ajustes-imagen-codex', dest='ajustes_imagen_codex',
                       nargs=2, metavar=('MODEL', 'EFFORT'),
                       help='Modelo y esfuerzo con los que Codex prepara el pedido de una imagen; el modelo que la '
                            'dibuja lo decide OpenAI («-» usa la configuración de Codex)')
    grupo.add_argument('--openai-image-model', '--modelo-imagen-openai', dest='modelo_imagen_openai', metavar='MODEL',
                       help='Modelo con el que la API de OpenAI genera imágenes: ' + ', '.join(MODELOS_DE_IMAGEN)
                            + ' u otro («-» vuelve al primero)')
    grupo.add_argument('--image-approval', '--permiso-imagen', dest='permiso_imagen', choices=('siempre', 'nunca'),
                       help='Pedir permiso antes de generar cada imagen: siempre (por defecto) o nunca. Con «nunca» '
                            'se sigue preguntando en modo Manual y si el agente leyó contenido externo')
    grupo.add_argument('--providers', '--proveedores', dest='proveedores',
                       action='store_true', help='Estado de los proveedores (sin secretos)')
    grupo.add_argument('--save-key', '--guardar-clave', dest='guardar_clave', metavar='PROVIDER',
                       help='Guardar cifrada la clave que llega por la entrada estándar (ollama, openai, '
                            'anthropic o un compatible con OpenAI del catálogo, como openrouter u opencode)')
    grupo.add_argument('--delete-key', '--borrar-clave', dest='borrar_clave', metavar='PROVIDER',
                       help='Borrar una clave o el código de cortesía')
    grupo.add_argument('--default-provider', '--proveedor-por-defecto', dest='proveedor_por_defecto',
                       metavar='PROVIDER',
                       help='Proveedor por defecto: ' + ', '.join(PREFIJOS) + ' o un compatible del catálogo')
    grupo.add_argument('--set-url', '--fijar-url', dest='fijar_url', nargs=2, metavar=('PROVIDER', 'URL'),
                       help='URL base de Ollama, del servicio Alfalfa o de un compatible («-» la quita)')
    grupo.add_argument('--catalog', '--catalogo', dest='catalogo', action='store_true',
                       help='Catálogo de models.dev: fecha, origen y modelos gratis ahora')
    grupo.add_argument('--first-run', '--primera-vez', dest='primera_vez', action='store_true',
                       help='Con qué se puede empezar ya en este equipo, y los modelos gratis ahora')
    grupo.add_argument('--connect', '--conectar', dest='conectar',
                       metavar='PROVIDER', choices=('openrouter', 'chatgpt'),
                       help='Conectar OpenRouter o un plan de ChatGPT mediante OAuth')
    grupo.add_argument('--disconnect', '--desconectar', dest='desconectar', metavar='PROVIDER', choices=('chatgpt',),
                       help='Desconectar el plan de ChatGPT')
    grupo.add_argument('--activate-code', '--activar-codigo', dest='activar_codigo', action='store_true',
                       help='Atar a este equipo el código de cortesía que llega por la entrada estándar')
    grupo.add_argument('--quota', '--cuota', dest='cuota',
                       action='store_true', help='Cuota del mes usada en el servicio Alfalfa (no la del plan de '
                            'ChatGPT, que no se puede '
                            'consultar desde aquí: https://chatgpt.com/settings/usage)')
    from .nativo.web import MODOS
    grupo.add_argument('--web-search', '--buscador', dest='buscador',
                       nargs='?', const='', choices=('',) + MODOS, metavar='MODE',
                       help='Buscador web de los agentes: ' + ', '.join(MODOS) + ' (sin MODO, el actual)')
    grupo.add_argument('--set-searxng', '--fijar-searxng', dest='fijar_searxng', metavar='URL',
                       help='URL del SearXNG del modo searxng («-» vuelve a http://127.0.0.1:8888)')
    grupo.add_argument('--install-web-search', '--instalar-buscador', dest='instalar_buscador', action='store_true',
                       help='Instalar la librería de búsqueda web si falta (por ejemplo, tras un git pull)')
    grupo.add_argument('--report', '--reportar', dest='reportar', action='store_true',
                       help='Mandar un reporte de error (al servicio Alfalfa o, si no se puede, por correo)')


def pedida(args):
    return bool(getattr(args, 'proveedor_imagen', None) is not None or args.proveedores
                or getattr(args, 'ajustes_imagen_codex', None) is not None
                or getattr(args, 'modelo_imagen_openai', None) is not None
                or getattr(args, 'permiso_imagen', None) is not None
                or getattr(args, 'catalogo', False) or getattr(args, 'primera_vez', False)
                or getattr(args, 'conectar', None) or getattr(args, 'desconectar', None)
                or args.guardar_clave or args.borrar_clave
                or args.proveedor_por_defecto or args.fijar_url or args.activar_codigo or args.cuota
                or getattr(args, 'reportar', False) or getattr(args, 'buscador', None) is not None
                or getattr(args, 'fijar_searxng', None) or getattr(args, 'instalar_buscador', False))
