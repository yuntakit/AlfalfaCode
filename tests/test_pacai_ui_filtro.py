"""El filtro de Table y List: `filter={"$":"k","key":"col"}` y `search=$k`. Un filtro o un buscador sin efecto era el
fallo de calidad más común de las pantallas; el motor los lee, la referencia `filas_visibles` dice qué filas se ven y
la web y la app de Mac pasan los mismos vectores."""
import json
import shutil
import subprocess
from pathlib import Path

import pytest

from alfalfa.pacai import ui_lang
from alfalfa.pacai.ui import Catalogo, errores_de, filas_visibles

RAIZ = Path(__file__).resolve().parent.parent
VECTORES_RUTA = RAIZ / 'tests' / 'conformidad' / 'pacai-ui-filtro.json'
VECTORES = json.loads(VECTORES_RUTA.read_text(encoding='utf-8'))['vectores']
COLUMNAS = '[{"key":"ticket","label":"Ticket"},{"key":"priority","label":"Priority"}]'
FILAS = '[{"ticket":"#1","priority":"High"},{"ticket":"#2","priority":"Low"}]'


def catalogo():
    return Catalogo.de({'version': '1'}, {})


def leer(bloque):
    flujo = ui_lang.Flujo(catalogo())
    flujo.alimentar(bloque + '\n')
    nodos, diagnosticos = flujo.cerrar()
    return {n['id']: n for n in nodos}, [d.texto() for d in diagnosticos], flujo.reparaciones


# -- la referencia ------------------------------------------------------------------------------------------------
@pytest.mark.parametrize('vector', VECTORES, ids=[v['id'] for v in VECTORES])
def test_la_referencia_pasa_los_vectores(vector):
    nodos = {n['id']: n for n in vector['nodos']}
    assert filas_visibles(nodos[vector['nodo']], vector['estado'], nodos) == vector['esperado']


def test_los_vectores_cubren_lo_que_falla_si_se_compara_a_secas():
    ids = {v['id'] for v in VECTORES}
    assert {'filtro-sin-mayusculas', 'filtro-por-etiqueta', 'filtro-sin-elegir', 'buscar-nfd-nfc',
            'lista-buscar-subtitulo'} <= ids


@pytest.mark.skipif(shutil.which('node') is None, reason='sin Node.js')
def test_la_web_pasa_los_mismos_vectores():
    corredor = RAIZ / 'docs' / 'demos' / 'pacai-ui' / 'conformidad.mjs'
    salida = subprocess.run(['node', str(corredor), str(VECTORES_RUTA)], capture_output=True, text=True, timeout=60)
    resultado = json.loads(salida.stdout.strip().splitlines()[-1])
    assert resultado == {'total': len(VECTORES), 'fallos': []}, salida.stderr


@pytest.mark.skipif(shutil.which('node') is None, reason='sin Node.js')
def test_la_web_dice_sin_resultados_si_el_filtro_no_deja_ninguna_fila():
    nodos = {
        'root': {'id': 'root', 'component': 'Stack', 'children': ['tabla', 'gente', 'vacia']},
        'tabla': {'id': 'tabla', 'component': 'Table', 'props': {
            'columns': [{'key': 'id', 'label': 'Id'}], 'rows': [{'id': 'T-1'}], 'search': {'$': 'q'}}},
        'gente': {'id': 'gente', 'component': 'List', 'props': {
            'items': [{'id': 'a', 'title': 'Ana'}], 'search': {'$': 'q'}}},
        'vacia': {'id': 'vacia', 'component': 'Table', 'props': {'columns': [{'key': 'id'}], 'rows': []}},
    }
    ui_js = (RAIZ / 'docs' / 'demos' / 'pacai-ui' / 'ui.js').as_uri()
    codigo = (f'const {{ textoDePantalla }} = await import({json.dumps(ui_js)});'
              f'const n = {json.dumps(nodos)};'
              'console.log(JSON.stringify([textoDePantalla(n, {q: "zzz"}), textoDePantalla(n, {q: ""})]));')
    salida = subprocess.run(['node', '--input-type=module', '-e', codigo], capture_output=True, text=True, timeout=60)
    filtrado, sin_filtro = json.loads(salida.stdout.strip().splitlines()[-1])
    assert filtrado.count('*Sin resultados*') == 2, filtrado      # la tabla y la lista; la que venía vacía, no
    assert 'Sin resultados' not in sin_filtro


