"""Órdenes largas: el primer error antes que el ruido, qué procesos hay y un turno de compilación compartido.

- `errores(salida)`: las líneas de error de verdad, las iguales agrupadas y la primera delante.
- `procesos(nombres)`: los procesos con ese nombre exacto. Los lista el arnés, fuera del sandbox y sin sus argumentos
  (pueden llevar claves): el sandbox no deja usar `ps` ni `pgrep` y no se abre para esto.
- `Candado`: uno por recurso en `$ALFALFA_HOME/candados`, de todas las sesiones de este Mac y de quien use
  `alfalfa --with-lock compilacion -- orden`. Lo suelta el sistema si su proceso muere.
"""
from __future__ import annotations

import asyncio
import fcntl
import json
import os
import re
import shlex
import subprocess
import time
from pathlib import Path

COMPILACION = 'compilacion'
NOMBRE_DE_CANDADO = re.compile(r'^[a-z0-9][a-z0-9_-]{0,39}$')
NOMBRE_DE_PROCESO = re.compile(r'^[A-Za-z0-9_][A-Za-z0-9_.+ -]{0,63}$')
# Lo que delata otra compilación de SwiftPM o Xcode aunque no use el candado.
COMPILADORES = ('swift-build', 'swift-test', 'swift-package', 'swift-run', 'xcodebuild')
MAX_NOMBRES = 10
MAX_PROCESOS = 50
ESPERA_CANDADO = 3600.0
MAX_ERRORES = 12
MAX_LINEA = 400

_ANSI = re.compile(r'\x1b\[[0-9;?]*[ -/]*[@-~]')
_ORIGEN = re.compile(r'(?:[\w.~/][\w./+@-]*)?\w\.(?:swift|mm?|cc?|cpp|hpp|h|py|tsx?|jsx?|rs|go|kt|java):\d+(?::\d+)?')
_ERRORES = re.compile(
    r'(?:^|\s)(?:fatal )?error(?:\[\w+\])?: \S'          # compiladores, XCTest, SwiftPM y «macro expansion …: error:»
    r'|^macro expansion .*\berror\b'
    r'|^✘ .*(?:recorded an issue|failed)'                # Swift Testing
    r'|^(?:FAILED|ERROR) \S+'                            # pytest
    r'|^E {2,}\S'
    r'|^[A-Za-z_][\w.]*(?:Error|Exception): '
    r'|^Undefined symbols? for|^ld: |^panic: |^npm ERR! \S'
    r'|^\*\* (?:BUILD|TEST) FAILED \*\*', re.I | re.U)
# Resúmenes: dicen que falló algo, no qué. Sólo cuentan si no hay nada mejor.
_RESUMEN = re.compile(r'^\*\* |fatalError$|emit-module command failed|error: (?:build had|exit code|Exited with|'
                      r'Process .* exited)|^npm ERR! (?:code|errno)|^✘ Test run ', re.I)


def errores(salida):
    """[{linea, veces, origen?}] con los errores distintos por orden de aparición; [] si no reconoce ninguno."""
    lineas = [_ANSI.sub('', linea).rstrip() for linea in salida.splitlines()]
    filas, resumenes = {}, {}
    for i, linea in enumerate(lineas):
        if len(linea) > 4000 or not _ERRORES.search(linea):
            continue
        texto = linea.strip()
        destino = resumenes if _RESUMEN.search(texto) else filas
        # El mismo fallo en el mismo sitio sale una vez por módulo o arquitectura; en otros sitios, con otro número.
        clave = re.sub(r'(?:/[^\s:]+/)', '', texto)
        if 'not compiled for testing' in texto or re.search(r"no such module|module '.*'", texto):
            clave = texto[texto.lower().rfind('error:'):]
        if clave in destino:
            destino[clave]['veces'] += 1
            continue
        fila = {'linea': texto[:MAX_LINEA], 'veces': 1}
        if not _ORIGEN.search(texto):
            # «macro expansion #expect:1:30: error:» no nombra el archivo: la línea de origen está al lado.
            cerca = lineas[i + 1:i + 9] + lineas[max(0, i - 4):i][::-1]
            origen = next((m for otra in cerca if (m := _ORIGEN.search(otra))), None)
            if origen:
                fila['origen'] = origen.group(0).strip()[:MAX_LINEA]
        destino[clave] = fila
    elegidas = list((filas or resumenes).values())
    if len(elegidas) > MAX_ERRORES:
        sobran = len(elegidas) - MAX_ERRORES
        elegidas = elegidas[:MAX_ERRORES] + [{'linea': '… y ' + str(sobran) + ' errores distintos más',
                                               'veces': sobran}]
    return elegidas


