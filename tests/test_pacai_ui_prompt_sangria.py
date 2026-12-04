"""El prompt de PACAI UI Lang con sangría: en inglés, sólo para crear y con la regla de idioma primero. Cómo se cambia
una pantalla va en el mensaje, antes de lo que escribe el usuario, junto a la pantalla actual, y sólo si el modelo no
la tiene ya en el historial con esa revisión. `ALFALFA_PACAI_UI_LANG=plano` vuelve al prompt anterior."""
import json
import os
import subprocess
import sys
import threading
from pathlib import Path

from alfalfa.pacai import ui_lang
from alfalfa.pacai.ui import Catalogo, Vistas

RAIZ = Path(__file__).resolve().parents[1]
METRIC = json.loads((RAIZ / 'docs' / 'pacai' / 'ejemplos' / 'componente-metric.json').read_text(encoding='utf-8'))
DECLARACION = {'version': '1', 'components': METRIC}


def catalogo(entorno=None):
    return Catalogo.de(DECLARACION, entorno or {})


# -- el prompt ---------------------------------------------------------------------------------------------------
def test_el_prompt_va_en_ingles_ensena_a_crear_con_sangria_y_no_a_cambiar():
    manual = catalogo().manual()
    lineas = manual.strip().splitlines()
    # La regla de idioma va justo después de cuándo dibujar, con un ejemplo que lleva id.
    assert lineas[3].startswith('Language: every text people see')
    assert 'proxima Card "Próxima donación", not proxima Card "Next donation"' in lineas[3]
    # De los dos lados, el español primero: con el ejemplo sólo en español, los Luna respondían en español en inglés.
    assert 'If the user writes in English, it is in English: proxima Card "Next donation"' in lineas[3]
    assert lineas[3].index('in Spanish') < lineas[3].index('in English, it is')
    assert lineas[4].startswith('New screen: a ```pacai-ui-lang view=name block')
    assert 'Do not write lists of children.' in manual and '(takes children)' in manual
    # Nada del formato plano: ni > hijos ni las reglas de cambio, que van en el mensaje.
    assert '> hijos' not in manual and 'Cambio de una pantalla' not in manual and 'How to write a change' not in manual
    assert ('\nroot Stack direction=vertical gap=medium\n  tarjetas Stack direction=grid gap=small\n    palta Card'
            in manual)


def test_cada_ejemplo_del_prompt_se_lee_entero_y_sin_errores():
    cat = catalogo()
    manual = cat.manual()
    inicio = manual.index('\nroot Stack direction=vertical gap=medium\n') + 1
    bloque = manual[inicio:manual.index('\nActions: ')]
    nodos, diagnosticos = ui_lang.traducir(bloque, cat)
    assert diagnosticos == []
    ejemplos = [n['id'] for n in cat.ejemplos()]
    assert sorted(n['id'] for n in nodos if n['id'] != 'root') == sorted('tarjetas' if i == 'fila' else i
                                                                        for i in ejemplos)
    raiz = next(n for n in nodos if n['id'] == 'root')
    assert 'palta' not in raiz['children'] and 'correo' not in raiz['children'] and 'tarjetas' in raiz['children']


def test_a_lang_sangria_es_lo_que_lee_el_flujo():
    cat = catalogo()
    nodos = [{'id': 'root', 'component': 'Stack', 'children': ['caja', 'nota']},
             {'id': 'caja', 'component': 'Card', 'props': {'title': 'Caja'}, 'children': ['dentro']},
             {'id': 'dentro', 'component': 'Text', 'props': {'text': 'Dentro'}},
             {'id': 'nota', 'component': 'Text', 'props': {'text': 'Nota'}}]
    texto = ui_lang.a_lang_sangria(nodos, cat)
    assert texto == 'root Stack\n  caja Card "Caja"\n    dentro Text "Dentro"\n  nota Text "Nota"'
    leidos, diagnosticos = ui_lang.traducir(texto, cat)
    assert diagnosticos == [] and sorted(leidos, key=lambda n: n['id']) == sorted(nodos, key=lambda n: n['id'])


def test_los_textos_de_los_ejemplos_van_en_ingles_como_el_prompt():
    manual = catalogo().manual()
    assert 'palta Card "Avocado"' in manual and 'abiertos Metric "Open tickets"' in manual
    assert '"Guardar"' not in manual and 'Tickets abiertos' not in manual


def test_sin_metric_no_hay_nota_de_cifras():
    manual = Catalogo.de({'version': '1'}, {}).manual()
    assert 'Figures:' not in manual and 'Metric' not in manual


