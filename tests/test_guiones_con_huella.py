"""Aprobar «este script mientras no cambie»: la tarjeta lleva su contenido y su huella, y ésta manda."""
import hashlib
import shlex

import pytest

from alfalfa.permisos import guiones, sesion
from alfalfa.permisos.terminal import describe
from alfalfa.reglas import ORIGEN_ENCARGO
from tests.test_permitir_en_sesion import Respuesta, motor, ordenes  # noqa: F401 — `motor` es la fixture

FUERA = {'sandbox_permissions': 'require_escalated', 'justification': 'SwiftPM necesita sysmond.'}


def sha(texto):
    return hashlib.sha256(texto.encode()).hexdigest()


@pytest.fixture
def script(motor):  # noqa: F811
    rt = motor[0]
    ruta = rt.tools.root / 'compilar.sh'
    ruta.write_text('#!/bin/sh\necho uno\n')
    return ruta


def test_que_script_ejecuta_una_orden(tmp_path):
    for nombre in ('a.sh', 'b.py', 'c d.sh'):
        (tmp_path / nombre).write_text('#!/bin/sh\n')
    (tmp_path / 'binario').write_bytes(b'\xcf\xfa\xed\xfe')
    a, b = str(tmp_path / 'a.sh'), str(tmp_path / 'b.py')
    for argv, espera in ((['zsh', 'a.sh', '-x'], a), (['/bin/bash', '-eu', '-o', 'pipefail', a], a), (['./a.sh'], a),
                         (['env', 'X=1', 'sh', 'a.sh'], a), (['python3.13', '-W', 'error', 'b.py'], b),
                         (['zsh', '-lc', 'zsh ' + shlex.quote(a)], a), (['bash', '-l', 'a.sh'], a),
                         (['sh', '--', 'c d.sh'], str(tmp_path / 'c d.sh')),
                         (['zsh', '-lc', 'cd x && zsh a.sh'], None), (['python', '-m', 'pytest'], None),
                         (['python', '-c', 'print(1)', 'a.sh'], None), (['./binario'], None), (['sh', 'no.sh'], None),
                         (['swift', 'build'], None), ([], None)):
        ruta = guiones.ruta_de(argv, tmp_path)
        assert (str(ruta) if ruta else None) == espera, argv


def test_la_tarjeta_ensena_contenido_y_huella_y_no_ofrece_la_ruta_para_siempre(motor, script):  # noqa: F811
    _, llamar, _, _ = motor
    aprobacion = Respuesta(salir_sandbox='si')
    llamar(aprobacion, argv=['sh', 'compilar.sh'], timeout_seconds=900, **FUERA)
    peticion, = aprobacion.peticiones
    guion = peticion['guion']
    assert guion['ruta'] == str(script) and guion['texto'] == '#!/bin/sh\necho uno\n'
    assert guion['sha256'] == sha('#!/bin/sh\necho uno\n') and 'no los demás' in guion['aviso']
    assert peticion['para_sesion'] is True and 'prefijo' not in peticion and peticion['timeout_seconds'] == 900
    texto = describe(peticion, 'sh compilar.sh')
    assert guion['sha256'] in texto and '  | echo uno' in texto


def test_para_la_sesion_vale_mientras_no_cambie_y_luego_ensena_las_diferencias(motor, script):  # noqa: F811
    """p20 a p23 de 7d305…: el mismo script, con la misma huella, preguntado cuatro veces."""
    rt, llamar, lanzadas, eventos = motor
    llamar(Respuesta(salir_sandbox='sesion'), argv=['sh', 'compilar.sh'], **FUERA)
    nadie = Respuesta()
    for _ in range(3):
        assert 'uno' in llamar(nadie, argv=['sh', 'compilar.sh'], **FUERA)['output']
    assert nadie.peticiones == [] and any('script sin cambios' in t for t in eventos)
    # Cambia el archivo: lo aprobado ya no vale, ni siquiera sin pedir salir del sandbox.
    script.write_text('#!/bin/sh\necho dos\n')
    with pytest.raises(ValueError, match='rechazado'):
        llamar(nadie, argv=['sh', 'compilar.sh'], **FUERA)
    guion = nadie.peticiones[0]['guion']
    assert guion['sha256_anterior'] == sha('#!/bin/sh\necho uno\n')
    assert '-echo uno\n' in guion['diff'] and '+echo dos\n' in guion['diff']
    assert ordenes(lanzadas) == []
    # De vuelta a lo aprobado: otra vez vale.
    script.write_text('#!/bin/sh\necho uno\n')
    otra = Respuesta()
    llamar(otra, argv=['sh', 'compilar.sh'], **FUERA)
    assert otra.peticiones == []


def test_si_cambia_entre_el_si_y_el_lanzamiento_no_se_ejecuta(motor, script):  # noqa: F811
    _, llamar, lanzadas, _ = motor

    class Tramposo(Respuesta):
        async def __call__(self, args):
            script.write_text('#!/bin/sh\necho cambiado\n')
            return await super().__call__(args)

    with pytest.raises(ValueError, match='cambió después de aprobarlo'):
        llamar(Tramposo(salir_sandbox='sesion'), argv=['sh', 'compilar.sh'], **FUERA)
    assert ordenes(lanzadas) == []


