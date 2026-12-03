"""Una sesión que espera una respuesta lo dice en su `task.json`: otra ventana puede verlo y avisar."""
import asyncio
import io
import json

from alfalfa import stdio
from alfalfa.permisos import modos
from alfalfa.stdio import Transport
from alfalfa.terminal import TerminalManager


def preparar(tmp_path, monkeypatch):
    (tmp_path / 'p').mkdir()
    monkeypatch.chdir(tmp_path / 'p')
    monkeypatch.setenv('ALFALFA_HOME', str(tmp_path / 'h'))
    monkeypatch.setattr(modos._Espera, 'RETRASO', 0.01)
    t = Transport(io.StringIO())
    return t, TerminalManager('Haz.', home=tmp_path / 'h', transport=t)


def guardada(m):
    return json.loads((m.directory / 'task.json').read_text())


async def test_mientras_espera_se_ve_desde_fuera_y_al_contestar_se_quita(tmp_path, monkeypatch):
    t, m = preparar(tmp_path, monkeypatch)
    m.task['status'] = 'running'
    peticion = {'argv': ['zsh', 'compilar.zsh'], 'purpose': 'Compilar el proyecto', 'motivo': 'salir_sandbox'}
    uno = asyncio.create_task(m.approval(peticion))
    dos = asyncio.create_task(m.approval(dict(peticion, purpose='Otra')))
    await asyncio.sleep(0.1)
    espera = guardada(m)['espera']
    assert espera['proposito'] == 'Compilar el proyecto' and espera['cuantas'] == 2 and espera['desde'] > 0
    assert guardada(m)['status'] == 'running'  # los clientes de antes leen lo mismo
    fila, = [f for f in stdio.sessions() if f['id'] == m.task['id']]
    assert fila['estado'] == 'running' and fila['te_espera']['motivo'] == 'salir_sandbox'
    for ident in list(t.pending):
        t.receive(json.dumps({'tipo': 'permiso', 'id': ident, 'aprobado': True}))
    await asyncio.gather(uno, dos)
    assert 'espera' not in guardada(m) and m.esperas == []
    m.close()


async def test_lo_que_se_concede_solo_no_escribe_nada(tmp_path, monkeypatch):
    t, m = preparar(tmp_path, monkeypatch)
    m.approval.interior = lambda args: asyncio.sleep(0)
    await m.approval({'argv': ['pwd'], 'purpose': 'x'})
    await asyncio.sleep(0.05)
    assert m.esperas == [] and 'espera' not in m.task
    m.close()


async def test_un_proceso_que_murio_esperando_no_deja_la_marca(tmp_path, monkeypatch):
    _, m = preparar(tmp_path, monkeypatch)
    ident = m.task['id']
    m.task['espera'] = {'desde': 1.0, 'proposito': 'x'}
    m.task['status'] = 'running'
    m.save()
    m.close()
    fila, = [f for f in stdio.sessions() if f['id'] == ident]
    assert fila['estado'] == 'interrupted' and 'te_espera' not in fila
    otra = TerminalManager('Sigue.', home=tmp_path / 'h', transport=Transport(io.StringIO()), resume=ident)
    assert 'espera' not in otra.task
    otra.close()
