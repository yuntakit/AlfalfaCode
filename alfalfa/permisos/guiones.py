"""El script que ejecuta una orden: su contenido y su huella, para aprobar «esto mismo» y no «esta ruta».

`zsh compilar.zsh` sólo nombra un archivo que el propio agente puede reescribir: aprobarlo para la sesión dejaba
correr cualquier contenido futuro. Ahora la tarjeta lleva el contenido y su SHA-256, la aprobación de sesión vale
mientras no cambie y la huella se vuelve a comprobar justo antes de lanzar la orden.

Lo que no cubre, y la tarjeta lo dice: los demás archivos que el script lea, cargue o ejecute. Entre esa última
comprobación y el momento en que el intérprete abre el archivo queda un instante; no se ejecuta una copia porque
cambiaría `$0` y la carpeta de la que muchos scripts cuelgan sus rutas.
"""
from __future__ import annotations

import difflib
import hashlib
import os
import re
import shlex
import stat
from pathlib import Path

from .rutas import es_archivo_de_claves

INTERPRETES = re.compile(r'^(sh|bash|zsh|dash|ksh|fish|python(\d+(\.\d+)*)?|node|ruby|perl|osascript|php|lua|tclsh)$')
# Opciones de esos intérpretes que se llevan el argumento siguiente.
CON_VALOR = {'-o', '+o', '-O', '+O', '-W', '-X', '-r', '--require', '-I', '-l', '--rcfile', '--init-file', '--import'}
# … y las que dan el código en la propia orden: ahí no hay archivo, ya se ve en argv.
EN_LINEA = re.compile(r'^-[A-Za-z]*[ce]$')
EXTENSIONES = {'.sh', '.zsh', '.bash', '.command', '.py', '.rb', '.pl', '.js', '.mjs', '.ts', '.php', '.lua'}
MAX_ENSENADO = 20_000
MAX_LEIDO = 16 * 1024 * 1024
MAX_GUARDADO = 256 * 1024
GUARDADOS = 30
CAMPO = 'guiones_aprobados'
AVISO = ('La huella cubre sólo este archivo, no los demás que cargue o ejecute. Si cambia, se vuelve a preguntar.')


def ruta_de(argv, cwd, nivel=0):
    """La ruta absoluta del script que ejecuta `argv`, o None si no ejecuta ninguno reconocible."""
    partes = [str(a) for a in argv or []]
    while partes and Path(partes[0]).name in ('env', 'nohup', 'time', 'nice', 'exec', 'command', 'caffeinate'):
        partes = partes[1:]
        while partes and (partes[0].startswith('-') or re.match(r'^[A-Za-z_]\w*=', partes[0])):
            partes = partes[1:]
    if not partes:
        return None
    programa = Path(partes[0]).name
    if INTERPRETES.match(programa):
        resto = partes[1:]
        while resto:
            actual = resto.pop(0)
            if actual == '--':
                return _existente(resto[0], cwd) if resto else None
            if actual in ('-m', '-s', '-'):
                return None
            if EN_LINEA.match(actual):
                # `zsh -lc 'zsh compilar.zsh'`: si dentro hay una sola orden simple, cuenta su script.
                return _de_linea(resto[0], cwd, nivel) if resto and programa.endswith('sh') else None
            if actual in CON_VALOR and not (actual == '-l' and programa.endswith('sh')):
                resto = resto[1:]
            elif not actual.startswith(('-', '+')):
                return _existente(actual, cwd)
        return None
    if programa in ('source', '.') and len(partes) > 1:
        return _existente(partes[1], cwd)
    if '/' in partes[0]:
        ruta = _existente(partes[0], cwd)
        return ruta if ruta and _es_texto(ruta) else None
    return None


def _de_linea(linea, cwd, nivel):
    if nivel > 2 or re.search(r'[;&|<>`$(){}\n*?\[\]]', linea):
        return None
    try:
        return ruta_de(shlex.split(linea), cwd, nivel + 1)
    except ValueError:
        return None


def _citado(argv, cwd):
    """Un script nombrado en una línea compuesta (`zsh -lc 'cd x && zsh a.zsh'`), o None. No se sabe qué hará la línea
    con él, así que no se ata a una huella: sólo impide ofrecer «para la sesión» o «siempre»."""
    partes = [str(a) for a in argv or []]
    for i, parte in enumerate(partes[:-1]):
        if not (EN_LINEA.match(parte) and any(Path(p).name.endswith('sh') for p in partes[:i])):
            continue
        trozos = [t.strip('"\'') for t in re.split(r'[\s;&|<>()`]+', partes[i + 1]) if t]
        carpetas = [Path(str(cwd))] + [Path(str(cwd)) / os.path.expanduser(b) for a, b in zip(trozos, trozos[1:])
                                       if a in ('cd', 'pushd')]
        for trozo in trozos:
            for carpeta in carpetas:
                ruta = _existente(trozo, carpeta)
                if ruta and (ruta.suffix in EXTENSIONES or _es_texto(ruta)):
                    return ruta
    return None