def test_plano_vuelve_al_prompt_anterior_con_el_formato_encendido():
    entorno = {ui_lang.FLAG: 'plano'}
    assert ui_lang.plano(entorno) and ui_lang.para_modelo('gpt-6-luna', entorno)
    assert ui_lang.forzado(entorno) is None and not ui_lang.activo(entorno)
    for otro in ({}, {ui_lang.FLAG: '1'}, {ui_lang.FLAG: '0'}):
        assert not ui_lang.plano(otro)
    manual = catalogo(entorno).manual()
    assert manual.startswith('\nPantallas en el chat (perfil ui)') and 'Cada id nuevo va en el > de su padre' in manual


# -- la pantalla en el mensaje -----------------------------------------------------------------------------------
class Transporte:
    """Lo que `pantalla_para_el_modelo` necesita del transporte PACAI."""
    from alfalfa.pacai.transporte import TransportePacai
    pantalla_para_el_modelo = TransportePacai.pantalla_para_el_modelo
    linea_de_idioma = TransportePacai.linea_de_idioma

    def __init__(self, vistas, enriquecida=True):
        self.t = type('T', (), {'vistas': vistas})()
        self.vista_enriquecida = enriquecida


def vistas_con_pantalla(entorno=None):
    vistas = Vistas(catalogo(entorno))
    vistas.aplicar_lang({'view': 'tablero', 'lang': True},
                        ['root Stack', '  titulo Text "Préstamos"', '  tabla Button "Pedir"'])
    return vistas


def test_va_la_ultima_pantalla_plana_con_su_revision_y_como_se_cambia():
    vistas = vistas_con_pantalla()
    texto = Transporte(vistas).pantalla_para_el_modelo([])
    rev = vistas.rev('tablero')
    assert texto.startswith(f'Current screen (view=tablero, rev {rev}), what you sent:\nroot Stack > titulo,tabla\n')
    assert 'titulo Text "Préstamos"' in texto and 'the same ```pacai-ui-lang view=tablero block' in texto
    assert texto.endswith('Use it only if the next message asks to change this screen.')


def test_no_se_repite_si_el_modelo_ya_la_tiene_y_vuelve_tras_compactar_o_si_cambia():
    vistas = vistas_con_pantalla()
    t = Transporte(vistas)
    enseñada = t.pantalla_para_el_modelo([])
    historial = [{'role': 'user', 'content': enseñada}, {'role': 'user', 'content': 'quita la tabla'}]
    assert t.pantalla_para_el_modelo(historial) == ''
    # Compactado: el historial ya no la tiene.
    assert t.pantalla_para_el_modelo([{'role': 'user', 'content': 'Resumen de la conversación…'}]) == enseñada
    # El modelo la cambió: otra revisión, otra vez.
    vistas.aplicar_lang({'view': 'tablero', 'lang': True}, ['-tabla'])
    nueva = t.pantalla_para_el_modelo(historial)
    assert nueva and nueva != enseñada and 'tabla Button' not in nueva


def test_la_de_una_accion_es_la_vista_de_la_accion_aunque_no_sea_la_ultima():
    vistas = vistas_con_pantalla()
    vistas.aplicar_lang({'view': 'otra', 'lang': True}, ['root Stack', '  x Text "X"'])
    t = Transporte(vistas)
    assert 'view=otra' in t.pantalla_para_el_modelo([])
    assert 'view=tablero' in t.pantalla_para_el_modelo([], 'tablero')


def test_no_va_sin_perfil_ui_con_plano_o_sin_pantallas():
    assert Transporte(vistas_con_pantalla(), enriquecida=False).pantalla_para_el_modelo([]) == ''
    assert Transporte(vistas_con_pantalla({ui_lang.FLAG: 'plano'})).pantalla_para_el_modelo([]) == ''
    assert Transporte(Vistas(catalogo())).pantalla_para_el_modelo([]) == ''
    assert Transporte(None).pantalla_para_el_modelo([]) == ''


def test_la_linea_de_idioma_va_con_el_prompt_de_sangria_y_no_sin_el():
    assert Transporte(Vistas(catalogo())).linea_de_idioma() == ui_lang.LINEA_IDIOMA
    assert Transporte(Vistas(catalogo()), enriquecida=False).linea_de_idioma() == ''
    assert Transporte(Vistas(catalogo({ui_lang.FLAG: 'plano'}))).linea_de_idioma() == ''
    assert Transporte(None).linea_de_idioma() == ''


