"""Claves de los proveedores: cifradas en un archivo y con su llave en el Llavero de macOS, nunca en claro.

El archivo es `~/Library/Application Support/AlfalfaCode/alfalfacode-claves.key`, con una
entrada por proveedor (`ollama`, `openai`, `anthropic`, `alfalfa` y el id de cada
compatible con OpenAI, como `openrouter`). La llave que las abre es una contraseña
genérica del Llavero (servicio `AlfalfaCode llave`). La lee y la escribe la orden
`security` del sistema, así que la terminal y la app de Mac comparten las mismas
claves sin que el Llavero pregunte a cada uso.

Hacen falta las dos mitades. Una copia del disco lleva el archivo, pero no abre el
Llavero. Una orden del agente llega al Llavero (`gh` y `git` guardan ahí lo suyo), pero
el sandbox no le deja leer ni cambiar el archivo (permisos/rutas.py, seatbelt/).

El secreto nunca va en los argumentos de la orden (se verían con `ps`): se le pasa por
la entrada estándar de `security -i`.

Las versiones anteriores guardaban cada clave entera en el Llavero, en el servicio
`AlfalfaCode`. Lo que quede allí pasa al archivo, y se borra del Llavero, al leer
cualquiera y al abrir una sesión, antes de que el agente ejecute nada.

Fuera de macOS no hay Llavero: leer devuelve None y guardar falla con un error
claro; ahí las claves llegan por variables de entorno.
"""
from __future__ import annotations

import errno
import fcntl
import json
import os
import re
import subprocess
import sys
import tempfile
import time
from contextlib import contextmanager, suppress
from typing import NamedTuple

from cryptography.fernet import Fernet, InvalidToken

from ..permisos.rutas import archivo_de_claves

SERVICIO = 'AlfalfaCode llave'
CUENTA_DE_LA_LLAVE = 'claves'
_LLAVE = re.compile(r'^[A-Za-z0-9_-]{43}=$')  # la de Fernet
# Donde las versiones anteriores dejaban una clave por cuenta.
SERVICIO_ANTERIOR = 'AlfalfaCode'
CUENTAS = ('ollama', 'openai', 'anthropic', 'alfalfa')
# Las claves de las API son ASCII imprimible sin espacios; así no hay comillas
# ni barras que escapar al hablar con `security -i`.
_SECRETO = re.compile(r'^[\x21-\x7e]{8,512}$')
# Código de `security` cuando lo que se busca no está (errSecItemNotFound).
NO_ESTA = 44
ESPERA = 15

# Las pruebas sustituyen el Llavero por un diccionario: nunca tocan el real.
_almacen: dict | None = None
# El protocolo sanea cada mensaje con las claves: sin memoria, cada línea
# lanzaría `security`. Lo leído vale un minuto o hasta que cambie el archivo.
VIGENCIA = 60.0
# Si no se pueden leer, lo último leído (o nada) vale este rato: si no, cada línea volvería a esperar al Llavero.
REINTENTO = 10.0
_leidos: dict = {}  # {'claves': _Lectura}
_avisado = False


class LlaveroNoDisponible(RuntimeError):
    pass


class _Lectura(NamedTuple):
    hasta: float  # hasta cuándo vale, en `time.monotonic()`
    firma: tuple | None  # la del archivo al leerlo
    claves: dict  # por cuenta; None si no hay o no se puede abrir
    quedan: bool  # ¿hay en el servicio anterior algo que no se pudo mudar?


def _decir(texto):
    print('AlfalfaCode: ' + texto, file=sys.stderr)


def _security():
    # Como sandbox-exec: sólo la del sistema, nunca la que aparezca antes en el PATH.
    return '/usr/bin/security' if sys.platform == 'darwin' else None


def disponible():
    """¿Hay dónde guardar claves? Sólo el Llavero de macOS; fuera, las claves van en variables de entorno."""
    return _almacen is not None or _security() is not None


