"""Un «no» con su motivo: «no», «ahora no» y «sí, si cambias esto» llegan distintos al modelo."""
import asyncio
import io
import json

import pytest

from alfalfa.stdio import Transport, negativa, texto_de_negativa
from tests.pacai_comun import Cliente, abrir, cerrar, fin_de_herramienta, reposo
from tests.test_pacai_transporte import codigo, pedir

ARREGLO = 'Vuelve a pedirlo con 900 segundos.'


async def preguntar(respuesta):
    t = Transport(io.StringIO())
    aprobacion = t.approval('.', False)
    tarea = asyncio.create_task(aprobacion({'argv': ['touch', 'x'], 'purpose': 'p'}))
    await asyncio.sleep(0)
    ident, = t.pending
    t.receive(json.dumps(dict(respuesta, tipo='permiso', id=ident, aprobado=False)))
    with pytest.raises(ValueError) as error:
        await tarea
    return str(error.value), aprobacion, t


async def test_las_tres_negativas_de_stdio():
    texto, aprobacion, _ = await preguntar({'negativa': 'corregir', 'texto': ARREGLO})
    assert ARREGLO in texto and 'vuelve a pedir la orden' in texto and 'rechazado' not in texto
    assert aprobacion.denied == 0  # una corrección no deja el turno «bloqueado»
    texto, aprobacion, _ = await preguntar({'negativa': 'ahora_no', 'texto': 'estoy compilando'})
    assert 'ahora no' in texto and 'No es un rechazo definitivo' in texto and aprobacion.denied == 1
    texto, _, t = await preguntar({'texto': ARREGLO})
    assert texto.startswith('Comando rechazado') and ARREGLO in texto
    # Un cliente de antes: el mismo texto de siempre.
    texto, aprobacion, _ = await preguntar({})
    assert texto == 'Comando rechazado; no se ejecutó.' and aprobacion.denied == 1


def test_una_negativa_mal_formada_no_vale():
    for clase, texto in (('quizas', 'x'), ('corregir', ''), ('no', 3)):
        with pytest.raises(ValueError):
            negativa(clase, texto)
    assert negativa(None, None) is None and negativa(None, '  ') is None
    assert len(negativa('no', 'a' * 5000)[1]) == 1000
    assert 'nadie contestó' in texto_de_negativa(None, None, sin_respuesta=True)


async def test_pacai_entrega_el_motivo_que_ya_admitia_el_esquema():
    """El cliente mandaba `reason` y el transporte lo descartaba."""
    casos = (({'reason': ARREGLO}, 'Comando rechazado'),
             ({'reason': ARREGLO, 'alfalfa': {'denial': 'change'}}, 'lo acepta si cambias esto'),
             ({'reason': 'luego', 'alfalfa': {'denial': 'later'}}, 'ahora no'),
             ({}, 'Comando rechazado; no se ejecutó.'))
    for extra, espera in casos:
        c = Cliente()
        await abrir(c)
        tarea, peticion = await pedir(c)
        c.enviar('approval_result', {'decision': 'denied', **extra}, reply_to=peticion['id'])
        await reposo()
        with pytest.raises(ValueError) as error:
            await tarea
        assert espera in str(error.value) and extra.get('reason', '') in str(error.value)
        fin_de_herramienta(c, 'run_command', {'error': str(error.value)})
        await cerrar(c)
        c.comprobar()


async def test_pacai_rechaza_una_clase_desconocida_sin_resolver_la_peticion():
    c = Cliente()
    await abrir(c)
    tarea, peticion = await pedir(c)
    for malo in ({'denial': 'maybe'}, {'denial': 'change'}):
        assert codigo(c.enviar('approval_result', {'decision': 'denied', 'alfalfa': malo},
                               reply_to=peticion['id'])) == 'invalid_message'
    assert not tarea.done()
    c.enviar('approval_result', {'decision': 'approved', 'scope': 'once'}, reply_to=peticion['id'])
    await tarea
    fin_de_herramienta(c, 'run_command', {'ok': True})
    await cerrar(c)


async def test_un_permiso_caducado_deja_de_contar_si_luego_se_aprueba():
    t = Transport(io.StringIO())
    aprobacion = t.approval('.', False)
    peticion = {'argv': ['touch', 'x'], 'purpose': 'Compilar'}
    for _ in range(2):
        tarea = asyncio.create_task(aprobacion(peticion))
        await asyncio.sleep(0)
        ident, = t.pending
        t.resolve(ident, False, 'Sin respuesta a tiempo')
        with pytest.raises(ValueError, match='No es un rechazo'):
            await tarea
    assert aprobacion.denied == 1 and list(aprobacion.caducadas.values()) == ['Compilar']
    tarea = asyncio.create_task(aprobacion(peticion))
    await asyncio.sleep(0)
    ident, = t.pending
    t.receive(json.dumps({'tipo': 'permiso', 'id': ident, 'aprobado': True}))
    await tarea
    assert aprobacion.denied == 0 and aprobacion.caducadas == {}


def test_antes_de_cerrar_se_recuerda_una_vez_lo_que_caduco(tmp_path, monkeypatch):
    from tests.test_compactar_por_tarifa import Modelo, Sesion
    s = Sesion(tmp_path, monkeypatch)
    s.m.approval.caducadas['["x"]'] = 'Compilar el proyecto'
    modelo = Modelo([], tarifa=None)
    s.correr(modelo)
    assert len(modelo.payloads) == 2
    assert 'Compilar el proyecto' in modelo.payloads[1]['messages'][-1]['content']
    s.m.close()