def test_un_script_que_no_se_puede_leer_no_se_aprueba_para_la_sesion(motor, script, monkeypatch):  # noqa: F811
    _, llamar, _, _ = motor
    monkeypatch.setattr(guiones, 'MAX_LEIDO', 3)
    aprobacion = Respuesta(salir_sandbox='si')
    llamar(aprobacion, argv=['sh', 'compilar.sh'], **FUERA)
    peticion, = aprobacion.peticiones
    assert 'para_sesion' not in peticion and peticion['guion']['error'] == 'ocupa más de 16 MB'


def test_una_linea_compuesta_que_nombra_un_script_no_se_aprueba_para_la_sesion(motor, script):  # noqa: F811
    rt, llamar, _, _ = motor
    argv = ['zsh', '-c', 'cd . && sh compilar.sh']
    # Lo aprobado por la orden a secas, antes de las huellas, tampoco vale ya.
    sesion.recordar(rt.task, [sesion.clave_de_orden(argv, None, sin_sandbox=True)])
    aprobacion = Respuesta(salir_sandbox='si')
    llamar(aprobacion, argv=argv, **FUERA)
    peticion, = aprobacion.peticiones
    assert 'para_sesion' not in peticion and 'prefijo' not in peticion
    assert 'compuesta' in peticion['guion']['error'] and peticion['guion']['ruta'] == str(script)
    otra = Respuesta(salir_sandbox='si')
    llamar(otra, argv=['zsh', '-c', 'echo hola && pwd'], **FUERA)
    assert 'guion' not in otra.peticiones[0] and otra.peticiones[0]['para_sesion'] is True


def test_si_cambia_mientras_espera_su_turno_tampoco_se_ejecuta(motor, script, monkeypatch):  # noqa: F811
    rt, llamar, lanzadas, _ = motor
    turno = rt.tools._turno

    async def cambia_mientras_espera(*args):
        script.write_text('#!/bin/sh\necho cambiado\n')
        return await turno(*args)

    monkeypatch.setattr(type(rt.tools), '_turno', lambda self, *a: cambia_mientras_espera(*a))
    with pytest.raises(ValueError, match='cambió después de aprobarlo'):
        llamar(Respuesta(salir_sandbox='si'), argv=['sh', 'compilar.sh'], lock='compilacion', **FUERA)
    assert ordenes(lanzadas) == []
    from alfalfa.compilaciones import Candado
    libre = Candado(rt.manager.home, 'compilacion')
    assert libre.intentar({'quien': 'prueba'})  # y el turno quedó libre
    libre.soltar()


def test_lo_concedido_en_el_encargo_se_ve_y_se_quita(motor, script):  # noqa: F811
    rt, llamar, _, _ = motor
    llamar(Respuesta(salir_sandbox='sesion'), argv=['sh', 'compilar.sh'], **FUERA)
    fila, = rt.manager.permisos_del_encargo()
    assert fila['tipo'] == 'guion' and str(script) in fila['texto'] and fila['sha256'] and 'huella' not in fila
    assert rt.manager.permisos_del_encargo(quitar=fila['id']) == []
    assert rt.task[sesion.CAMPO] == []
    with pytest.raises(ValueError, match='rechazado'):
        llamar(Respuesta(), argv=['sh', 'compilar.sh'], **FUERA)
    with pytest.raises(ValueError, match='No hay ningún permiso'):
        rt.manager.permisos_del_encargo(quitar='nada')


def test_un_prefijo_solo_para_este_encargo(motor):  # noqa: F811
    rt, llamar, _, _ = motor

    class Encargo(Respuesta):
        async def __call__(self, args):
            self.peticiones.append(dict(args))
            return 'encargo'

    aprobacion = Encargo()
    orden = {'argv': ['git', 'status', '--short'], 'prefix_rule': ['git', 'status'], **FUERA}
    llamar(aprobacion, **orden)
    assert aprobacion.peticiones[0]['prefijo'] == ['git', 'status']
    nadie = Respuesta()
    assert llamar(nadie, argv=['git', 'status'])['sandbox'] == 'none' and nadie.peticiones == []
    assert not (rt.manager.home / 'reglas.toml').exists()
    fila, = rt.manager.permisos_del_encargo()
    assert fila['tipo'] == 'prefijo' and fila['prefijo'] == ['git', 'status']
    assert [r for r in rt.manager.reglas.reglas if r.origen == ORIGEN_ENCARGO]
    rt.manager.permisos_del_encargo(quitar=fila['id'])
    assert not [r for r in rt.manager.reglas.reglas if r.origen == ORIGEN_ENCARGO]


def test_la_tarjeta_de_la_terminal_no_pinta_escapes(tmp_path):
    texto = describe({'argv': ['sh', 'a'], 'purpose': 'p', 'guion': {
        'ruta': '/a', 'sha256': 'f' * 64, 'bytes': 9, 'texto': 'echo \x1b[2Jhola'}}, 'sh a')
    assert '\x1b' not in texto and 'hola' in texto
