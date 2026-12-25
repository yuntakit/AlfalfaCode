"""Una sesión `claude-code/…`: la lleva la CLI de Claude Code (aquí simulada, tests/claude_simulado.py)."""
import asyncio
import io
import json
import os
import subprocess
import sys
from pathlib import Path

import pytest

from alfalfa import proveedores
from alfalfa import sesiones as registro
from alfalfa.claude_code import puente
from alfalfa.claude_code.herramientas import argv_de, traducir
from alfalfa.permisos.rutas import carpeta_de_claves
from alfalfa.proveedores import claude_code
from alfalfa.proveedores.nativo.runtime import NativeRuntime
from alfalfa.stdio import Transport
from alfalfa.terminal import TerminalManager
from tests.test_alfalfa_hooks import llamada
from tests.test_subagentes import Guion, resultados


class Cliente(Transport):
    """La app: guarda los eventos y contesta los permisos con `respuesta` (None: no contesta)."""

    def __init__(self, respuesta=True):
        super().__init__(io.StringIO())
        self.eventos, self.respuesta = [], respuesta

    def emit(self, tipo, **campos):
        self.eventos.append((tipo, campos))
        if tipo == 'permiso' and self.respuesta is not None:
            asyncio.get_running_loop().call_soon(self.resolve, campos['id'], self.respuesta, 'prueba')

    def de(self, tipo):
        return [c for t, c in self.eventos if t == tipo]

    def textos(self, rol):
        return [c['texto'] for c in self.de('evento') if c['rol'] == rol]


class Escena:
    def __init__(self, tmp_path, monkeypatch):
        self.raiz, self.hogar = (tmp_path / 'proyecto').resolve(), tmp_path / 'alfalfa'
        self.raiz.mkdir()
        self.hogar.mkdir()
        subprocess.run(['git', 'init', '-q'], cwd=self.raiz, check=True)
        monkeypatch.chdir(self.raiz)
        cli = tmp_path / 'claude'
        cli.write_text('#!/bin/sh\nexec "' + sys.executable + '" "'
                       + str(Path(__file__).with_name('claude_simulado.py')) + '" "$@"\n')
        cli.chmod(0o755)
        self.guion, self.apuntes = tmp_path / 'guion.json', tmp_path / 'registro.jsonl'
        monkeypatch.setenv('ALFALFA_CLAUDE_CODE', str(cli))
        monkeypatch.setenv('CLAUDE_GUION', str(self.guion))
        monkeypatch.setenv('CLAUDE_REGISTRO', str(self.apuntes))
        self.abiertas = []

    def sesion(self, *turnos, respuesta=True, **opciones):
        self.guion.write_text(json.dumps(turnos))
        self.cliente = Cliente(respuesta)
        opciones.setdefault('model', None if opciones.get('resume') else 'claude-code/opus')
        m = TerminalManager('inicio', home=self.hogar, transport=self.cliente, **opciones)
        self.abiertas.append(m)
        return m

    def recibido(self, que):
        return [f[que] for f in map(json.loads, self.apuntes.read_text().splitlines()) if que in f]

    def respuestas(self):
        return [e['response']['response'] for e in self.recibido('entrada') if e['type'] == 'control_response']

    def mensajes(self):
        return [''.join(b.get('text', '') for b in e['message']['content'])
                if isinstance(e['message']['content'], list) else e['message']['content']
                for e in self.recibido('entrada') if e['type'] == 'user']


@pytest.fixture
def escena(tmp_path, monkeypatch):
    e = Escena(tmp_path, monkeypatch)
    yield e
    for m in e.abiertas:
        m.close()


def orden(texto, **extra):
    return {'llama': 'Bash', 'entrada': {'command': texto, 'description': 'Una orden', **extra}}


def correr(m, texto='haz algo'):
    return asyncio.run(m.run(texto))


def test_el_modelo_elige_el_motor_y_sale_en_la_lista(escena, monkeypatch):
    assert proveedores.separar('claude-code/opus') == ('claude-code', 'opus')
    assert 'claude-code/opus' in [f['name'] for f in proveedores.obtener('claude-code').modelos()]
    monkeypatch.setenv('ALFALFA_CLAUDE_CODE', '0')
    assert not proveedores.obtener('claude-code').configurado()
    m = escena.sesion([])
    assert correr(m) == 1 and 'No se encontró Claude Code' in m.task['summary']


