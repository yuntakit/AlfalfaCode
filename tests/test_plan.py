"""update_plan como el de Codex: pasos con estado que la app enseña bajo los mensajes, y su recorrido."""
import json

import pytest

from alfalfa.claude_code.tareas import Tareas
from alfalfa.proveedores.nativo.herramientas import digest, plan_valido, texto_del_plan
from alfalfa.subagentes import _GestorDeSubagente
from tests.test_alfalfa_compactacion import Modelo, Sesion, llamada

PASOS = [{'step': 'Leer el código', 'status': 'completed'},
         {'step': 'Arreglar la suma', 'status': 'in_progress'},
         {'step': 'Pasar las pruebas', 'status': 'pending'}]


def test_el_plan_llega_a_la_app_y_queda_en_la_sesion(tmp_path, monkeypatch):
    s = Sesion(tmp_path, monkeypatch)
    modelo = Modelo([llamada('update_plan', {'plan': PASOS, 'explanation': 'Empiezo'}),
                     {'role': 'assistant', 'content': 'Hecho.'}])
    assert s.correr(modelo) == 0
    fila, = s.filas('plan')
    assert fila['pasos'] == [{'paso': 'Leer el código', 'estado': 'completed'},
                             {'paso': 'Arreglar la suma', 'estado': 'in_progress'},
                             {'paso': 'Pasar las pruebas', 'estado': 'pending'}]
    assert fila['explicacion'] == 'Empiezo'
    estado = s.estado()
    assert estado['plan_pasos'] == PASOS and '[>] Arreglar la suma' in estado['plan']
    assert s.m.task['plan_pasos'] == PASOS
    # El modelo recibe el plan como texto.
    respuesta = [m for m in modelo.payloads[-1]['messages'] if m['role'] == 'tool'][-1]['content']
    assert '[x] Leer el código' in respuesta


def test_un_texto_suelto_sigue_valiendo():
    pasos, explicacion = plan_valido({'plan': '1. Inspeccionar\n- Editar\n\n* Verificar'})
    assert [p['step'] for p in pasos] == ['1. Inspeccionar', 'Editar', 'Verificar'] and explicacion is None
    assert all(p['status'] == 'pending' for p in pasos)


@pytest.mark.parametrize('plan', [
    [],
    [{'step': 'a', 'status': 'hecho'}],
    [{'step': '', 'status': 'pending'}],
    [{'step': 'a', 'status': 'pending', 'extra': 1}],
    [{'step': 'a', 'status': 'in_progress'}, {'step': 'b', 'status': 'in_progress'}],
    [{'step': str(n), 'status': 'pending'} for n in range(31)],
])
def test_planes_invalidos(plan):
    with pytest.raises(ValueError):
        plan_valido({'plan': plan})


def test_texto_del_plan():
    assert texto_del_plan(PASOS, 'Por qué') == ('Por qué\n[x] Leer el código\n[>] Arreglar la suma\n'
                                                '[ ] Pasar las pruebas')


def test_el_plan_de_un_subagente_no_sustituye_al_principal():
    avisos = []

    class Padre:
        def plan(self, *args):
            avisos.append(args)
    gestor = _GestorDeSubagente.__new__(_GestorDeSubagente)
    gestor._padre = Padre()
    gestor.plan({}, PASOS)
    assert avisos == []


def test_cada_plan_dice_lo_gastado_hasta_ahi(tmp_path, monkeypatch):
    """La app resta dos planes seguidos para saber lo que costó un paso, también al abrir la sesión otro día."""
    s = Sesion(tmp_path, monkeypatch)
    siguiente = [dict(PASOS[0]), dict(PASOS[1], status='completed'), dict(PASOS[2], status='in_progress')]
    modelo = Modelo([llamada('update_plan', {'plan': PASOS}), llamada('update_plan', {'plan': siguiente}),
                     {'role': 'assistant', 'content': 'Hecho.'}], usos=[900, 1000, 1100])

    def con_coste(sesion):
        sesion.m.task['coste_usd'] = 0.25
    assert s.correr(modelo, antes=con_coste) == 0
    fines = [f['herramienta'] for f in s.filas('evento') if f.get('herramienta', {}).get('fase') == 'fin']
    primero, segundo = (f['totales'] for f in fines if f['nombre'] == 'update_plan')
    assert 0 < primero['tokens'] < segundo['tokens'] and primero['coste'] == 0.25
    guardadas = [json.loads(x) for x in (s.m.directory / (s.m.task['id'] + '.jsonl')).read_text().splitlines()]
    datos = [g.get('herramienta') or {} for g in guardadas]
    assert [d['totales'] for d in datos if 'totales' in d] == [primero, segundo]


def test_una_edicion_guarda_las_dos_versiones(tmp_path, monkeypatch):
    """Con la de antes y la de después, la app enseña qué cambió cada paso aunque luego se toque el archivo."""
    s = Sesion(tmp_path, monkeypatch)
    antes, despues = b'contenido a\n', b'otra cosa\n'
    modelo = Modelo([llamada('write_file', {'path': 'a.txt', 'content': despues.decode(),
                                            'expected_sha256': digest(antes)}),
                     llamada('apply_patch', {'input': '*** Begin Patch\n*** Add File: z.txt\n+nuevo\n*** End Patch'}),
                     {'role': 'assistant', 'content': 'Hecho.'}])
    assert s.correr(modelo) == 0
    (s.root / 'a.txt').write_text('la persona lo cambió')
    carpeta = s.m.directory / 'native' / s.m.task['id']
    for version in (antes, despues, b'nuevo\n'):
        copia = carpeta / ('before-' + digest(version))
        assert copia.read_bytes() == version and copia.stat().st_mode & 0o777 == 0o600


def test_las_tareas_de_claude_code_son_el_plan():
    tareas = Tareas()
    assert tareas.apuntar('TaskUpdate', {'taskId': '9', 'status': 'completed'}) is None
    tareas.apuntar('TaskCreate', {'subject': 'Leer'}, 'Task #1 created successfully: Leer')
    tareas.apuntar('TaskCreate', {'subject': 'Escribir'}, 'Task #2 created successfully: Escribir')
    tareas.apuntar('TaskCreate', {'subject': 'Sin número'}, 'No se pudo')
    assert tareas.apuntar('TaskUpdate', {'taskId': '1', 'status': 'in_progress'}) == [
        {'step': 'Leer', 'status': 'in_progress'}, {'step': 'Escribir', 'status': 'pending'}]
    # Al reanudar la conversación sigue con las que había.
    tareas = Tareas(json.loads(json.dumps(tareas.lista)))
    # Con dos abiertas, la última: el plan admite una.
    assert tareas.apuntar('TaskUpdate', {'taskId': '2', 'status': 'in_progress'}) == [
        {'step': 'Leer', 'status': 'pending'}, {'step': 'Escribir', 'status': 'in_progress'}]
    assert tareas.apuntar('TaskUpdate', {'taskId': '1', 'status': 'completed', 'subject': 'Leer todo'})[0] == {
        'step': 'Leer todo', 'status': 'completed'}
    assert tareas.apuntar('TaskUpdate', {'taskId': '1', 'status': 'deleted'}) == [
        {'step': 'Escribir', 'status': 'in_progress'}]
    # TodoWrite manda la lista entera.
    todos = [{'content': 'Otra', 'status': 'completed', 'activeForm': 'x'}, {'content': ' '}, 'mal']
    assert tareas.apuntar('TodoWrite', {'todos': todos}) == [{'step': 'Otra', 'status': 'completed'}]
    assert tareas.apuntar('TodoWrite', {'todos': []}) is None