# Los compatibles con OpenAI del catálogo guardan su clave con su id (`openrouter`).
_CUENTA = re.compile(r'^[a-z0-9][a-z0-9-]{0,63}$')


def _cuenta(cuenta):
    if cuenta not in CUENTAS and not (isinstance(cuenta, str) and _CUENTA.fullmatch(cuenta)):
        raise ValueError('Proveedor desconocido para el Llavero: ' + str(cuenta))
    return cuenta


# ---------------------------------------------------------------------------
# El Llavero, con la orden `security`

def _ejecutar(*argumentos, entrada=None):
    try:
        return subprocess.run([_security(), *argumentos], input=entrada, capture_output=True, text=True,
                              timeout=ESPERA)
    except (OSError, subprocess.TimeoutExpired):
        raise LlaveroNoDisponible('El Llavero no respondió.') from None


def _buscar(servicio, cuenta):
    """La contraseña de esa cuenta, o None si no está."""
    hecho = _ejecutar('find-generic-password', '-s', servicio, '-a', cuenta, '-w')
    if hecho.returncode == NO_ESTA:
        return None
    valor = hecho.stdout.strip()
    if hecho.returncode != 0 or not valor:
        raise LlaveroNoDisponible('El Llavero no dejó leer lo que guarda AlfalfaCode.')
    return valor


def _llave(crear=False):
    """La llave del archivo; None si no hay o no lo es. Sólo entonces se crea otra: con una nueva, lo que ya
    hay en el archivo no se podría abrir."""
    llave = _buscar(SERVICIO, CUENTA_DE_LA_LLAVE)
    if llave is not None and not _LLAVE.fullmatch(llave):
        llave = None
    if llave is None and crear:
        llave = Fernet.generate_key().decode()
        linea = (f'add-generic-password -U -s "{SERVICIO}" -a {CUENTA_DE_LA_LLAVE} '
                 f'-l "AlfalfaCode: llave de las claves" -w "{llave}"\n')
        _ejecutar('-i', entrada=linea)
        if _buscar(SERVICIO, CUENTA_DE_LA_LLAVE) != llave:
            raise LlaveroNoDisponible('El Llavero no aceptó la llave de las claves.')
    return llave


# ---------------------------------------------------------------------------
# El archivo cifrado

def _firma():
    """Cambia cada vez que alguien escribe el archivo: la app y la terminal son procesos distintos."""
    try:
        dato = os.stat(archivo_de_claves())
    except OSError:
        return None
    return dato.st_ino, dato.st_mtime_ns, dato.st_size


def _leer_archivo():
    """{cuenta: clave cifrada}; vacío si no hay archivo. Dañado es un error: si contara como vacío, lo siguiente
    que se guardara pisaría las demás claves."""
    archivo = archivo_de_claves()
    try:
        valor = json.loads(archivo.read_text(encoding='utf-8'))
    except FileNotFoundError:
        return {}
    except ValueError:
        valor = None
    if not isinstance(valor, dict):
        raise OSError(errno.EIO, 'el archivo está dañado (' + str(archivo) + '). Bórralo y guárdalas otra vez')
    return valor


def _escribir_archivo(cifradas):
    destino = archivo_de_claves()
    # El temporal empieza por el nombre del archivo: el sandbox tampoco lo deja leer.
    fd, temporal = tempfile.mkstemp(prefix=destino.name + '.', dir=destino.parent)
    try:
        with os.fdopen(fd, 'w', encoding='utf-8') as archivo:
            json.dump(cifradas, archivo, indent=2, sort_keys=True)
            archivo.flush()
            os.fsync(archivo.fileno())
        os.replace(temporal, destino)
    finally:
        if os.path.exists(temporal):
            os.unlink(temporal)


@contextmanager
def _cerrojo():
    """Un solo proceso cambia las claves a la vez: la app y la terminal comparten el archivo."""
    archivo = archivo_de_claves()
    archivo.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    ignorar = archivo.parent / '.gitignore'
    if not ignorar.exists() or not ignorar.stat().st_size:
        # Si la casa es un repositorio, nada de aquí entra en él ni en las instantáneas de deshacer.
        ignorar.write_text('*\n', encoding='utf-8')
    fd = os.open(str(archivo) + '.lock', os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX)
        yield
    finally:
        os.close(fd)