def test_un_turno_ensena_texto_herramientas_y_cambios(escena):
    destino = escena.raiz / 'nuevo.txt'
    m = escena.sesion([{'texto': 'Voy.'},
                       {'llama': 'Write', 'entrada': {'file_path': str(destino), 'content': 'uno\n'},
                        'escribe': [str(destino), 'uno\n']},
                       orden('ls | head -1'), {'texto': 'Hecho.'}])
    assert correr(m) == 0
    assert escena.cliente.textos('agent') == ['Voy.', 'Hecho.']
    fases = [(c['herramienta']['nombre'], c['herramienta']['fase']) for c in escena.cliente.de('evento')
             if 'herramienta' in c]
    assert fases == [('write_file', 'inicio'), ('write_file', 'fin'), ('run_command', 'inicio'),
                     ('run_command', 'fin')]
    assert next(c['herramienta']['orden'] for c in escena.cliente.de('evento')
                if c.get('herramienta', {}).get('orden')) == 'ls | head -1'
    assert not escena.cliente.de('permiso')  # Auto: dentro del proyecto y del sandbox no pregunta
    assert [c['path'] for c in m.task['runtime_changes']] == ['nuevo.txt']
    argv = escena.recibido('argv')[0]
    ajustes = json.loads(argv[argv.index('--settings') + 1])
    assert {'Bash', 'Edit', 'Write'} <= set(ajustes['permissions']['ask'])
    archivos = ajustes['sandbox'].pop('filesystem', None)
    assert ajustes['sandbox'] == {'enabled': True, 'autoAllowBashIfSandboxed': False, 'failIfUnavailable': True}
    if sys.platform == 'darwin':
        # Ni las órdenes de su sandbox ni sus herramientas leen las claves de los proveedores.
        claves = str(carpeta_de_claves())
        assert archivos == {'denyRead': [claves], 'denyWrite': [claves]}
        assert ajustes['permissions']['deny'] == ['Read(/' + claves + '/**)', 'Edit(/' + claves + '/**)']
    assert argv[argv.index('--setting-sources') + 1] == 'user' and '--strict-mcp-config' in argv
    assert argv[argv.index('--model') + 1] == 'opus'


def test_sus_tareas_son_el_plan_y_sus_ediciones_traen_las_dos_versiones(escena):
    destino = escena.raiz / 'notas.txt'
    destino.write_text('antes\n')
    m = escena.sesion([
        {'llama': 'TaskCreate', 'entrada': {'subject': 'Cambiar las notas', 'description': 'x'},
         'resultado': 'Task #1 created successfully: Cambiar las notas'},
        {'llama': 'TaskUpdate', 'entrada': {'taskId': '1', 'status': 'in_progress'}, 'resultado': 'Updated task #1'},
        {'llama': 'Write', 'entrada': {'file_path': str(destino), 'content': 'después\n'},
         'escribe': [str(destino), 'después\n']}, {'texto': 'Hecho.'}])
    assert correr(m) == 0
    assert [c['pasos'] for c in escena.cliente.de('plan')] == [
        [{'paso': 'Cambiar las notas', 'estado': 'pending'}], [{'paso': 'Cambiar las notas', 'estado': 'in_progress'}]]
    fines = {c['herramienta']['nombre']: c['texto'].split('\n', 1) for c in escena.cliente.de('evento')
             if c.get('herramienta', {}).get('fase') == 'fin'}
    assert json.loads(fines['update_plan'][1])['plan'] == '[>] Cambiar las notas'
    version = json.loads(fines['write_file'][1])
    carpeta = m.directory / 'native' / m.task['id']
    assert version['path'] == 'notas.txt'
    assert [(carpeta / ('before-' + version[k])).read_text() for k in ('before', 'after')] == ['antes\n', 'después\n']


def test_el_segundo_turno_reanuda_y_solo_suma_lo_nuevo(escena):
    m = escena.sesion([{'texto': 'uno'}], [{'texto': 'dos'}])
    correr(m, 'primero')
    assert m.task['total_tokens'] == 115
    correr(m, 'segundo')
    primero, segundo = escena.recibido('argv')
    assert '--resume' not in primero and segundo[segundo.index('--resume') + 1].startswith('11111111')
    assert escena.mensajes() == ['primero', 'segundo']
    # La CLI dio 230 tokens y 0,02 $ acumulados. Con una suscripción no es gasto, sólo equivalente.
    assert m.task['total_tokens'] == 230 and 'coste_usd' not in m.task
    assert m.task['equivalente_api_usd'] == pytest.approx(0.02)
    assert (m.task['context_tokens'], m.task['context_limit']) == (115, 200000)