# -- con el motor de verdad ----------------------------------------------------------------------------------------
# Inferencia sustituida: el primer mensaje dibuja una pantalla con sangría; cada inferencia apunta lo que recibe.
MODELO = """
import json, sys
from unittest.mock import patch
from alfalfa.terminal import main
from alfalfa.proveedores.nativo.runtime import NativeRuntime
async def inference(self, client, endpoint, payload, **kwargs):
    if endpoint == '/api/show':
        return {'capabilities': ['tools']}
    mensajes = payload['messages']
    with open('inferencias.jsonl', 'a', encoding='utf-8') as f:
        f.write(json.dumps([m for m in mensajes if m['role'] != 'system'], ensure_ascii=False) + '\\n')
    # Lo último que escribió el usuario; la línea de idioma del motor va detrás.
    texto = next(str(m['content']) for m in reversed(mensajes) if m['role'] == 'user'
                 and not str(m['content']).startswith('(Write the texts'))
    if 'Enséñame' in texto:
        respuesta = ('Aquí está:\\n```pacai-ui-lang view=tablero\\nroot Stack\\n  titulo Text "Préstamos"\\n'
                     '  ver Button "Ver" @press={"send":"ver"}\\n```')
    else:
        respuesta = 'Vale.'
    return dict(message=dict(role='assistant', content=respuesta, tool_calls=[]), done=True, done_reason='stop',
                prompt_eval_count=1, eval_count=1)
with patch.object(NativeRuntime, 'request', inference):
    sys.exit(main(sys.argv[1:]))
"""


def sesion(tmp_path, entradas):
    """`alfalfa --pacai` con el perfil `ui`: cada entrada tras el `run_finished` de la anterior; luego EOF."""
    env = dict(os.environ, PYTHONPATH=str(RAIZ), ALFALFA_HOME=str(tmp_path / 'home'), HOME=str(tmp_path / 'casa'))
    env.pop(ui_lang.FLAG, None)
    proc = subprocess.Popen([sys.executable, '-c', MODELO, '--pacai'], cwd=tmp_path, env=env, stdin=subprocess.PIPE,
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    log, seq = [], 0
    vigia = threading.Timer(60, proc.kill)
    vigia.start()

    def enviar(tipo, payload):
        nonlocal seq
        seq += 1
        m = dict(pacai='0.3', id='c_%08d' % seq, type=tipo, session='s_prueba_0123456789abcdef', sender='client',
                 seq=seq, time='2026-12-03T10:00:00Z', payload=payload)
        log.append(m)
        proc.stdin.write(json.dumps(m) + '\n')
        proc.stdin.flush()
    try:
        enviar('hello', {'versions': ['0.3'], 'profiles': ['work', 'ui'], 'extensions': ['alfalfa'],
                         'render': {'ui': {'version': '1'}}})
        pendientes = list(entradas)
        for linea in proc.stdout:
            m = json.loads(linea)
            log.append(m)
            if m['type'] in ('session_started', 'run_finished'):
                if pendientes:
                    enviar('input', {'blocks': [{'type': 'text', 'text': pendientes.pop(0)}]})
                else:
                    proc.stdin.close()
        proc.wait(timeout=30)
    finally:
        vigia.cancel()
        if proc.poll() is None:
            proc.kill()
    return log, [json.loads(x) for x in (tmp_path / 'inferencias.jsonl').read_text(encoding='utf-8').splitlines()]


def test_el_modelo_lee_la_pantalla_antes_del_mensaje_una_vez_y_el_usuario_no_la_ve(tmp_path):
    log, inferencias = sesion(tmp_path, ['Enséñame los préstamos', 'Quita el botón', '¿Y mañana?'])
    assert len(inferencias) == 3
    # Primer mensaje: aún no hay pantalla.
    assert not any('Current screen' in str(m['content']) for m in inferencias[0])
    # Segundo: la pantalla plana y cómo se cambia, justo antes de lo que escribe el usuario.
    *_, pantalla, usuario, idioma = inferencias[1]
    assert pantalla['role'] == 'user' and pantalla['content'].startswith('Current screen (view=tablero, rev ')
    assert 'root Stack > titulo,ver' in pantalla['content'] and 'How to write a change to it' in pantalla['content']
    assert usuario == {'role': 'user', 'content': 'Quita el botón'}
    assert idioma == {'role': 'user', 'content': ui_lang.LINEA_IDIOMA}
    # Tercero: no cambió, así que no se repite.
    assert sum('Current screen' in str(m['content']) for m in inferencias[2]) == 1
    assert inferencias[2][-2:] == [{'role': 'user', 'content': '¿Y mañana?'},
                                   {'role': 'user', 'content': ui_lang.LINEA_IDIOMA}]
    # La línea de idioma va tras cada mensaje del usuario, también el primero.
    assert inferencias[0][-1] == {'role': 'user', 'content': ui_lang.LINEA_IDIOMA}
    # El usuario sólo ve lo que escribió.
    ecos = [m['payload']['text'] for m in log if m['type'] == 'alfalfa.user_message']
    assert all('Current screen' not in e and '(Write the texts' not in e for e in ecos)
