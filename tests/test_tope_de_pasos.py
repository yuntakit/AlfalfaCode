"""El tope corta el turno, no la sesión; todas las peticiones al modelo se simulan."""
import asyncio
from unittest.mock import Mock

import pytest

from alfalfa import stdio
from alfalfa.proveedores.nativo.runtime import NativeRuntime
from alfalfa.terminal import TerminalManager, parser_de_la_orden
from tests.pacai_comun import Cliente
from tests.test_presupuesto import OPUS, Claude, correr, proyecto


@pytest.mark.parametrize('valor', ['0', '-1', '1001', '1.5', 'true'])
def test_cli_rechaza_topes_invalidos(valor):
    with pytest.raises(SystemExit) as error:
        parser_de_la_orden().parse_args(['--pacai', '--max-pasos', valor])
    assert error.value.code == 2


def test_aviso_y_reanudacion(tmp_path, monkeypatch):
    proyecto(tmp_path, monkeypatch)
    claude = Claude(lecturas=10, entrada=100)
    claude.instalar(monkeypatch)
    peticiones = []
    original = NativeRuntime._con_imagenes

    async def observar(self, mensajes, info):
        peticiones.append(next((m['content'] for m in mensajes if isinstance(m.get('content'), str)
                                 and m['content'].startswith('Aviso del arnés: quedan')), ''))
        return await original(self, mensajes, info)

    monkeypatch.setattr(NativeRuntime, '_con_imagenes', observar)
    hogar = tmp_path / 'home'
    m = TerminalManager('Lee los archivos.', home=hogar, model=OPUS, max_pasos=10)
    assert correr(m) == 4
    assert claude.peticiones == 10
    assert peticiones[:8] == [''] * 8
    assert 'quedan 2 pasos de 10' in peticiones[8]
    assert 'quedan 1 pasos de 10' in peticiones[9]
    assert m.task['status'] == 'pasos_agotados'
    assert '--reanudar ' + m.task['id'] in m.task['summary']
    reanudada = TerminalManager(resume=m.task['id'], home=hogar)
    assert reanudada.task['max_steps'] == 10
    assert correr(reanudada, 'Continúa el encargo original.') == 0
    assert reanudada.task['status'] == 'completed'
    assert reanudada.task['runtime_step'] == 1
    assert claude.peticiones == 11
    assert [t['estado'] for t in reanudada.task['turnos']] == ['pasos_agotados', 'completed']


@pytest.mark.asyncio
@pytest.mark.parametrize('extensiones', [('alfalfa',), ()])
async def test_pacai_cierra_y_continua_tras_el_tope(tmp_path, monkeypatch, extensiones):
    proyecto(tmp_path, monkeypatch)
    monkeypatch.setenv('ALFALFA_HOME', str(tmp_path / 'home'))
    claude = Claude(lecturas=2, entrada=100)
    claude.instalar(monkeypatch)
    c = Cliente(extensiones=extensiones)
    args = parser_de_la_orden().parse_args(['--pacai', '--max-pasos', '1', '--model', OPUS])
    loop = asyncio.get_running_loop()

    async def sin_pipe(*_):
        return Mock(), None  # Cliente inyecta las tramas directamente; no hay red ni subproceso.

    async def esperar_fines(cuantos):
        while len(c.del_agente('run_finished')) < cuantos:
            assert not motor.done(), c.log
            await asyncio.sleep(0.01)

    monkeypatch.setattr(loop, 'connect_read_pipe', sin_pipe)
    motor = asyncio.create_task(stdio.run(args, c.t))
    try:
        c.saludar()
        c.entrada('Lee archivos.')
        await asyncio.wait_for(esperar_fines(1), 10)
        assert c.del_agente('run_finished')[0]['payload']['outcome'] == 'interrupted'
        assert claude.peticiones == 1
        cierres = c.del_agente('alfalfa.closing')
        if extensiones:
            assert len(cierres) == 1
            assert cierres[0]['payload']['status'] == 'step_limit_reached'
            assert cierres[0]['payload']['exit_code'] == 4
            for valor in (True, 0, 1001, 1.0, '2', None):
                error, = c.enviar('alfalfa.set_settings', {'max_steps': valor})
                assert error['type'] == 'error' and error['payload']['code'] == 'invalid_message'
            c.enviar('alfalfa.set_settings', {'max_steps': 2})
            c.enviar('input', {'blocks': [], 'alfalfa': {'continue': True}})
        else:
            assert not cierres
            c.entrada('Continúa.')
        await asyncio.wait_for(esperar_fines(2), 10)
        assert claude.peticiones == (3 if extensiones else 2)
        assert c.del_agente('run_finished')[1]['payload']['outcome'] == ('success' if extensiones else 'interrupted')
    finally:
        c.t.stop()
        assert await asyncio.wait_for(motor, 10) == 0
    c.comprobar()