def test_con_clave_de_api_cuenta_para_el_presupuesto(escena, monkeypatch):
    monkeypatch.setenv('CLAUDE_FUENTE', 'ANTHROPIC_API_KEY')
    m = escena.sesion([{'texto': 'uno'}], [{'texto': 'dos'}], [], budget=0.015)
    correr(m)
    assert m.task['coste_usd'] == pytest.approx(0.01)
    correr(m)
    argv = escena.recibido('argv')[1]
    assert float(argv[argv.index('--max-budget-usd') + 1]) == pytest.approx(0.005)
    assert correr(m) == 1 and m.task['status'] == 'blocked' and len(escena.recibido('argv')) == 2


@pytest.mark.parametrize(('modo', 'texto', 'extra', 'motivos'), [
    ('auto', 'ls', {}, None),
    ('auto', 'rm -rf cosas', {}, ['peligroso']),
    ('auto', 'touch x', {'dangerouslyDisableSandbox': True}, ['salir_sandbox']),
    ('turbo', 'rm -rf cosas', {}, None),
    ('turbo', 'rm -rf ../cosas', {}, ['peligroso']),
    ('manual', 'git status', {}, None),
    ('manual', 'git status && touch x', {}, ['modo']),
    ('ediciones', 'make', {}, ['modo']),
])
def test_las_ordenes_siguen_el_modo(escena, modo, texto, extra, motivos):
    m = escena.sesion([orden(texto, **extra)], respuesta=False, mode=modo)
    correr(m)
    assert [p['motivos'] for p in escena.cliente.de('permiso')] == ([motivos] if motivos else [])
    assert escena.respuestas()[0]['behavior'] == ('deny' if motivos else 'allow')


@pytest.mark.parametrize('texto', ['git push', 'X=1 git push', 'true; git push', 'eval "git push"',
                                   'if true; then git push; fi', 'exec git push', 'echo a\nexec git push'])
def test_una_regla_prohibida_manda_tambien_al_omitir_permisos(escena, texto):
    (escena.hogar / 'reglas.toml').write_text('[[regla]]\npatron = ["git", "push"]\ndecision = "prohibida"\n')
    m = escena.sesion([orden(texto)], mode='omitir')
    correr(m)
    assert escena.respuestas()[0]['behavior'] == 'deny' and not escena.cliente.de('permiso')


@pytest.mark.parametrize(('modo', 'ruta', 'pregunta'), [
    ('auto', 'a.txt', False), ('manual', 'a.txt', True), ('auto', '../fuera.txt', True), ('auto', '.env', True)])
def test_las_ediciones_preguntan_en_manual_fuera_y_en_lo_delicado(escena, modo, ruta, pregunta):
    m = escena.sesion([{'llama': 'Edit', 'entrada': {'file_path': str(escena.raiz / ruta), 'old_string': 'a',
                                                     'new_string': 'b'}}], respuesta=False, mode=modo)
    correr(m)
    permisos = escena.cliente.de('permiso')
    assert bool(permisos) is pregunta
    if pregunta:
        assert permisos[0]['motivos'] == ['edicion'] and '+b' in permisos[0]['diff']


def test_la_red_se_pregunta_por_dominio(escena):
    m = escena.sesion([orden('curl https://example.com'),
                       {'pregunta': 'SandboxNetworkAccess', 'entrada': {'host': 'example.com'}}], respuesta=False)
    correr(m)
    permiso = escena.cliente.de('permiso')[0]
    assert permiso['motivos'] == ['red'] and permiso['sitio']['origen'] == 'example.com'
    assert [r['behavior'] for r in escena.respuestas()] == ['allow', 'deny']


@pytest.mark.parametrize('opciones', [{'mode': 'plan'}, {'read_only': True}])
def test_solo_lectura_retira_y_niega_lo_que_cambia(escena, opciones):
    m = escena.sesion([orden('touch x')], **opciones)
    correr(m)
    argv = escena.recibido('argv')[0]
    assert {'Bash', 'Edit', 'Write', 'NotebookEdit'} <= set(argv[argv.index('--disallowedTools') + 1].split(','))
    assert escena.respuestas()[0]['behavior'] == 'deny'