def con_errores(resultado, salida=None):
    """El resultado de una orden que falló con sus `errores` por delante de la salida."""
    if resultado.get('exit_code') in (0, None) and not resultado.get('timed_out'):
        return resultado
    filas = errores(str(resultado.get('output') or '') if salida is None else salida)
    if not filas:
        return resultado
    delante = {'exit_code': resultado.get('exit_code'), 'errores': filas}
    copia = dict(resultado)
    resultado.clear()
    resultado.update(delante, **{k: v for k, v in copia.items() if k not in delante})
    return resultado


def procesos(nombres):
    """[{nombre, pid, desde_hace}] de los procesos cuyo ejecutable se llama exactamente así. Sólo lee."""
    if not isinstance(nombres, list) or not 1 <= len(nombres) <= MAX_NOMBRES or not all(
            isinstance(n, str) and NOMBRE_DE_PROCESO.fullmatch(n) for n in nombres):
        raise ValueError('names debe llevar de 1 a ' + str(MAX_NOMBRES) + ' nombres exactos de ejecutable, sin ruta '
                         'ni comodines (por ejemplo "swift-build").')
    try:
        salida = subprocess.run(['ps', '-axo', 'pid=,etime=,comm='], capture_output=True, text=True, timeout=10,
                                errors='replace', env={'PATH': '/usr/bin:/bin', 'LC_ALL': 'C'})
    except (OSError, subprocess.SubprocessError) as exc:
        raise ValueError('No se pudieron listar los procesos: ' + str(exc)[:200]) from None
    if salida.returncode != 0:
        raise ValueError('No se pudieron listar los procesos (ps terminó con ' + str(salida.returncode) + ').')
    filas = []
    for linea in salida.stdout.splitlines():
        partes = linea.strip().split(None, 2)
        if len(partes) == 3 and partes[0].isdigit() and partes[2].rsplit('/', 1)[-1] in nombres:
            filas.append({'nombre': partes[2].rsplit('/', 1)[-1], 'pid': int(partes[0]), 'desde_hace': partes[1]})
    return filas[:MAX_PROCESOS]


def es_compilacion(argv):
    """¿Es `argv` una compilación directa de SwiftPM o Xcode? Un script no se puede saber: lo dice el campo `lock`."""
    partes = [str(a) for a in argv or []]
    while partes and (Path(partes[0]).name in ('env', 'time', 'nice', 'xcrun', 'caffeinate')
                      or re.match(r'^[A-Za-z_]\w*=', partes[0])):
        partes = partes[1:]
    if not partes:
        return False
    programa = Path(partes[0]).name
    return programa == 'xcodebuild' or (programa == 'swift' and partes[1:2] and partes[1] in ('build', 'test', 'run'))


