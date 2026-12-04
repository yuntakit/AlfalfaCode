"""`si` en el protocolo base: un nodo sólo se ve mientras un Select guarda un valor. Sirve para un selector de mes,
trimestre o periodo que cambia lo que se ve, el fallo de calidad más común que quedaba."""
import json
import shutil
import subprocess
from pathlib import Path

import pytest

from alfalfa.pacai import ui_lang
from alfalfa.pacai.ui import Catalogo, Vistas, errores_de

RAIZ = Path(__file__).resolve().parent.parent
MES = 'mes Select "Month" name=mes options=[{"value":"mar","label":"March"},{"value":"apr","label":"April"}]'


def catalogo():
    return Catalogo.de({'version': '1'}, {ui_lang.FLAG: '1'})


def leer(bloque):
    flujo = ui_lang.Flujo(catalogo())
    flujo.alimentar(bloque + '\n')
    nodos, diagnosticos = flujo.cerrar()
    return {n['id']: n for n in nodos}, [d.texto() for d in diagnosticos], flujo.reparaciones


def test_el_esquema_base_admite_si_en_cualquier_componente():
    for nodo in ({'id': 'a', 'component': 'Text', 'props': {'text': 'x', 'si': {'$': 'mes', 'es': 'mar'}}},
                 {'id': 'b', 'component': 'Stack', 'props': {'si': {'$': 'mes', 'es': 'mar'}}}):
        assert errores_de('node', nodo) == []
    assert errores_de('node', {'id': 'a', 'component': 'Text', 'props': {'text': 'x', 'si': {'$': 'mes'}}})


def test_un_panel_por_opcion_se_lee_tal_cual():
    nodos, errores, reparaciones = leer(f'root Stack\n  {MES}\n  p_mar Stack si={{"$":"mes","es":"mar"}}\n'
                                        '    t1 Text "March sales"\n  p_apr Stack si={"$":"mes","es":"apr"}\n'
                                        '    t2 Text "April sales"')
    assert errores == [] and reparaciones == []
    assert nodos['p_mar']['props']['si'] == {'$': 'mes', 'es': 'mar'}


@pytest.mark.parametrize('es', ['MAR', 'March', 'march'])
def test_un_es_que_casa_sin_mayusculas_o_por_etiqueta_se_escribe_como_la_opcion(es):
    nodos, _, reparaciones = leer(f'root Stack\n  {MES}\n  p Text "x" si={{"$":"mes","es":"{es}"}}')
    assert nodos['p']['props']['si'] == {'$': 'mes', 'es': 'mar'}
    assert reparaciones == [f'p: si es="{es}" se escribe como la opción, "mar".']


@pytest.mark.parametrize('si, nota', [
    ('{"$":"mes","es":"may"}', 'p: si ignorado, "may" no es una opción de mes; se ve siempre.'),
    ('{"$":"otro","es":"mar"}', 'p: si ignorado, ningún Select guarda otro; se ve siempre.'),
])
def test_un_si_sin_arreglo_se_quita_y_el_nodo_se_ve_siempre(si, nota):
    nodos, errores, reparaciones = leer(f'root Stack\n  {MES}\n  p Text "x" si={si}')
    assert errores == [] and 'si' not in nodos['p']['props'] and reparaciones == [nota]


def test_el_estado_empieza_en_la_primera_opcion_del_select_de_un_si():
    vistas = Vistas(catalogo())
    data, errores = vistas.aplicar_lang({'view': 'v', 'lang': True}, [
        'root Stack', '  ' + MES, '  p Text "x" si={"$":"mes","es":"apr"}',
        '  otro Select "Other" name=otro options=[{"value":"a","label":"A"}]'])
    assert errores == [] and data['state'] == {'mes': 'mar'}, 'sólo el Select del que depende un si'
    data, _ = vistas.aplicar_lang({'view': 'v', 'lang': True}, ['q Text "y" si={"$":"mes","es":"mar"}',
                                                                'root Stack > mes,p,otro,q'])
    assert 'state' not in data, 'el valor que ya tiene no se toca en un cambio'


def test_el_manual_explica_si():
    manual = catalogo().manual()
    assert 'Views: si={"$":"key","es":"value"}' in manual
    assert 'Views:' not in Catalogo.de({'version': '1'}, {ui_lang.FLAG: 'plano'}).manual()


@pytest.mark.skipif(shutil.which('node') is None, reason='sin Node.js')
def test_la_web_esconde_lo_que_si_no_deja_ver_sin_el_flag_de_piezas():
    nodos = {'root': {'id': 'root', 'component': 'Stack', 'children': ['a', 'b']},
             'a': {'id': 'a', 'component': 'Stack', 'props': {'si': {'$': 'mes', 'es': 'mar'}}, 'children': ['t']},
             't': {'id': 't', 'component': 'Text', 'props': {'text': 'March sales'}},
             'b': {'id': 'b', 'component': 'Text', 'props': {'text': 'April sales', 'si': {'$': 'mes', 'es': 'apr'}}}}
    ui_js = (RAIZ / 'docs' / 'demos' / 'pacai-ui' / 'ui.js').as_uri()
    codigo = (f'const {{ textoDePantalla, filtraPor }} = await import({json.dumps(ui_js)});'
              f'const n = {json.dumps(nodos)};'
              'console.log(JSON.stringify([textoDePantalla(n, {mes: "mar"}), textoDePantalla(n, {mes: "apr"}),'
              ' filtraPor(n, "mes")]));')
    salida = subprocess.run(['node', '--input-type=module', '-e', codigo], capture_output=True, text=True, timeout=60)
    marzo, abril, redibuja = json.loads(salida.stdout.strip().splitlines()[-1])
    assert 'March sales' in marzo and 'April sales' not in marzo
    assert 'April sales' in abril and 'March sales' not in abril
    assert redibuja is True
