"""Piezas que se quedaban fuera de la pantalla: un id repetido más adentro de sí mismo y `gap` en un componente propio
que no lo tiene. Los dos los arregla el motor sin cambiar lo pedido."""
from alfalfa.pacai import ui_lang
from alfalfa.pacai.ui import Catalogo

GRID = {'props': {'type': 'object', 'properties': {'columns': {'type': 'integer'}}, 'additionalProperties': False},
        'children': True}
LIBRE = {'props': {'type': 'object', 'properties': {'title': {'type': 'string'}}}, 'positional': 'title',
         'children': True}


def catalogo():
    return Catalogo.de({'version': '1', 'components': {'Grid': GRID, 'Caja': LIBRE}})


def leer(bloque):
    flujo = ui_lang.Flujo(catalogo())
    flujo.alimentar(bloque + '\n')
    nodos, diagnosticos = flujo.cerrar()
    return nodos, [d.texto() for d in diagnosticos], flujo.reparaciones


# -- un id repetido más adentro de sí mismo -----------------------------------------------------------------------
def test_el_mismo_id_mas_adentro_es_otro_nodo_y_se_numera():
    """Visto en 46 encargos en inglés: `mensaje Card`, debajo `formulario Form` y dentro `mensaje Input`. Antes el
    Input sustituía al Card y el Form y sus campos se quedaban sin padre."""
    nodos, errores, reparaciones = leer(
        'root Stack\n  mensaje Card "Contactar"\n    formulario Form "Enviar" @submit={"send":"enviar","with":'
        '["asunto","mensaje"]}\n      asunto Input "Asunto" name=asunto\n      mensaje Input "Mensaje" name=mensaje\n'
        '  fin Text "Fin"')
    hijos = {n['id']: n.get('children') for n in nodos}
    assert errores == []
    assert hijos == {'root': ['mensaje', 'fin'], 'mensaje': ['formulario'], 'formulario': ['asunto', 'mensaje_2'],
                     'asunto': None, 'mensaje_2': None, 'fin': None}
    assert {n['id']: n for n in nodos}['mensaje_2']['props']['name'] == 'mensaje'   # el campo no cambia de nombre
    assert 'mensaje va dentro de otro mensaje: el de dentro se llama mensaje_2.' in reparaciones


def test_el_mismo_id_fuera_de_su_rama_sigue_siendo_la_ultima_linea():
    nodos, errores, reparaciones = leer('root Stack\n  a Card "A"\n    x Text "X"\n  b Card "B"\n    a Text "Otra"')
    assert errores == [] and 'a va dos veces: vale la línea 5.' in reparaciones
    assert not any(r.startswith('a va dentro') for r in reparaciones)


# -- gap en un componente propio que no lo tiene -------------------------------------------------------------------
def test_gap_en_un_componente_propio_que_no_lo_tiene_se_ignora():
    nodos, errores, reparaciones = leer('root Stack\n  resumen Grid columns=3 gap=small\n    t Text "Uno"')
    por_id = {n['id']: n for n in nodos}
    assert errores == [] and por_id['resumen']['props'] == {'columns': 3} and por_id['resumen']['children'] == ['t']
    assert reparaciones == ['resumen: gap ignorado, Grid no lo tiene.']


def test_gap_se_queda_donde_vale_y_otra_prop_de_mas_sigue_siendo_un_error():
    nodos, errores, reparaciones = leer('root Stack gap=small\n  c Caja "C" gap=small\n  r Grid columns=2 alto=3')
    por_id = {n['id']: n for n in nodos}
    assert por_id['root']['props']['gap'] == 'small' and por_id['c']['props']['gap'] == 'small'
    assert 'r' not in por_id and len(errores) == 1 and "'alto' was unexpected" in errores[0]
    assert reparaciones == []