class Candado:
    """Un turno para el recurso `nombre` entre todos los procesos de este usuario."""

    def __init__(self, home, nombre):
        if not isinstance(nombre, str) or not NOMBRE_DE_CANDADO.fullmatch(nombre):
            raise ValueError('El nombre de un candado son minúsculas, números y guiones, como «compilacion».')
        self.nombre = nombre
        self.ruta = Path(home) / 'candados' / (nombre + '.lock')
        self._fd = None

    def intentar(self, quien):
        """True si el turno es ya de este proceso. Nunca espera."""
        self.ruta.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        fd = os.open(self.ruta, os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW | os.O_CLOEXEC, 0o600)
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            os.close(fd)
            return False
        self._fd = fd
        self.apuntar(quien)
        return True

    def apuntar(self, quien):
        os.ftruncate(self._fd, 0)
        os.pwrite(self._fd, json.dumps(dict(quien, pid=os.getpid(), desde=time.time())).encode(), 0)

    def tiene(self):
        """Lo que dejó escrito quien lo tiene; {} si no se sabe."""
        try:
            datos = json.loads(self.ruta.read_text())
        except (OSError, ValueError):
            return {}
        return datos if isinstance(datos, dict) else {}

    def soltar(self):
        if self._fd is not None:
            fd, self._fd = self._fd, None
            os.ftruncate(fd, 0)
            os.close(fd)

    def descripcion(self):
        datos = self.tiene()
        texto = str(datos.get('quien') or 'otro proceso')[:120]
        if isinstance(datos.get('pid'), int):
            texto += ' (pid ' + str(datos['pid']) + ')'
        return texto

    async def esperar(self, quien, avisar=None, maximo=ESPERA_CANDADO, paso=1.0):
        """Espera el turno y devuelve los segundos esperados. ValueError si no llega o si lo tiene una orden en
        segundo plano de esta misma sesión (esperarla aquí sería esperarse a sí misma)."""
        desde, avisado = time.monotonic(), False
        while not self.intentar(quien):
            datos = self.tiene()
            if datos.get('proceso') and datos.get('sesion') and datos.get('sesion') == quien.get('sesion'):
                raise ValueError('El turno de «' + self.nombre + '» lo tiene tu propia orden ' + str(datos['proceso'])
                                 + ', en segundo plano: espérala con command_status (wait_for_exit: true). No se '
                                 'ejecutó.')
            if time.monotonic() - desde > maximo:
                raise ValueError('El turno de «' + self.nombre + '» no llegó en ' + str(int(maximo)) + ' s: lo tiene '
                                 + self.descripcion() + '. No se ejecutó.')
            if not avisado and avisar is not None:
                avisado = True
                avisar('Esperando el turno de «' + self.nombre + '»: lo tiene ' + self.descripcion() + '.')
            await asyncio.sleep(paso)
        return time.monotonic() - desde


def orden(argumentos, home):
    """`alfalfa --with-lock NOMBRE -- orden…`: la ejecuta con el turno tomado y devuelve su código."""
    nombre, *argv = argumentos
    if argv[:1] == ['--']:
        argv = argv[1:]
    if not argv:
        raise ValueError('Falta la orden: alfalfa --with-lock compilacion -- swift build')
    candado = Candado(home, nombre)

    async def tomar():
        await candado.esperar({'quien': shlex.join(argv)[:120]},
                              lambda texto: print('AlfalfaCode · ' + texto, flush=True), maximo=24 * 3600)
    asyncio.run(tomar())
    try:
        return subprocess.run(argv).returncode
    finally:
        candado.soltar()


# --- Plazos -------------------------------------------------------------------------------------

DURACIONES = 'duraciones'
MAX_DURACIONES = 60
# Por debajo de esto no merece avisar: la orden es corta.
DURACION_LARGA = 30


def apuntar_duracion(estado, argv, cwd, segundos, agotada=False):
    """Lo que tardó una orden (o al menos tardó, si se le acabó el plazo), por argv y carpeta."""
    filas = estado.setdefault(DURACIONES, {})
    clave = json.dumps([list(map(str, argv)), str(cwd)])
    anterior = filas.pop(clave, None)
    if agotada and isinstance(anterior, (int, float)):
        segundos = max(segundos, anterior)
    filas[clave] = round(segundos, 1)
    for vieja in list(filas)[:-MAX_DURACIONES]:
        del filas[vieja]


def plazo_corto(estado, argv, cwd, plazo):
    """Segundos que tardó la última vez si `plazo` es mucho menor; None si no hay nada que avisar. Avisa una vez por
    plazo: si el modelo insiste con el mismo, sabrá por qué."""
    anterior = (estado.get(DURACIONES) or {}).get(json.dumps([list(map(str, argv)), str(cwd)]))
    if not isinstance(anterior, (int, float)) or anterior < DURACION_LARGA or plazo >= anterior * 0.7:
        return None
    marca = json.dumps([list(map(str, argv)), str(cwd), plazo])
    if estado.get('plazo_avisado') == marca:
        return None
    estado['plazo_avisado'] = marca
    return anterior
