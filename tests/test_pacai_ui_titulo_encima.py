"""Dos formas de escribir una pantalla que el modelo repite y que antes la dejaban sin valer:

- una tabla, una lista o una gráfica con texto posicional (`ventas Table "Best sellers" columns=…`), que no tiene
  título: el texto va encima, como un Text, dentro del mismo padre;
- una línea sangrada debajo de una pieza que no admite hijos (`filters Filters` y, debajo, el Select): va a su lado,
  en el primer nodo de encima que la admite."""
from alfalfa.pacai import ui_lang
from alfalfa.pacai.ui import Catalogo
from tests.test_pacai_ui_lang import catalogo as catalogo_cuymercado

TABLA = 'columns=[{"key":"a","label":"A"}] rows=[{"a":"x"}]'


def base():
    return Catalogo.de({'version': '1'}, {ui_lang.FLAG: '1'})


def leer(bloque, cat=None):
    flujo = ui_lang.Flujo(cat or base())
    flujo.alimentar(bloque + '\n')
    nodos, diagnosticos = flujo.cerrar()
    return {n['id']: n for n in nodos}, [d.texto() for d in diagnosticos], flujo.reparaciones


def test_el_texto_de_una_tabla_va_encima_como_titulo():
    nodos, diagnosticos, reparaciones = leer(f'root Stack\n  ventas Table "Best sellers" {TABLA}\n  pie Text "fin"')
    assert diagnosticos == []
    assert nodos['root']['children'] == ['ventas_titulo', 'ventas', 'pie']
    assert nodos['ventas_titulo'] == {'id': 'ventas_titulo', 'component': 'Text',
                                      'props': {'text': 'Best sellers', 'style': 'subtitle'}}
    assert 'text' not in nodos['ventas']['props']
    assert reparaciones == ['ventas: Table no lleva título; "Best sellers" va encima, como ventas_titulo.']


def test_tambien_en_una_lista_y_una_grafica_dentro_de_un_card():
    nodos, diagnosticos, _ = leer('root Stack\n  p Card "Panel"\n'
                                  '    l List "Eventos" items=[{"id":"e","title":"E"}]\n'
                                  '    g Chart "Semana" kind=bar labels=["a"] series=[{"name":"n","values":[1]}]')
    assert diagnosticos == []
    assert nodos['p']['children'] == ['l_titulo', 'l', 'g_titulo', 'g']
    assert nodos['g_titulo']['props']['text'] == 'Semana'


def test_el_titulo_se_esconde_con_su_tabla():
    nodos, diagnosticos, _ = leer('root Stack\n'
                                  '  mes Select "Mes" name=mes options=[{"value":"mar","label":"Mar"}]\n'
                                  f'  t Table "Marzo" {TABLA} si={{"$":"mes","es":"mar"}}')
    assert diagnosticos == []
    assert nodos['t_titulo']['props']['si'] == {'$': 'mes', 'es': 'mar'}


def test_un_id_ocupado_se_numera():
    nodos, _, _ = leer(f'root Stack\n  t_titulo Text "otro"\n  t Table "Tabla" {TABLA}')
    assert nodos['root']['children'] == ['t_titulo', 't_titulo_2', 't']
    assert nodos['t_titulo']['props']['text'] == 'otro'


def test_la_misma_tabla_otra_vez_no_repite_el_titulo():
    nodos, _, _ = leer(f'root Stack\n  t Table "Uno" {TABLA}\n  t Table "Dos" {TABLA}')
    assert [i for i in nodos if i.startswith('t_')] == ['t_titulo']
    assert nodos['t_titulo']['props']['text'] == 'Dos'


def test_sin_padre_por_la_sangria_el_texto_se_quita():
    # Con listas `>` el padre nombra a la tabla: un título no tendría sitio en esa lista, así que se quita.
    nodos, diagnosticos, reparaciones = leer(f'root Stack > t\nt Table "Ventas" {TABLA}')
    assert diagnosticos == []
    assert nodos['root']['children'] == ['t']
    assert reparaciones == ['t: Table no lleva título; se quita "Ventas".']


def test_otro_componente_sin_posicional_sigue_siendo_un_error():
    _, diagnosticos, _ = leer('root Stack\n  s Stack "Resumen" direction=vertical')
    assert any('Stack no tiene texto posicional' in d for d in diagnosticos)


def test_lo_sangrado_bajo_una_pieza_sin_hijos_va_a_su_lado():
    nodos, diagnosticos, reparaciones = leer('root Stack\n  aviso Text "Hoy"\n'
                                             '    mes Select "Mes" name=mes options=[{"value":"a","label":"A"}]\n'
                                             '    otro Text "segundo"\n  pie Text "fin"')
    assert diagnosticos == []
    assert nodos['root']['children'] == ['aviso', 'mes', 'otro', 'pie']
    assert 'children' not in nodos['aviso']
    assert 'mes iba dentro de aviso, que no admite hijos: va detrás, en root.' in reparaciones


def test_sube_hasta_el_contenedor_mas_cercano():
    nodos, diagnosticos, _ = leer('root Stack\n  c Card "Caja"\n    t Text "a"\n      u Text "b"\n  pie Text "fin"')
    assert diagnosticos == []
    assert nodos['c']['children'] == ['t', 'u']
    assert nodos['root']['children'] == ['c', 'pie']


def test_el_select_dentro_de_filters_va_detras_de_filters():
    nodos, diagnosticos, reparaciones = leer(
        'root Stack direction=vertical\n  filtros Filters\n'
        '    zona Select "Zona" name=zona options=[{"value":"n","label":"Norte"}]\n'
        '  fuente Text "Fuente" style=caption', catalogo_cuymercado())
    assert diagnosticos == []
    assert nodos['root']['children'] == ['filtros', 'zona', 'fuente']
    assert reparaciones == ['zona iba dentro de filtros, que no admite hijos: va detrás, en root.']