def _abrir(llave, cifrada):
    try:
        return Fernet(llave).decrypt(cifrada.encode()).decode()
    except (InvalidToken, ValueError, TypeError, AttributeError):
        return None  # sin llave, con otra o con un dato que no es una clave cifrada


def _abrir_todas():
    # Primero el archivo: si otro proceso lo estrena ahora, su llave ya está en el Llavero.
    cifradas = _leer_archivo()
    llave = _llave() if cifradas else None
    return {cuenta: _abrir(llave, cifrada) for cuenta, cifrada in cifradas.items()}


def _poner(cuenta, secreto):
    """Cifra y guarda, y comprueba que se vuelve a leer. Con el cerrojo tomado."""
    llave = _llave(crear=True)
    _escribir_archivo({**_leer_archivo(), cuenta: Fernet(llave).encrypt(secreto.encode()).decode()})
    if _abrir(llave, _leer_archivo().get(cuenta)) != secreto:
        raise OSError(errno.EIO, 'lo escrito no se puede volver a leer')


# ---------------------------------------------------------------------------
# Lo que dejaron las versiones anteriores

def _cuenta_anterior():
    """Una cuenta que siga en el servicio anterior, o None. Sin `-w`, `security` no enseña la clave.

    Vacía si lo que encuentra no lo guardó AlfalfaCode: cualquiera puede llamar así a una contraseña suya."""
    hecho = _ejecutar('find-generic-password', '-s', SERVICIO_ANTERIOR)
    if hecho.returncode == NO_ESTA:
        return None
    # 0x00000007 es el nombre que enseña Acceso a Llaveros.
    datos = dict(re.findall(r'^\s*(0x00000007|"acct") ?<blob>="([^"]*)"$', hecho.stdout, re.MULTILINE))
    cuenta = datos.get('"acct"', '')
    return cuenta if datos.get('0x00000007') == SERVICIO_ANTERIOR + ' ' + cuenta else ''


def _quitar_anterior(cuenta):
    """¿Ya no está en el servicio anterior?"""
    return _ejecutar('delete-generic-password', '-s', SERVICIO_ANTERIOR, '-a', cuenta).returncode in (0, NO_ESTA)


def _mudar(cuenta):
    """La clave que vale para una cuenta; si una versión anterior dejó una, pasa al archivo y se borra de allí.

    Entre dos vale la del archivo: en el Llavero puede escribir cualquier orden, y así ninguna cambia una clave
    por otra. Si la del archivo ya no se abre (falta su llave, o es de otro Mac), la del Llavero es la única
    buena. Y si no hay dónde guardarla, sigue valiendo donde está."""
    vale = None
    try:
        with _cerrojo():
            vale = antigua = _buscar(SERVICIO_ANTERIOR, cuenta)
            guardada = _abrir_todas().get(cuenta)
            vale = guardada or antigua
            if antigua and not guardada:
                _poner(cuenta, antigua)
            elif antigua and antigua != guardada:
                _decir('se ha borrado del Llavero una clave de ' + cuenta + ' guardada con una versión anterior, '
                       'porque ya había otra. Si es la que quieres usar, guárdala de nuevo.')
            if antigua:
                _quitar_anterior(cuenta)
    except OSError:
        vale = vale or _buscar(SERVICIO_ANTERIOR, cuenta)
    except LlaveroNoDisponible:
        if vale is None:
            raise
    return vale


def _mudar_todas():
    """¿Queda algo en el servicio anterior que no se haya podido mudar?"""
    vistas = set()
    while (cuenta := _cuenta_anterior()) is not None:
        if cuenta in vistas or not _CUENTA.fullmatch(cuenta):
            return True
        vistas.add(cuenta)
        with suppress(LlaveroNoDisponible):
            _mudar(cuenta)
    return False


