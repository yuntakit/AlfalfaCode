"""Órdenes largas: el primer error delante, procesos por su nombre, el turno de compilación y los plazos."""
import asyncio
import os
import subprocess
import sys
import time
from pathlib import Path

import pytest

from alfalfa import compilaciones
from alfalfa.compilaciones import Candado, errores
from alfalfa.proveedores.nativo.herramientas import MAX_COMMAND_TIMEOUT_SECONDS
from tests.test_permitir_en_sesion import Respuesta, motor  # noqa: F401 — `motor` es la fixture

SI = Respuesta(salir_sandbox='si', reintento='si', red='si')


# ---------------------------------------------------------------- errores

def test_los_errores_iguales_se_agrupan_y_el_primero_va_delante():
    uno = "/r/A/Uno.swift:3:8: error: module 'CuyWorldAI' was not compiled for testing"
    otro = "/r/A/Dos.swift:9:8: error: module 'CuyWorldAI' was not compiled for testing"
    salida = '\n'.join(['Building…', *['a1b2c3  hash de un archivo'] * 50, uno, '  |', otro] + [uno] * 12
                       + ['/r/A/Tres.swift:1:2: error: cannot find \'x\' in scope', 'error: fatalError'])
    filas = errores(salida)
    assert filas[0] == {'linea': uno, 'veces': 14}
    assert filas[1]['linea'].startswith('/r/A/Tres.swift') and len(filas) == 2


def test_macro_expansion_da_la_linea_de_origen():
    """El único error de las 02:36 empezaba por «macro expansion» y el filtro del script no lo vio."""
    salida = ('ruido\n' * 300 + 'macro expansion #expect:1:30: error: value of optional type must be unwrapped\n'
              '`- /r/Tests/YawarTests.swift:88:9: note: expanded code originates here\n' + 'ruido\n' * 300)
    fila, = errores(salida)
    assert fila['linea'].startswith('macro expansion') and fila['origen'] == '/r/Tests/YawarTests.swift:88:9'


def test_reconoce_xctest_swift_testing_pytest_y_el_enlazador():
    salida = '\n'.join(['/r/T.swift:12: error: -[M.T testA] : XCTAssertEqual failed',
                        '\x1b[31m✘ Test a() recorded an issue at B.swift:3:5: falló\x1b[0m',
                        'FAILED tests/test_x.py::test_a - assert 1 == 2', 'E   ValueError: no',
                        'Undefined symbols for architecture arm64:', '0 errors, 2 warnings', 'note: error handling ok'])
    assert len(errores(salida)) == 5
    assert errores('todo bien\nBuild complete!\n') == []
    assert errores('** BUILD FAILED **\n') == [{'linea': '** BUILD FAILED **', 'veces': 1}]
    muchos = errores('\n'.join(f'/a{i}.c:{i}:1: error: falla {i}' for i in range(40)))
    assert len(muchos) == compilaciones.MAX_ERRORES + 1 and muchos[-1]['veces'] == 28


def test_una_orden_fallida_trae_el_primer_error_y_la_salida_entera(motor):  # noqa: F811
    rt, llamar, _, _ = motor
    guion = ("import sys\nprint('/r/A.swift:1:1: error: el primero')\nprint('relleno de la salida\\n' * 4000)\n"
             "sys.exit(1)")
    resultado = llamar(SI, argv=[sys.executable, '-c', guion])
    assert list(resultado)[:2] == ['exit_code', 'errores']
    assert resultado['errores'][0]['linea'] == '/r/A.swift:1:1: error: el primero'
    assert 'el primero' not in resultado['output'] and resultado['truncated']
    ruta = Path(resultado['salida_completa'])
    assert ruta.is_relative_to(rt.tools.temporal) and 'el primero' in ruta.read_text()
    leido = asyncio.run(rt.tools.call('read_file', {'path': str(ruta), 'limit': 2}))
    assert 'el primero' in leido['text']
    bien = llamar(SI, argv=[sys.executable, '-c', "print('a.c:1:1: error: de mentira')"])
    assert 'errores' not in bien and 'salida_completa' not in bien


# ---------------------------------------------------------------- procesos

def test_procesos_por_nombre_exacto_y_sin_argumentos(tmp_path):
    proc = subprocess.Popen(['/bin/sleep', '30'])
    try:
        filas = compilaciones.procesos(['sleep'])
        fila = next(f for f in filas if f['pid'] == proc.pid)
        assert set(fila) == {'nombre', 'pid', 'desde_hace'} and fila['nombre'] == 'sleep'
        assert all(f['pid'] != proc.pid for f in compilaciones.procesos(['slee', 'sleepy']))
    finally:
        proc.kill()
        proc.wait()
    for malo in ([], ['/bin/sleep'], ['a*'], ['x'] * 11, 'sleep', [3]):
        with pytest.raises(ValueError):
            compilaciones.procesos(malo)


def test_la_herramienta_no_pide_permiso(motor):  # noqa: F811
    rt = motor[0]
    rt.approval_policy = nadie = Respuesta()
    assert asyncio.run(rt.tools.call('find_processes', {'names': ['no-existe-este-proceso']})) == \
        {'procesos': [], 'ninguno': True}
    assert nadie.peticiones == []
    assert 'find_processes' in {t['function']['name'] for t in rt.tool_specs}


