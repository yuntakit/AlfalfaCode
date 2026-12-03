"""Cuánto es entrada nueva, caché leída, caché escrita y salida, por petición, turno, sesión y subagente; y el
equivalente en API de un modelo de plan, que nunca es gasto."""
import io

import pytest

from alfalfa import presupuesto
from alfalfa.proveedores import openai
from alfalfa.stdio import Transport, gasto
from alfalfa.terminal import TerminalManager, texto_del_gasto
from tests.test_compactar_por_tarifa import Modelo, Sesion, leer

SOL = {'entrada': 2, 'salida': 10, 'cache_lectura': 0.1, 'cache_escritura': 2.5,
       'tramo': {'desde': 272_000, 'entrada': 4, 'salida': 15, 'cache_lectura': 0.2, 'cache_escritura': 5}}


def suma(desglose):
    return sum(desglose.get(k, 0) for k in presupuesto.CUBOS + ('sin_desglose',))


def respuesta(entrada, salida, leida=None, escrita=None):
    datos = {'prompt_eval_count': entrada, 'eval_count': salida, 'message': {'role': 'assistant', 'content': 'x'}}
    if leida is not None:
        datos['alfalfa_cache'] = leida
    if escrita is not None:
        datos['alfalfa_cache_escritura'] = escrita
    return datos


@pytest.fixture
def motor(tmp_path, monkeypatch):
    (tmp_path / 'p').mkdir()
    monkeypatch.chdir(tmp_path / 'p')
    m = TerminalManager('Haz.', home=tmp_path / 'home', transport=Transport(io.StringIO()))
    yield m.runtime()
    m.close()


def test_openai_lee_la_cache_escrita_y_distingue_el_cero_de_no_saberlo():
    """`cache.escritos` salía siempre 0: sólo se leía `cached_tokens`."""
    base = {'status': 'completed', 'output': []}
    uso = {'input_tokens': 1000, 'output_tokens': 10}
    con = openai.traducir_respuesta(dict(base, usage=dict(uso, input_tokens_details={
        'cached_tokens': 600, 'cache_write_tokens': 300})), 'm')
    assert con['alfalfa_cache'] == 600 and con['alfalfa_cache_escritura'] == 300
    cero = openai.traducir_respuesta(dict(base, usage=dict(uso, input_tokens_details={
        'cached_tokens': 0, 'cache_write_tokens': 0})), 'm')
    assert cero['alfalfa_cache_escritura'] == 0
    sin = openai.traducir_respuesta(dict(base, usage=dict(uso, input_tokens_details={'cached_tokens': 0})), 'm')
    assert 'alfalfa_cache_escritura' not in sin


def test_el_desglose_suma_siempre_el_total(motor):
    motor._record_response_usage(respuesta(1000, 50, leida=600, escrita=300), {})
    d = presupuesto.resumen_tokens(motor.task)
    assert d == {'entrada_nueva': 100, 'cache_leidos': 600, 'cache_escritos': 300, 'salida': 50}
    assert suma(d) == motor.task['total_tokens'] == 1050
    assert motor.task['tokens_peticion'] == d
    # Una petición sin el dato de escritura: el cubo queda marcado, no se da por cero.
    motor._record_response_usage(respuesta(2000, 10, leida=1500), {})
    d = presupuesto.resumen_tokens(motor.task)
    assert d['sin_medir'] == ['cache_escritos'] and d['entrada_nueva'] == 600
    assert suma(d) == motor.task['total_tokens']
    # Una respuesta sin métricas va entera a `sin_desglose`.
    motor._record_response_usage({'message': {'role': 'assistant', 'content': 'x'}}, {'a': 1})
    d = presupuesto.resumen_tokens(motor.task)
    assert d['sin_desglose'] > 0 and suma(d) == motor.task['total_tokens']