# ---------------------------------------------------------------------------
# Lo que usan los proveedores

def _al_dia(actual=False):
    """La última lectura, o una nueva si caducó o si alguien cambió el archivo."""
    global _avisado
    lectura, firma = _leidos.get('claves'), _firma()
    if lectura and not actual and lectura.firma == firma and time.monotonic() < lectura.hasta:
        return lectura
    try:
        quedan = _mudar_todas()
        firma = _firma()  # antes de leerlo: si cambia mientras tanto, la próxima vez se nota
        lectura = _Lectura(time.monotonic() + VIGENCIA, firma, _abrir_todas(), quedan)
    except (LlaveroNoDisponible, OSError) as exc:
        lectura = _Lectura(time.monotonic() + REINTENTO, firma, lectura.claves if lectura else {}, False)
        if isinstance(exc, OSError) and not _avisado:
            # Que diga por qué y no «falta la clave»; por ejemplo, a un `alfalfa` que lanzó una orden del agente.
            _avisado = True
            _decir('no se pueden leer las claves guardadas: ' + (exc.strerror or type(exc).__name__) + '.'
                   + (' Una orden del sandbox no tiene acceso a ellas.' if isinstance(exc, PermissionError) else ''))
    _leidos['claves'] = lectura
    return lectura


def quedan_de_antes():
    """¿Queda en el Llavero algo de una versión anterior, después de intentar mudarlo?"""
    return _almacen is None and _security() is not None and _al_dia().quedan


def leer(cuenta, *, actual=False):
    """El secreto de `cuenta`, o None si no hay (o no hay Llavero)."""
    _cuenta(cuenta)
    if _almacen is not None:
        return _almacen.get(cuenta)
    if not _security():
        return None
    lectura = _al_dia(actual)
    if cuenta not in lectura.claves and lectura.quedan:
        # Algo impidió mudarlas todas: ésta, sola.
        try:
            lectura.claves[cuenta] = _mudar(cuenta)
        except LlaveroNoDisponible:
            _leidos['claves'] = lectura._replace(hasta=time.monotonic() + REINTENTO, quedan=False)
    return lectura.claves.get(cuenta)


@contextmanager
def _cambio(que):
    try:
        with _cerrojo():
            yield
    except OSError as exc:
        raise LlaveroNoDisponible(que + ': ' + (exc.strerror or type(exc).__name__) + '.') from None
    _leidos.clear()


def guardar(cuenta, secreto):
    """Guarda (o sustituye) el secreto de `cuenta`."""
    _cuenta(cuenta)
    secreto = (secreto or '').strip()
    if not _SECRETO.fullmatch(secreto) or '"' in secreto or '\\' in secreto:
        raise ValueError('La clave no parece válida: debe ser texto sin espacios, comillas ni barras.')
    if _almacen is not None:
        _almacen[cuenta] = secreto
        return
    if not _security():
        raise LlaveroNoDisponible('Aquí no hay Llavero de macOS: usa la variable de entorno del proveedor.')
    with _cambio('No se pudo guardar la clave de ' + cuenta):
        _poner(cuenta, secreto)
        with suppress(LlaveroNoDisponible):  # ya está guardada; la antigua se quita al leer
            _quitar_anterior(cuenta)


def borrar(cuenta):
    """Borra el secreto de `cuenta`; no falla si no estaba."""
    _cuenta(cuenta)
    if _almacen is not None:
        _almacen.pop(cuenta, None)
        return
    if not _security():
        return
    with _cambio('No se pudo borrar la clave de ' + cuenta):
        # Primero la del servicio anterior: si siguiera allí, la próxima lectura la traería de vuelta.
        if not _quitar_anterior(cuenta):
            raise LlaveroNoDisponible('El Llavero no dejó borrar la clave de ' + cuenta + '.')
        cifradas = _leer_archivo()
        if cifradas.pop(cuenta, None) is not None:
            _escribir_archivo(cifradas)