def test_una_peticion_desconocida_no_se_concede(escena):
    m = escena.sesion([{'pregunta': 'CronCreate', 'entrada': {}}])
    correr(m)
    assert escena.respuestas()[0]['behavior'] == 'deny' and not escena.cliente.de('permiso')


def test_sin_sesion_iniciada_dice_como_entrar(escena):
    m = escena.sesion([{'evento': {'type': 'assistant', 'error': 'authentication_failed', 'message': {
        'model': '<synthetic>', 'content': [{'type': 'text', 'text': 'Failed to authenticate'}]}}},
        {'fin': {'is_error': True, 'result': 'Failed to authenticate'}}])
    assert correr(m) == 1
    assert m.task['summary'] == claude_code.SIN_SESION and escena.cliente.textos('agent') == []


def test_si_la_cli_muere_se_cuenta_por_que(escena):
    m = escena.sesion([{'muere': 'algo se rompió'}])
    assert correr(m) == 1 and 'algo se rompió' in m.task['summary']


def test_detener_corta_y_el_siguiente_turno_sigue(escena):
    m = escena.sesion([{'texto': 'Empiezo'}, {'espera': True}], [{'texto': 'Sigo'}])

    async def cortar():
        tarea = asyncio.ensure_future(m.run('largo'))
        while not escena.cliente.textos('agent'):
            await asyncio.sleep(0.02)
        tarea.cancel()
        return await tarea
    assert asyncio.run(cortar()) == 130 and m.task['status'] == 'interrupted'
    assert m.task['total_tokens'] == 115
    assert correr(m) == 0 and '--resume' in escena.recibido('argv')[1]


def test_redirigir_manda_el_mensaje_en_el_mismo_turno(escena):
    m = escena.sesion([{'texto': 'Empiezo'}, {'espera': True}], [{'texto': 'Cambio'}])

    async def redirigir():
        tarea = asyncio.ensure_future(m.run('largo'))
        while not escena.cliente.textos('agent'):
            await asyncio.sleep(0.02)
        m.transport.message('mejor esto')
        m.transport.redireccion.set()
        return await tarea
    assert asyncio.run(redirigir()) == 0
    assert escena.mensajes() == ['largo', 'mejor esto'] and len(escena.recibido('argv')) == 1
    assert escena.cliente.textos('agent') == ['Empiezo', 'Cambio']


def test_una_bifurcacion_empieza_otra_conversacion_con_lo_hablado(escena):
    m = escena.sesion([{'texto': 'respuesta uno'}], [{'texto': 'respuesta dos'}])
    correr(m, 'primero')
    correr(m, 'segundo')
    m.close()
    nueva = registro.bifurcar(escena.hogar / 'sesiones', m.task['id'], m.task['turnos'][0]['id'])
    (escena.guion.parent / 'guion.json.turno').unlink()
    otra = escena.sesion([{'texto': 'tres'}], resume=nueva)
    correr(otra, 'tercero')
    assert '--resume' not in escena.recibido('argv')[-1]
    ultimo = escena.mensajes()[-1]
    assert 'respuesta uno' in ultimo and 'respuesta dos' not in ultimo and ultimo.endswith('tercero')


def test_si_la_cli_perdio_la_conversacion_empieza_otra(escena):
    m = escena.sesion([{'texto': 'uno'}], [{'muere': 'No conversation found with session ID: x'}], [{'texto': 'tres'}])
    correr(m, 'primero')
    assert correr(m, 'segundo') == 0
    assert '--resume' not in escena.recibido('argv')[2] and 'primero' in escena.mensajes()[2]
    assert [x['content'] for x in m.runtime().state['messages'] if x['role'] == 'user'] == ['primero', 'segundo']


def test_compactar_usa_la_de_claude_code(escena):
    resumen = 'This session is being continued from a previous conversation. Se habló de peras.'
    m = escena.sesion([{'texto': 'uno'}], [
        {'evento': {'type': 'system', 'subtype': 'compact_boundary',
                    'compact_metadata': {'trigger': 'manual', 'pre_tokens': 900, 'post_tokens': 90}}},
        {'evento': {'type': 'user', 'message': {'content': resumen}}}])
    correr(m)
    assert asyncio.run(m.compact_now('conserva las peras')) is True
    assert escena.mensajes()[-1] == '/compact conserva las peras'
    assert 'peras' in m.runtime().state['checkpoint']['text']
    assert escena.cliente.textos('agent') == ['uno']