# ---------------------------------------------------------------- candado

async def test_dos_compilaciones_se_turnan(tmp_path):
    uno, otro, avisos = Candado(tmp_path, 'compilacion'), Candado(tmp_path, 'compilacion'), []
    assert await uno.esperar({'quien': 'sesión A', 'sesion': 'a'}) < 1
    segunda = asyncio.create_task(otro.esperar({'quien': 'B', 'sesion': 'b'}, avisos.append, paso=0.01))
    await asyncio.sleep(0.05)
    assert not segunda.done() and 'sesión A' in avisos[0] and len(avisos) == 1
    uno.soltar()
    await asyncio.wait_for(segunda, 2)
    assert Candado(tmp_path, 'compilacion').tiene()['quien'] == 'B'
    with pytest.raises(ValueError, match='no llegó'):
        await uno.esperar({'quien': 'C'}, maximo=0.02, paso=0.01)
    # Una orden propia en segundo plano: esperarla aquí sería esperarse a sí misma.
    otro.apuntar({'quien': 'B', 'sesion': 'b', 'proceso': 'p3'})
    with pytest.raises(ValueError, match='tu propia orden p3'):
        await uno.esperar({'quien': 'B', 'sesion': 'b'})
    otro.soltar()
    for malo in ('../x', 'A', '', None):
        with pytest.raises(ValueError):
            Candado(tmp_path, malo)


def test_lo_suelta_el_sistema_si_el_proceso_muere_y_vale_desde_la_terminal(tmp_path):
    entorno = dict(os.environ, ALFALFA_HOME=str(tmp_path))
    principal = 'import sys; from alfalfa.terminal import main; sys.exit(main())'
    orden = [sys.executable, '-c', principal, '--with-lock', 'compilacion', '--']
    raiz = Path(__file__).resolve().parent.parent
    proc = subprocess.Popen([*orden, 'sleep', '30'], env=entorno, cwd=raiz)
    candado = Candado(tmp_path, 'compilacion')
    limite = time.time() + 30
    while not candado.tiene() and time.time() < limite:
        time.sleep(0.05)
    assert not candado.intentar({'quien': 'yo'}) and 'sleep 30' in candado.descripcion()
    proc.kill()
    proc.wait()
    assert candado.intentar({'quien': 'yo'})
    candado.soltar()
    assert subprocess.run([*orden, sys.executable, '-c', 'raise SystemExit(7)'], env=entorno, cwd=raiz).returncode == 7


def test_que_ordenes_toman_el_turno_solas():
    for argv in (['swift', 'build'], ['xcrun', 'swift', 'test'], ['env', 'A=1', 'swift', 'run'], ['xcodebuild', '-x']):
        assert compilaciones.es_compilacion(argv), argv
    for argv in (['swift', '--version'], ['swift'], ['zsh', 'compilar.zsh'], ['make'], []):
        assert not compilaciones.es_compilacion(argv), argv


def test_una_orden_con_lock_lo_suelta_al_acabar(motor):  # noqa: F811
    rt, llamar, _, _ = motor
    libre = Candado(rt.manager.home, 'compilacion')
    codigo = ('import json,sys\n' 'print(open(sys.argv[1]).read())')
    resultado = llamar(SI, argv=[sys.executable, '-c', codigo, str(libre.ruta)], lock='compilacion')
    assert resultado['exit_code'] is not None
    assert libre.intentar({'quien': 'prueba'})
    libre.soltar()
    with pytest.raises(ValueError, match='lock'):
        llamar(SI, argv=['true'], lock='../x')
    with pytest.raises(ValueError, match='background'):
        llamar(SI, argv=['true'], lock='compilacion', background=True)


# ---------------------------------------------------------------- plazos

def test_un_plazo_mucho_menor_que_la_ultima_vez_se_avisa_antes_de_pedir_permiso(motor):  # noqa: F811
    """p4 de 7d305… pedía 24 s para una compilación de unos siete minutos."""
    rt, llamar, lanzadas, _ = motor
    argv = ['true']
    compilaciones.apuntar_duracion(rt.state, argv, rt.tools.command_cwd({}), 412)
    nadie = Respuesta()
    with pytest.raises(ValueError, match='tardó 412 s.*al menos 824'):
        llamar(nadie, argv=argv, timeout_seconds=24)
    assert nadie.peticiones == [] and lanzadas == []
    # Insistir con el mismo plazo es una decisión del modelo: pasa.
    assert llamar(SI, argv=argv, timeout_seconds=24)['exit_code'] == 0
    # Ahora la última vez fue corta: ya no se avisa.
    assert llamar(SI, argv=argv, timeout_seconds=5)['exit_code'] == 0
    assert MAX_COMMAND_TIMEOUT_SECONDS == 3600


def test_un_plazo_agotado_cuenta_como_al_menos_eso():
    estado = {}
    compilaciones.apuntar_duracion(estado, ['x'], '/', 900, agotada=True)
    compilaciones.apuntar_duracion(estado, ['x'], '/', 100, agotada=True)
    assert compilaciones.plazo_corto(estado, ['x'], '/', 24) == 900
    assert compilaciones.plazo_corto(estado, ['x'], '/', 900) is None
    assert compilaciones.plazo_corto(estado, ['otra'], '/', 1) is None
