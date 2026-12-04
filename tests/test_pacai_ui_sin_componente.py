"""Una línea con id y texto pero sin componente (`p_turno "En turno"`), que escribe Claude Haiku para un panel con su
título y sus hijos debajo, o con el componente detrás del texto (`comida "Comidas" Card`)."""
from alfalfa.pacai import ui_lang
from alfalfa.pacai.ui import Catalogo


def leer(bloque, catalogo=None):
    flujo = ui_lang.Flujo(catalogo or Catalogo.de({'version': '1'}, {}))
    flujo.alimentar(bloque + '\n')
    nodos, diagnosticos = flujo.cerrar()
    return nodos, [d.texto() for d in diagnosticos], flujo.reparaciones


def test_id_y_texto_sin_componente_es_un_card_con_sus_hijos():
    nodos, errores, reparaciones = leer('root Stack\n  p_turno "On shift today"\n    t Text "Ana, Luis"\n'
                                        '  fin Text "Fin"')
    por_id = {n['id']: n for n in nodos}
    assert errores == []
    assert por_id['p_turno']['component'] == 'Card' and por_id['p_turno']['props'] == {'title': 'On shift today'}
    assert por_id['p_turno']['children'] == ['t'] and por_id['root']['children'] == ['p_turno', 'fin']
    assert reparaciones == ['p_turno: sin componente; con su texto, se lee como Card.']


def test_el_componente_detras_del_texto_se_pone_delante():
    nodos, errores, reparaciones = leer('root Stack\n  comida "Feeding times" Card subtitle="Hoy"\n    t Text "9:00"')
    por_id = {n['id']: n for n in nodos}
    assert errores == [] and por_id['comida']['props'] == {'title': 'Feeding times', 'subtitle': 'Hoy'}
    assert por_id['comida']['children'] == ['t'] and reparaciones == ['comida: Card iba detrás del texto.']


def test_con_algo_mas_detras_del_texto_sigue_siendo_un_error():
    for linea in ('boton "Unirse" variant=primary', 'x "Hola" Cosa', 'x "Hola" Cardo=1'):
        nodos, errores, reparaciones = leer('root Stack\n  ' + linea)
        assert len(nodos) == 1 and len(errores) == 1 and reparaciones == []


def test_llegando_a_trozos_acaba_igual():
    texto = 'root Stack\n  p_turno "On shift today"\n    t Text "Ana"\n'
    flujo = ui_lang.Flujo(Catalogo.de({'version': '1'}, {}))
    for i in range(0, len(texto), 5):
        flujo.alimentar(texto[i:i + 5])
    nodos, diagnosticos = flujo.cerrar()
    assert diagnosticos == [] and {n['id']: n.get('children') for n in nodos}['p_turno'] == ['t']