def test_no_sirve_para_la_lluvia_ni_consultas(escena):
    with pytest.raises(ValueError, match='Claude Code sólo lleva sesiones'):
        escena.sesion([], lluvia_limite=4)
    with pytest.raises(ValueError, match='lleva sesiones enteras'):
        proveedores.obtener('claude-code').cliente(5)


def test_no_recibe_otras_claves_del_usuario(escena, monkeypatch):
    monkeypatch.setenv('OPENAI_API_KEY', 'sk-otra-clave-0123456789')
    monkeypatch.setenv('CLAUDECODE', '1')
    correr(escena.sesion([{'texto': 'uno'}]))
    entorno = escena.recibido('entorno')[0]
    assert 'OPENAI_API_KEY' not in entorno and 'CLAUDECODE' not in entorno and 'PATH' in entorno


def test_traduccion_de_nombres(tmp_path):
    assert argv_de('git status') == ['git', 'status']
    assert argv_de('A=1 git push')[:2] == ['bash', '-lc']
    raiz = os.path.realpath(tmp_path)
    assert traducir('Read', {'file_path': raiz + '/a/b.py', 'limit': 3}, raiz) == (
        'read_file', {'path': 'a/b.py', 'limit': 3})
    assert traducir('Read', {'file_path': '/etc/hosts'}, '/usr')[1]['path'].startswith('/')
    assert traducir('Skill', {'skill': 'x'}, raiz) == ('Skill', {'skill': 'x'})


# MARK: - Subagente de otro modelo

def con_principal(m, monkeypatch, *pasos):
    """Corre un turno de un modelo nativo que sigue `pasos`; devuelve lo que recibió de sus herramientas."""
    guion = Guion(pasos, {})
    monkeypatch.setattr(NativeRuntime, 'request', guion.request())
    codigo = asyncio.run(asyncio.wait_for(m.run('Encárgaselo a Claude Code'), 40))
    return codigo, resultados(guion.payloads['principal'][-1])


def lanza(mensaje='Haz tu parte', **extra):
    return llamada('spawn_agent', dict(message=mensaje, description='Parte', model='claude-code/opus', **extra))


FIN = {'role': 'assistant', 'content': 'Recibido.'}


def test_otro_modelo_le_encarga_una_tarea_y_recibe_su_informe(escena, monkeypatch):
    destino = escena.raiz / 'suyo.txt'
    m = escena.sesion([{'texto': 'Voy.'}, {'llama': 'Write', 'entrada': {'file_path': str(destino), 'content': 'x\n'},
                                          'escribe': [str(destino), 'x\n']}, {'texto': 'Informe final.'}],
                      model='glm:cloud')
    codigo, (informe,) = con_principal(m, monkeypatch, lanza(), FIN)
    assert codigo == 0 and informe['status'] == 'terminado' and informe['result'] == 'Informe final.'
    assert destino.exists() and escena.mensajes() == ['Haz tu parte']
    # Sus pasos van a su panel, no a la conversación principal.
    assert escena.cliente.textos('agent') == ['Recibido.']
    assert 'Informe final.' in [c['texto'] for c in escena.cliente.de('subagente_evento')]
    fila = m.subagentes.lista()[0]
    assert (fila['modelo'], fila['pasos'], fila['tokens']) == ('claude-code/opus', 1, 115)
    assert m.task['tokens_subagentes'] == 115 and m.task['equivalente_api_usd'] == pytest.approx(0.01)
    argv = escena.recibido('argv')[0]
    assert {'Task', 'Agent'} <= set(argv[argv.index('--disallowedTools') + 1].split(','))
    assert 'Eres un subagente' in argv[argv.index('--append-system-prompt') + 1]


def test_su_tarjeta_dice_quien_pide_y_el_no_del_usuario_vale(escena, monkeypatch):
    m = escena.sesion([orden('make'), {'texto': 'No pude.'}], model='glm:cloud', mode='manual', respuesta=False)
    con_principal(m, monkeypatch, lanza(), FIN)
    permiso, = escena.cliente.de('permiso')
    assert permiso['proposito'].startswith('Subagente a1 «Parte»')
    assert escena.respuestas()[0]['behavior'] == 'deny'