def test_la_extension_de_vscode_lleva_el_mismo_ui_js():
    web = (RAIZ / 'docs' / 'demos' / 'pacai-ui' / 'ui.js').read_text(encoding='utf-8')
    assert (RAIZ / 'alfalfa-vscode' / 'media' / 'ui.js').read_text(encoding='utf-8') == web
    assert 'export function filasVisibles' in web


# -- el motor -----------------------------------------------------------------------------------------------------
def test_el_esquema_admite_filter_y_search():
    nodo = {'id': 't', 'component': 'Table', 'props': {
        'columns': [{'key': 'a'}], 'rows': [], 'filter': {'$': 'prio', 'key': 'a'}, 'search': {'$': 'q'}}}
    assert errores_de('node', nodo) == []
    lista = {'id': 'l', 'component': 'List', 'props': {'items': [], 'search': {'$': 'q'}}}
    assert errores_de('node', lista) == []
    assert errores_de('node', {**lista, 'props': {'items': [], 'filter': {'$': 'prio', 'key': 'title'}}})


def test_ui_lang_lee_filter_y_search():
    nodos, errores, reparaciones = leer(
        'root Stack\n  prio Select "Priority" name=prio '
        'options=[{"value":"","label":"All"},{"value":"High","label":"High"}]\n'
        '  q Input "Search" name=q\n'
        f'  t Table columns={COLUMNAS} rows={FILAS} filter={{"$":"prio","key":"priority"}} search=$q')
    assert errores == [] and reparaciones == []
    assert nodos['t']['props']['filter'] == {'$': 'prio', 'key': 'priority'}
    assert nodos['t']['props']['search'] == {'$': 'q'}


@pytest.mark.parametrize('prop, nota', [
    ('filter={"$":"prio","key":"prioridad"}', 't: filter ignorado, prioridad no es una columna.'),
    ('filter=$prio', 't: filter ignorado, se escribe filter={"$":"clave","key":"columna"}.'),
    ('search="high"', 't: search ignorado, se escribe search=$clave, la de un Input.'),
])
def test_un_filtro_que_no_se_puede_leer_se_quita_sin_perder_la_tabla(prop, nota):
    nodos, errores, reparaciones = leer(f'root Stack\n  t Table columns={COLUMNAS} rows={FILAS} {prop}')
    assert errores == [] and 't' in nodos
    assert not {'filter', 'search'} & set(nodos['t']['props'])
    assert reparaciones == [nota]


def test_una_list_no_filtra_por_columna_pero_busca():
    nodos, errores, reparaciones = leer('root Stack\n  l List items=[{"id":"a","title":"A"}] '
                                        'filter={"$":"prio","key":"title"} search=$q')
    assert errores == [] and nodos['l']['props'] == {'items': [{'id': 'a', 'title': 'A'}], 'search': {'$': 'q'}}
    assert reparaciones == ['l: filter ignorado, sólo una Table filtra por columna; List admite search.']


def test_las_claves_del_filtro_pasan_a_ascii():
    nodos, _, _ = leer(f'root Stack\n  t Table columns={COLUMNAS} rows={FILAS} '
                       'filter={"$":"categoría","key":"priority"} search={"$":"búsqueda"}')
    assert nodos['t']['props']['filter']['$'] == 'categoria' and nodos['t']['props']['search'] == {'$': 'busqueda'}


def test_el_manual_explica_el_filtro_y_la_opcion_de_todas():
    manual = Catalogo.de({'version': '1'}, {ui_lang.FLAG: '1'}).manual()
    assert 'filter={"$":"key","key":"column"} search=$key' in manual
    assert 'Filters: a Table shows only the rows' in manual and '{"value":"","label":"All"}' in manual
    assert 'Filters:' not in Catalogo.de({'version': '1'}, {ui_lang.FLAG: 'plano'}).manual()


# -- los valores del filtro casan con las filas -------------------------------------------------------------------
REGIONES = '[{"value":"all","label":"All regions"},{"value":"North","label":"North"},{"value":"South","label":"South"}]'
FILAS_REGION = '[{"site":"A","region":"North"},{"site":"B","region":"South"}]'
TABLA_REGION = (f'  t Table columns=[{{"key":"site","label":"Site"}},{{"key":"region","label":"Region"}}] '
                f'rows={FILAS_REGION} filter={{"$":"region","key":"region"}}')