def test_una_sesion_anterior_rehace_su_desglose_y_sigue_sumando(motor):
    """Los contadores reales de 7d305eff3c004c5d: entrada y salida estaban guardadas, sin publicarse."""
    motor.task.update(total_tokens=104_519_488, tokens_entrada=104_387_536, tokens_salida=131_952,
                      cache={'leidos': 64_439_808, 'escritos': 0})
    d = presupuesto.resumen_tokens(motor.task)
    assert d == {'entrada_nueva': 39_947_728, 'cache_leidos': 64_439_808, 'salida': 131_952,
                 'sin_medir': ['cache_escritos']}
    motor._record_response_usage(respuesta(1000, 50, leida=600, escrita=300), {})
    d = presupuesto.resumen_tokens(motor.task)
    assert d['entrada_nueva'] == 39_947_828 and d['sin_medir'] == ['cache_escritos']
    assert suma(d) == motor.task['total_tokens']


def test_lo_de_un_subagente_cuenta_para_la_sesion_y_se_ve_aparte(motor):
    cuenta = motor._presupuesto()
    hijo = {'id': 'a1', 'total_tokens': 0}
    motor._record_response_usage(respuesta(1000, 50, leida=0, escrita=0), {})
    partes = {'entrada_nueva': 500, 'cache_leidos': 0, 'cache_escritos': 0, 'salida': 5}
    presupuesto.sumar_desglose(hijo, partes)
    hijo['total_tokens'] = 505
    cuenta.sumar_tokens(hijo, 505, partes)
    d = presupuesto.resumen_tokens(motor.task)
    assert motor.task['total_tokens'] == 1555 == suma(d) and d['subagentes'] == 505
    assert 'de subagentes' in presupuesto.texto_tokens(d)


def test_el_equivalente_en_api_usa_el_tramo_largo_y_no_es_gasto(motor):
    motor._referencia, motor._es_plan, motor._precio = SOL, True, None
    motor._record_response_usage(respuesta(100_000, 1000, leida=80_000, escrita=10_000), {})
    corta = (10_000 * 2 + 80_000 * 0.1 + 10_000 * 2.5 + 1000 * 10) / 1e6
    assert presupuesto.equivalente(motor.task) == {'usd': pytest.approx(corta)}
    motor._record_response_usage(respuesta(300_000, 1000, leida=280_000), {})
    larga = (20_000 * 4 + 280_000 * 0.2 + 1000 * 15) / 1e6
    # Sin el dato de la caché escrita, es un mínimo.
    assert presupuesto.equivalente(motor.task) == {'usd': pytest.approx(corta + larga), 'es_minimo': True}
    assert 'coste_usd' not in motor.task and motor._presupuesto().gastado_sesion() == 0
    assert 'al menos' in texto_del_gasto(motor.task) and 'orientativo' in texto_del_gasto(motor.task)


def test_el_turno_el_uso_y_la_lista_de_sesiones_llevan_el_desglose(tmp_path, monkeypatch):
    s = Sesion(tmp_path, monkeypatch)
    modelo = Modelo([leer()], usos=[900, 1200], tarifa=None)
    original = modelo.request()

    async def con_cache(rt, client, endpoint, payload, **k):
        r = await original(rt, client, endpoint, payload, **k)
        if 'prompt_eval_count' in r:
            r['alfalfa_cache'] = 400
        return r
    modelo.request = lambda: con_cache
    assert s.correr(modelo) == 0
    uso = s.filas('uso_sesion')[-1]
    assert suma(uso['tokens_desglose']) == uso['tokens'] and uso['tokens_desglose']['cache_leidos'] == 800
    assert uso['tokens_peticion'] == {'entrada_nueva': 800, 'cache_leidos': 400, 'salida': 10}
    turno = s.m.task['turnos'][-1]
    assert suma(turno['tokens_desglose']) == turno['tokens']
    datos = gasto(s.m.task, turno)
    assert datos['tokens_desglose_turno'] == turno['tokens_desglose'] and 'coste' not in datos
    s.m.close()