def test_un_explorador_solo_lee(escena, monkeypatch):
    m = escena.sesion([orden('touch x'), {'texto': 'Leído.'}], model='glm:cloud')
    con_principal(m, monkeypatch, lanza(agent_type='explorador'), FIN)
    argv = escena.recibido('argv')[0]
    fuera = set(argv[argv.index('--disallowedTools') + 1].split(','))
    assert {'Bash', 'Edit', 'Write', 'NotebookEdit'} <= fuera and 'Read' not in fuera
    assert escena.respuestas()[0]['behavior'] == 'deny' and not escena.cliente.de('permiso')


def test_las_herramientas_de_un_tipo_propio_tambien_lo_limitan(escena, monkeypatch):
    (escena.hogar / 'agents').mkdir()
    (escena.hogar / 'agents' / 'editor.md').write_text(
        '---\nname: editor\ntools: Read, Edit\nmodel: claude-code/haiku\n---\nSólo corriges erratas.')
    m = escena.sesion([orden('ls'), {'texto': 'Ya.'}], model='glm:cloud')
    con_principal(m, monkeypatch, llamada('spawn_agent', {'message': 'Corrige', 'agent_type': 'editor'}), FIN)
    argv = escena.recibido('argv')[0]
    fuera = set(argv[argv.index('--disallowedTools') + 1].split(','))
    assert {'Bash', 'Write', 'Grep'} <= fuera and not {'Read', 'Edit'} & fuera
    assert argv[argv.index('--model') + 1] == 'haiku'
    assert 'Sólo corriges erratas.' in argv[argv.index('--append-system-prompt') + 1]
    assert escena.respuestas()[0]['behavior'] == 'deny'


def test_seguir_la_conversacion_con_send_input(escena, monkeypatch):
    m = escena.sesion([{'texto': 'Uno.'}], [{'texto': 'Dos.'}], model='glm:cloud')
    _, (uno, dos) = con_principal(m, monkeypatch, lanza(), llamada('send_input', {'agent': 'a1', 'message': 'Sigue'}),
                                  FIN)
    assert (uno['result'], dos['result']) == ('Uno.', 'Dos.')
    assert '--resume' in escena.recibido('argv')[1] and escena.mensajes() == ['Haz tu parte', 'Sigue']


def test_un_mensaje_mientras_trabaja_entra_al_acabar_lo_que_hace(escena, monkeypatch):
    m = escena.sesion([orden('make'), {'texto': 'Uno.'}], [{'texto': 'Dos.'}], model='glm:cloud', mode='manual',
                      respuesta=None)

    async def escribir(_):
        while not escena.cliente.pending:   # Claude Code espera el permiso de `make`
            await asyncio.sleep(0.02)
        return llamada('send_input', {'agent': 'a1', 'message': 'Mira también esto'})

    async def esperar(_):
        for ident in list(escena.cliente.pending):
            escena.cliente.resolve(ident, True, 'prueba')
        return llamada('wait_agent', {'agents': ['a1']})
    _, vistos = con_principal(m, monkeypatch, lanza(background=True), escribir, esperar, FIN)
    assert vistos[1]['note'] == 'Lo leerá al acabar lo que hace ahora.'
    assert vistos[2]['agents'][0]['result'] == 'Dos.'
    assert escena.mensajes()[1] == 'Mensaje del agente principal: Mira también esto'
    assert len(escena.recibido('argv')) == 1


def test_con_fork_context_recibe_lo_hablado(escena, monkeypatch):
    m = escena.sesion([{'texto': 'Ya.'}], model='glm:cloud')
    con_principal(m, monkeypatch, lanza(fork_context=True), FIN)
    assert 'Encárgaselo a Claude Code' in escena.mensajes()[0] and escena.mensajes()[0].endswith('Haz tu parte')


def test_cerrarlo_detiene_su_proceso(escena, monkeypatch):
    m = escena.sesion([{'texto': 'Empiezo'}, {'espera': True}], model='glm:cloud')

    async def cerrar(_):
        while not m.subagentes.agentes['a1'].actividad.startswith('Empiezo'):
            await asyncio.sleep(0.02)
        return llamada('close_agent', {'agent': 'a1'})
    codigo, vistos = con_principal(m, monkeypatch, lanza(background=True), cerrar, FIN)
    assert codigo == 0 and vistos[1]['status'] == 'cerrado'
    assert m.subagentes.agentes['a1'].rt.state['claude_code']['usado']['salida'] == 5   # se apuntó su gasto