def _existente(texto, cwd):
    ruta = Path(os.path.abspath(os.path.join(str(cwd), os.path.expanduser(texto))))
    try:
        return ruta if stat.S_ISREG(ruta.stat().st_mode) else None
    except OSError:
        return None


def _es_texto(ruta):
    try:
        with open(ruta, 'rb') as archivo:
            return archivo.read(2) == b'#!'
    except OSError:
        return False


def leer(argv, cwd):
    """{ruta, sha256, bytes, texto, recortado} del script de `argv`; None si no hay; con `error` si no se pudo
    leer (entonces no se ofrece nada que dependa de su contenido)."""
    ruta = ruta_de(argv, cwd)
    if ruta is None:
        ruta = _citado(argv, cwd)
        return None if ruta is None else {
            'ruta': str(ruta), 'error': 'lo ejecuta una línea de shell compuesta; lanza el script directamente para '
                                        'poder aprobar su contenido'}
    if es_archivo_de_claves(ruta):
        # Ni a la tarjeta ni a la copia que se guarda al aprobarlo, que las órdenes del agente pueden leer.
        return {'ruta': str(ruta), 'error': 'es el archivo con las claves de los proveedores'}
    try:
        with open(ruta, 'rb') as archivo:
            datos = archivo.read(MAX_LEIDO + 1)
    except OSError as exc:
        return {'ruta': str(ruta), 'error': exc.strerror or type(exc).__name__}
    if len(datos) > MAX_LEIDO:
        return {'ruta': str(ruta), 'error': 'ocupa más de 16 MB'}
    texto = datos.decode('utf-8', 'replace')
    guion = {'ruta': str(ruta), 'sha256': hashlib.sha256(datos).hexdigest(), 'bytes': len(datos),
             'texto': texto[:MAX_ENSENADO], 'aviso': AVISO}
    if len(texto) > MAX_ENSENADO:
        guion['recortado'] = True
    return guion


def para_clave(guion):
    """Lo que ata la aprobación de sesión: la huella; None sin script. Si hay uno y no se puede leer o señalar, un
    valor que nunca se guarda: lo aprobado antes por la orden a secas tampoco vale."""
    return None if guion is None else guion.get('sha256') or 'sin-huella'


def huella(argv, cwd):
    guion = leer(argv, cwd)
    return (guion or {}).get('sha256')


def _carpeta(runtime):
    carpeta = getattr(getattr(runtime, 'manager', None), 'directory', None)
    return Path(carpeta) / 'guiones' if carpeta else None


def con_diferencias(runtime, guion):
    """Añade `sha256_anterior` (la huella de la última versión aprobada de esa ruta) y `diff` si cambió."""
    anterior = (runtime.task.get(CAMPO) or {}).get(guion['ruta'])
    if not isinstance(anterior, str) or anterior == guion.get('sha256'):
        if anterior:
            guion['ya_aprobado'] = True
        return guion
    guion['sha256_anterior'] = anterior
    carpeta = _carpeta(runtime)
    try:
        antes = (carpeta / anterior).read_text(encoding='utf-8', errors='replace')
        ahora = Path(guion['ruta']).read_text(encoding='utf-8', errors='replace')
    except (OSError, TypeError):
        return guion
    if hashlib.sha256(antes.encode('utf-8')).hexdigest() != anterior:
        return guion  # no es texto UTF-8 limpio o alguien tocó la copia: mejor sin diferencias que falsas
    diff = ''.join(difflib.unified_diff(antes.splitlines(True), ahora.splitlines(True), 'aprobado', 'ahora'))
    guion['diff'] = diff[:MAX_ENSENADO]
    return guion


def recordar(runtime, guion):
    """La versión aprobada, para enseñar las diferencias si se vuelve a pedir cambiada."""
    aprobados = runtime.task.setdefault(CAMPO, {})
    aprobados.pop(guion['ruta'], None)
    aprobados[guion['ruta']] = guion['sha256']
    for ruta in list(aprobados)[:-GUARDADOS]:
        del aprobados[ruta]
    carpeta = _carpeta(runtime)
    if carpeta is None or guion['bytes'] > MAX_GUARDADO:
        return
    try:
        datos = Path(guion['ruta']).read_bytes()
        if hashlib.sha256(datos).hexdigest() != guion['sha256']:
            return
        carpeta.mkdir(mode=0o700, parents=True, exist_ok=True)
        fd = os.open(carpeta / guion['sha256'], os.O_WRONLY | os.O_CREAT | os.O_TRUNC | os.O_NOFOLLOW, 0o600)
        with os.fdopen(fd, 'wb') as archivo:
            archivo.write(datos)
        vigentes = set(aprobados.values())
        for copia in carpeta.iterdir():
            if copia.name not in vigentes:
                copia.unlink(missing_ok=True)
    except OSError:
        pass  # sin copia no habrá diferencias; la huella sigue valiendo


def comprobar(argv, cwd, sha256):
    """Justo antes de lanzar: ValueError si el script ya no es el que se aprobó."""
    if huella(argv, cwd) != sha256:
        raise ValueError('El script cambió después de aprobarlo: no se ejecutó. Vuelve a pedir la orden para que '
                         'el usuario vea la versión de ahora.')
