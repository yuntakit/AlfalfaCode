"""Quién lanzó cada sesión: lo que encarga otro agente no sale como un proyecto de la persona."""
import json
import os
import subprocess
import sys
from pathlib import Path

import pytest

from alfalfa import sesiones as registro
from alfalfa.sesiones import lanzador
from alfalfa.stdio import sessions
from alfalfa.terminal import TerminalManager
from tests.test_alfalfa_sesiones import turno


@pytest.fixture
def quien(monkeypatch):
    """Cambia quién lanza este proceso, que se mira una sola vez."""
    def fijar(nombre):
        monkeypatch.setattr(lanzador, '_este', {'agente': nombre})
    return fijar


@pytest.mark.parametrize('ambiente,esperado', [
    ({}, None),
    ({'CLAUDECODE': '1'}, 'Claude Code'),
    ({'CLAUDECODE': ''}, None),
    ({'CODEX_THREAD_ID': 'abc'}, 'Codex'),
    ({'GEMINI_CLI': '1'}, 'Gemini CLI'),
    ({'AI_AGENT': 'claude-code_2-1-354_agent'}, 'Claude Code'),
    ({'AI_AGENT': 'mi-agente@3.1'}, 'mi-agente'),
    ({'AI_AGENT': '\x1b[31m\n'}, '[31m'),
    ({'AI_AGENT': '@@'}, None),
    # La terminal de Cursor y el perfil del shell de una persona no son un agente.
    ({'CURSOR_TRACE_ID': 'x', 'COPILOT_MODEL': 'gpt'}, None),
    ({'CURSOR_AGENT': '1'}, 'Cursor'),
    # La app lo dice, aunque se abriera desde la terminal de un agente; un guion puede poner su nombre.
    ({'ALFALFA_LANZADA_POR': 'persona', 'CLAUDECODE': '1'}, None),
    ({'ALFALFA_LANZADA_POR': ' Copia  nocturna\n', 'CLAUDECODE': '1'}, 'Copia nocturna'),
    # Dentro de una sesión de AlfalfaCode manda ella, aunque herede lo que dijo la app.
    ({'ALFALFA_SESION': 's1', 'ALFALFA_LANZADA_POR': 'persona', 'CLAUDECODE': '1'}, 'AlfalfaCode'),
])
def test_cada_agente_se_reconoce_por_su_entorno(ambiente, esperado):
    assert lanzador.agente(ambiente, interactiva=False) == esperado


def test_lo_que_se_escribe_en_una_terminal_es_de_la_persona():
    assert lanzador.agente({'CLAUDECODE': '1', 'AI_AGENT': 'codex'}, interactiva=True) is None


def test_lo_que_dice_la_app_no_lo_heredan_las_ordenes_de_la_sesion(monkeypatch):
    monkeypatch.setattr(lanzador, '_este', {})
    monkeypatch.setenv(lanzador.DICHO, 'persona')
    monkeypatch.setenv('CLAUDECODE', '1')
    assert lanzador.de_este_proceso() is None
    assert lanzador.DICHO not in os.environ
    assert lanzador.de_este_proceso() is None, 'se mira una vez: no cambia a mitad de la sesión'


def test_una_sesion_de_antes_solo_se_aparta_si_esta_en_una_carpeta_temporal():
    assert lanzador.de({'cwd': '/private/tmp/x/job1'}) == lanzador.SIN_NOMBRE
    assert lanzador.de({'cwd': '/private/var/folders/m7/T/x', 'meta': None}) == lanzador.SIN_NOMBRE
    assert lanzador.de({'cwd': '/Users/ana/proyecto', 'meta': {'originador': 'alfalfa'}}) is None
    assert lanzador.de({'cwd': '/Users/ana/tmp/x'}) is None and lanzador.de({}) is None
    # Con el dato guardado manda el dato, esté donde esté.
    assert lanzador.de({'cwd': '/private/tmp/x', 'meta': {'lanzador': 'persona'}}) is None
    assert lanzador.de({'cwd': '/Users/ana/x', 'meta': {'lanzador': 'Codex'}}) == 'Codex'
    assert lanzador.de({'cwd': '/Users/ana/x', 'meta': {'lanzador': 7}}) == '7'


def _fila(ident):
    return next(fila for fila in sessions() if fila['id'] == ident)


@pytest.fixture
def hogar(tmp_path, monkeypatch):
    proyecto = tmp_path / 'proyecto'
    proyecto.mkdir()
    monkeypatch.setenv('ALFALFA_HOME', str(tmp_path / 'casa'))
    monkeypatch.chdir(proyecto)
    return tmp_path / 'casa'


def _abre(ident=None):
    m = TerminalManager('Genera una imagen', resume=ident)
    try:
        return m.task['id'], m.task['meta']
    finally:
        m.close()


def test_la_sesion_deja_de_ser_del_agente_cuando_la_sigue_la_persona(hogar, quien):
    quien('Claude Code')
    ident, meta = _abre()
    assert meta['lanzador'] == 'Claude Code' and _fila(ident)['lanzada_por'] == 'Claude Code'
    # El propio agente la retoma: sigue siendo suya.
    _abre(ident)
    assert _fila(ident)['lanzada_por'] == 'Claude Code'
    quien(None)
    _, meta = _abre(ident)
    assert meta['lanzador'] == 'persona' and meta['originador'] == 'alfalfa'
    assert 'lanzada_por' not in _fila(ident)
    # Y si después entra un agente en una sesión de la persona, no se la lleva.
    quien('Codex')
    _abre(ident)
    assert 'lanzada_por' not in _fila(ident)


def test_bifurcar_da_la_nueva_a_quien_la_bifurca(hogar, quien):
    quien('Claude Code')
    m = TerminalManager('Primero.')
    try:
        turno(m, 'Primero.')
        ident = m.task['id']
    finally:
        m.close()
    quien(None)
    nueva = registro.bifurcar(hogar / 'sesiones', ident)
    assert 'lanzada_por' not in _fila(nueva) and _fila(ident)['lanzada_por'] == 'Claude Code'


def test_un_proceso_de_verdad_lo_guarda(tmp_path):
    """El motor lanzado como lo lanza un agente: sin terminal y con su variable en el entorno."""
    codigo = ('from alfalfa.sesiones import metadatos; import json; '
              'print(json.dumps(metadatos("a", ".", "ollama/x", "medium")["lanzador"]))')

    def lanza(**ambiente):
        return json.loads(subprocess.run([sys.executable, '-c', codigo], capture_output=True, text=True, check=True,
                                         stdin=subprocess.DEVNULL, cwd=Path(__file__).resolve().parent.parent,
                                         env={**os.environ, **ambiente}).stdout)
    assert lanza(CLAUDECODE='1') == 'Claude Code'
    assert lanza(CLAUDECODE='1', ALFALFA_LANZADA_POR='persona') == 'persona'
    assert lanza() == 'persona'