def test_sin_la_cli_no_se_lanza_ni_se_ofrece(escena, monkeypatch):
    m = escena.sesion([], model='glm:cloud')
    assert 'claude-code/default' in m.runtime().manual('glm')
    monkeypatch.setenv('ALFALFA_CLAUDE_CODE', '0')
    assert 'claude-code/default' not in m.runtime().manual('glm')
    _, (fallo,) = con_principal(m, monkeypatch, lanza(), FIN)
    assert 'No se encontró Claude Code' in fallo['error'] and not m.subagentes.agentes


# MARK: - Claude Code encarga a otros modelos

def encarga(mensaje='Busca los usos', modelo='glm:cloud', **extra):
    return {'mcp': 'spawn_agent', 'entrada': dict(message=mensaje, description='Buscar', model=modelo, **extra)}


def con_otros(m, monkeypatch, **por_agente):
    guion = Guion([], por_agente)
    monkeypatch.setattr(NativeRuntime, 'request', guion.request())
    return asyncio.run(asyncio.wait_for(m.run('Repártelo'), 40)), guion


def informes(escena):
    """Lo que devolvió cada herramienta de AlfalfaCode."""
    return [json.loads(r['mcp_response']['result']['content'][0]['text']) for r in escena.respuestas()
            if 'mcp_response' in r]


def dice(texto):
    return {'role': 'assistant', 'content': texto}


def test_encarga_a_otro_modelo_y_recibe_su_informe(escena, monkeypatch):
    m = escena.sesion([encarga(), {'texto': 'Hecho con su ayuda.'}])
    codigo, guion = con_otros(m, monkeypatch, a1=[dice('Hay 3 usos.')])
    assert codigo == 0
    assert [(i['status'], i['result']) for i in informes(escena)] == [('terminado', 'Hay 3 usos.')]
    assert guion.payloads['a1'][0]['model'] == 'glm:cloud' and not escena.cliente.de('permiso')
    # La app lo ve como un spawn_agent cualquiera y suma su gasto.
    nombres = [c['herramienta']['nombre'] for c in escena.cliente.de('evento') if 'herramienta' in c]
    assert nombres == ['spawn_agent', 'spawn_agent'] and m.subagentes.lista()[0]['modelo'] == 'glm:cloud'
    assert m.task['tokens_subagentes'] == 910 and m.task['total_tokens'] == 910 + 115
    argv = escena.recibido('argv')[0]
    assert json.loads(argv[argv.index('--mcp-config') + 1]) == {
        'mcpServers': {'alfalfa': {'type': 'sdk', 'name': 'alfalfa'}}}


def test_el_otro_modelo_pide_sus_propios_permisos(escena, monkeypatch):
    m = escena.sesion([encarga(), {'texto': 'Vale.'}], mode='manual', respuesta=False)
    con_otros(m, monkeypatch, a1=[llamada('write_file', {'path': 'x.txt', 'content': 'x', 'expected_sha256': 'NEW'}),
                                  dice('No me dejaron.')])
    permiso, = escena.cliente.de('permiso')
    assert permiso['proposito'].startswith('Subagente a1') and not (escena.raiz / 'x.txt').exists()


def test_el_turno_espera_los_informes_que_faltan(escena, monkeypatch):
    async def lento(_):
        await asyncio.sleep(0.3)
        return dice('Informe tardío.')
    m = escena.sesion([encarga(background=True), {'texto': 'Lancé a otro.'}], [{'texto': 'Ya con su informe.'}])
    codigo, _ = con_otros(m, monkeypatch, a1=[lento])
    assert codigo == 0 and escena.cliente.textos('agent') == ['Lancé a otro.', 'Ya con su informe.']
    assert 'Informe tardío.' in escena.mensajes()[1] and len(escena.recibido('argv')) == 1
    assert m.task['summary'] == 'Ya con su informe.' and not m.subagentes.pendientes()