def test_la_opcion_todas_que_no_esta_en_las_filas_pasa_a_valor_vacio():
    nodos, errores, reparaciones = leer(f'root Stack\n  r Select "Region" name=region options={REGIONES}\n'
                                        + TABLA_REGION)
    assert errores == []
    assert nodos['r']['props']['options'][0] == {'value': '', 'label': 'All regions'}
    assert [o['value'] for o in nodos['r']['props']['options'][1:]] == ['North', 'South']
    assert reparaciones == ['r: la opción "all" (todas) no está en las filas; pasa a valor vacío, que las deja ver '
                            'todas.']
    assert filas_visibles(nodos['t'], {'region': ''}, nodos) == [0, 1]


@pytest.mark.parametrize('opciones', [
    '[{"value":"todas","label":"Todas"},{"value":"North","label":"North"}]',
    '[{"value":"any","label":"Any"},{"value":"North","label":"North"}]',
])
def test_tambien_en_espanol_y_con_any(opciones):
    nodos, _, _ = leer(f'root Stack\n  r Select "Region" name=region options={opciones}\n' + TABLA_REGION)
    assert nodos['r']['props']['options'][0]['value'] == ''


def test_si_el_valor_todas_esta_en_una_fila_no_se_toca():
    nodos, _, reparaciones = leer(
        'root Stack\n  r Select "Region" name=region '
        'options=[{"value":"all","label":"All"},{"value":"x","label":"X"}]\n'
        '  t Table columns=[{"key":"region","label":"Region"}] rows=[{"region":"all"},{"region":"x"}] '
        'filter={"$":"region","key":"region"}')
    assert nodos['r']['props']['options'][0]['value'] == 'all' and reparaciones == []


def test_una_opcion_que_no_es_todas_no_se_toca():
    nodos, _, reparaciones = leer(
        'root Stack\n  r Select "Region" name=region options=[{"value":"east","label":"East"},{"value":"North","label":'
        '"North"}]\n' + TABLA_REGION)
    assert nodos['r']['props']['options'][0]['value'] == 'east' and reparaciones == []


def test_el_select_del_filtro_que_comparte_name_con_un_form_se_renombra():
    nodos, errores, reparaciones = leer(
        'root Stack\n  r Select "Region" name=region options=[{"value":"","label":"All"},{"value":"North","label":'
        '"North"}]\n' + TABLA_REGION + '\n  alta Form "Add site" @submit={"send":"add_site","with":["region"]}\n'
        '    nueva Select "Region" name=region options=[{"value":"North","label":"North"}]')
    assert errores == []
    assert nodos['r']['props']['name'] == 'region_filtro' and nodos['t']['props']['filter']['$'] == 'region_filtro'
    assert nodos['nueva']['props']['name'] == 'region' and nodos['alta']['events']['submit']['with'] == ['region']
    assert reparaciones == ['r: name=region también es un campo de un Form; el filtro pasa a region_filtro.']


def test_las_filas_que_vienen_del_estado_no_se_miran():
    nodos, _, reparaciones = leer(f'root Stack\n  r Select "Region" name=region options={REGIONES}\n'
                                  '  t Table columns=[{"key":"region","label":"Region"}] rows=$filas '
                                  'filter={"$":"region","key":"region"}')
    assert nodos['r']['props']['options'][0]['value'] == 'all' and reparaciones == []


@pytest.mark.parametrize('opcion', ['{"value":"high","label":"High priority"}', '{"value":"h","label":"High"}'])
def test_una_opcion_que_casa_sin_mayusculas_o_por_etiqueta_se_escribe_como_en_las_filas(opcion):
    nodos, errores, reparaciones = leer(
        f'root Stack\n  prio Select "Priority" name=prio options=[{{"value":"","label":"All"}},{opcion}]\n'
        f'  t Table columns={COLUMNAS} rows={FILAS} filter={{"$":"prio","key":"priority"}}')
    assert errores == []
    assert nodos['prio']['props']['options'][1]['value'] == 'High'
    assert len(reparaciones) == 1 and 'se escribe como en las filas, "High"' in reparaciones[0]
    assert filas_visibles(nodos['t'], {'prio': 'High'}, nodos) == [0]


def test_una_opcion_que_ya_es_exacta_no_deja_nota():
    _, _, reparaciones = leer(
        'root Stack\n  prio Select "Priority" name=prio options=[{"value":"High","label":"High"},'
        '{"value":"Low","label":"Low"}]\n'
        f'  t Table columns={COLUMNAS} rows={FILAS} filter={{"$":"prio","key":"priority"}}')
    assert reparaciones == []


def test_el_manual_pide_cifras_que_cuadren_y_no_repetir():
    manual = Catalogo.de({'version': '1'}, {ui_lang.FLAG: '1'}).manual()
    assert 'Content: show each fact once' in manual and 'example.com' in manual
