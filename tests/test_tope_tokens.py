"""El tope y los avisos por tokens: los únicos que frenan a un modelo de plan, que no tiene precio."""
import asyncio
import io
import json
from unittest.mock import patch

import pytest

from alfalfa import presupuesto
from alfalfa.presupuesto import Presupuesto, PresupuestoAgotado, tope_de_tokens
from alfalfa.proveedores.nativo.runtime import NativeRuntime
from alfalfa.stdio import Transport, history
from alfalfa.terminal import TerminalManager
from tests.test_compactar_por_tarifa import Modelo, Sesion, leer


def correr(s, modelo, prompt='Haz tres pasos.'):
    """Como `Sesion.correr`, pero sustituye `_request`: la reserva del presupuesto va en `request`."""
    async def run():
        with patch.object(NativeRuntime, '_request', modelo.request()):
            return await s.m.run(prompt)
    return asyncio.run(asyncio.wait_for(run(), 60))


NUBE = {'capabilities': ['tools'], 'remote_host': 'https://api.openai.com',
        'model_info': {'openai.context_length': 1_050_000}}


def test_el_tope_se_escribe_como_se_dice():
    assert [tope_de_tokens(v) for v in ('50M', '1,5M', '500k', '50.000.000', 7, '0', 'no', '', None)] \
        == [50_000_000, 1_500_000, 500_000, 50_000_000, 7, None, None, None, None]
    for malo in ('mucho', '-5', 3.5, True, 'M', 'infM'):
        with pytest.raises(ValueError):
            tope_de_tokens(malo)


def test_sin_precio_avisa_a_la_mitad_y_se_pausa_al_llegar(tmp_path, monkeypatch):
    """«Con un modelo del plan y un tope de tokens pequeño, la sesión avisa a la mitad y se pausa al llegar»."""
    s = Sesion(tmp_path, monkeypatch)
    s.m.presupuesto.cambiar(tokens=1_000_000)
    modelo = Modelo([leer(), leer(), leer(), leer()], usos=[550_000, 460_000, 900, 900, 900], tarifa=None, info=NUBE)
    assert correr(s, modelo) == 1
    avisos = [f for f in s.filas('presupuesto') if f.get('aviso') == 'tokens']
    assert len(avisos) == 1 and avisos[0]['tokens'] == {'tope': 1_000_000, 'gastado': 550_010}
    textos = [f['texto'] for f in s.filas('evento') if f['rol'] == 'system' and 'tokens en esta sesión' in f['texto']]
    assert len(textos) == 1 and '55 % del tope' in textos[0] and 'no ha cambiado ningún archivo' in textos[0]
    # Dos peticiones; la tercera ya no sale.
    assert len(modelo.payloads) == 2 and s.filas('presupuesto')[-1]['agotado'] == 'tokens'
    assert s.m.task['status'] == 'blocked'
    assert '--token-budget' in s.m.task['summary'] and 'pausa' in s.m.task['summary']
    pausa, = [f['pausa'] for f in s.filas('evento') if 'pausa' in f]
    assert pausa['agotado'] == 'tokens' and pausa['gastado'] == 1_010_020 and pausa['tope'] == 1_000_000
    assert pausa['estimado'] > 0
    # Subirlo deja seguir la misma sesión.
    s.m.cambiar_presupuesto(tokens=5_000_000)
    assert correr(s, Modelo([], tarifa=None, info=NUBE), 'Sigue.') == 0
    s.m.close()


@pytest.mark.parametrize('tipo', ['tokens', 'sesion'])
def test_la_pausa_conserva_cifras_y_punto_de_reanudacion(tmp_path, monkeypatch, tipo):
    s = Sesion(tmp_path, monkeypatch)
    monkeypatch.setenv('ALFALFA_HOME', str(tmp_path / 'alfalfa'))
    m = s.m
    try:
        rt = m.runtime()
        pasos = [{'step': 'Preparar la escena', 'status': 'completed'},
                 {'step': 'Verificar la escena', 'status': 'in_progress'}]
        rt.state['plan_pasos'] = pasos
        m.plan(m.task, pasos, 'La escena abrió en el visor.')
        if tipo == 'tokens':
            m.task['total_tokens'] = 900
            m.presupuesto.cambiar(tokens=1000)
        else:
            m.task['coste_usd'] = 9.0
            m.presupuesto.cambiar(sesion=10)
        with pytest.raises(PresupuestoAgotado) as error:
            m.presupuesto.reservar('peticion', 2, tokens=150)
        m._pausa_presupuesto(error.value, rt)
        m.save()
        eventos = history(m.task['id'])['eventos']
        hito, = [f['hito'] for f in eventos if 'hito' in f]
        pausa, = [f['pausa'] for f in eventos if 'pausa' in f]
        assert hito['paso'] == 'Preparar la escena'
        assert pausa == {
            'agotado': tipo, 'tope': 1000 if tipo == 'tokens' else 10.0,
            'gastado': 900 if tipo == 'tokens' else 9.0, 'estimado': 150 if tipo == 'tokens' else 2.0,
            'hito': hito, 'pendiente': 'Verificar la escena',
        }
    finally:
        m.close()


def test_los_subagentes_cuentan_y_las_peticiones_en_marcha_reservan(tmp_path):
    cuenta = Presupuesto(tmp_path, {'id': 's', 'total_tokens': 100}, tokens=1000)
    cuenta.sumar_tokens({'id': 'a1', 'total_tokens': 700}, 700)
    assert cuenta.gastado_tokens() == 800
    cuenta.reservar('uno', tokens=150, en_dolares=False)
    with pytest.raises(PresupuestoAgotado) as error:
        cuenta.reservar('dos', tokens=100, en_dolares=False)
    assert error.value.cual == 'tokens'
    cuenta.liberar('uno')
    cuenta.reservar('dos', tokens=100, en_dolares=False)


def test_los_topes_en_dolares_siguen_sin_frenar_a_quien_no_tiene_precio(tmp_path):
    cuenta = Presupuesto(tmp_path, {'id': 's', 'coste_usd': 9.0}, sesion=5)
    cuenta.comprobar(en_dolares=False)
    with pytest.raises(PresupuestoAgotado):
        cuenta.comprobar()


def test_sin_tope_avisa_cada_diez_millones(tmp_path):
    avisos, task = [], {'id': 's', 'total_tokens': 0}
    cuenta = Presupuesto(tmp_path, task, aviso=lambda texto, datos: avisos.append(texto))
    for total in (9_000_000, 10_100_000, 12_000_000, 20_500_000, 20_600_000):
        task['total_tokens'] = total
        cuenta.sumar_tokens(task, 0)
    assert len(avisos) == 2 and 'No hay tope de tokens' in avisos[0]
    assert presupuesto.AVISO_CADA_TOKENS == 10_000_000


def test_el_protocolo_y_el_entorno_ponen_el_tope(tmp_path, monkeypatch):
    monkeypatch.setenv('ALFALFA_TOPE_TOKENS', '2M')
    (tmp_path / 'p').mkdir()
    monkeypatch.chdir(tmp_path / 'p')
    t = Transport(io.StringIO())
    m = TerminalManager('Haz.', home=tmp_path / 'h', transport=t)
    assert m.presupuesto.tokens == 2_000_000
    t.budget = m.cambiar_presupuesto
    t.receive(json.dumps({'tipo': 'presupuesto', 'tokens': 3000}))
    assert m.presupuesto.tokens == 3000 and m.presupuesto.sesion is None
    t.receive(json.dumps({'tipo': 'presupuesto', 'tokens': None}))
    assert m.presupuesto.tokens is None
    m.close()