def test_redirigir_mientras_espera_a_los_otros(escena, monkeypatch):
    async def eterno(_):
        await asyncio.sleep(30)
    m = escena.sesion([encarga(background=True), {'texto': 'Espero.'}],
                      [{'mcp': 'close_agent', 'entrada': {'agent': 'a1'}}, {'texto': 'Lo dejé.'}])
    guion = Guion([], {'a1': [eterno]})
    monkeypatch.setattr(NativeRuntime, 'request', guion.request())

    async def correr_y_escribir():
        tarea = asyncio.ensure_future(m.run('Repártelo'))
        while not any('Esperando a que terminen' in t for t in escena.cliente.textos('system')):
            await asyncio.sleep(0.02)
        m.transport.message('déjalo ya')
        m.transport.redireccion.set()
        return await asyncio.wait_for(tarea, 20)
    assert asyncio.run(correr_y_escribir()) == 0
    assert 'déjalo ya' in escena.mensajes()[1] and escena.cliente.textos('agent') == ['Espero.', 'Lo dejé.']


def test_detener_para_tambien_al_otro_modelo(escena, monkeypatch):
    async def eterno(_):
        await asyncio.sleep(30)
    m = escena.sesion([encarga(), {'texto': 'no llega'}])
    guion = Guion([], {'a1': [eterno]})
    monkeypatch.setattr(NativeRuntime, 'request', guion.request())

    async def cortar():
        tarea = asyncio.ensure_future(m.run('Repártelo'))
        while 'a1' not in guion.payloads:
            await asyncio.sleep(0.02)
        tarea.cancel()
        return await asyncio.wait_for(tarea, 20)
    assert asyncio.run(cortar()) == 130 and not m.subagentes.vivos()


def test_necesita_un_modelo_que_se_pueda_usar(escena, monkeypatch):
    sin_modelo = {'mcp': 'spawn_agent', 'entrada': {'message': 'x'}}
    m = escena.sesion([sin_modelo, encarga(modelo='openai/gpt-6-luna'), {'texto': 'No se pudo.'}])
    con_otros(m, monkeypatch)
    sin, falta = informes(escena)
    assert 'list_agents' in sin['error'] and 'OpenAI' in falta['error'] and not m.subagentes.agentes


def test_list_agents_da_los_modelos_y_aparta_los_gratis(escena, monkeypatch):
    monkeypatch.setattr(proveedores, 'listar_modelos', lambda: ([
        {'name': 'openai/otro', 'recomendado': False}, {'name': 'openai/bueno'}, {'name': 'x/gratis', 'gratis': True},
        {'name': 'y/sin', 'falta_clave': 'Y'}, {'name': 'claude-code/opus'}, {'name': 'nomic-embed'}], {}))
    m = escena.sesion([{'mcp': 'list_agents', 'entrada': {}}, {'texto': 'Ya.'}])
    con_otros(m, monkeypatch)
    datos, = informes(escena)
    assert datos['models'] == ['openai/bueno', 'openai/otro']
    assert datos['free_models_that_may_train_on_your_data'] == ['x/gratis']


def test_como_subagente_no_encarga_a_otros(escena, monkeypatch):
    m = escena.sesion([encarga(), {'texto': 'Solo.'}], model='deepseek:cloud')
    con_principal(m, monkeypatch, lanza(), FIN)
    argv = escena.recibido('argv')[0]
    assert json.loads(argv[argv.index('--mcp-config') + 1]) == {'mcpServers': {}}
    assert escena.respuestas()[0]['behavior'] == 'deny' and list(m.subagentes.agentes) == ['a1']


def test_el_puente_habla_mcp(escena):
    rt = escena.sesion([]).runtime()

    def pide(metodo, **datos):
        return asyncio.run(puente.responder(rt, {'jsonrpc': '2.0', 'id': 7, 'method': metodo, 'params': datos}))
    assert pide('initialize', protocolVersion='2025-11-25')['result']['protocolVersion'] == '2025-11-25'
    lista = {h['name']: h for h in pide('tools/list')['result']['tools']}
    assert set(lista) == {'spawn_agent', 'wait_agent', 'send_input', 'close_agent', 'list_agents'}
    assert lista['spawn_agent']['inputSchema']['required'] == ['message', 'model']
    assert pide('resources/list')['error']['code'] == -32601
    # Sólo las de agentes: lo demás de AlfalfaCode no entra por aquí sin sus permisos.
    assert pide('tools/call', name='run_command', arguments={'argv': ['ls']})['result']['isError'] is True
