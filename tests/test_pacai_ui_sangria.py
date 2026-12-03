"""PACAI UI Lang con sangría: una pantalla nueva puede decir su árbol con la sangría en vez de con listas `>`.

El prompt no cambia (sigue enseñando `>`): el lector entiende las dos formas y dan los mismos nodos. En un cambio la
sangría no cuenta; si diría otra cosa que la lectura plana, el bloque se rechaza, y una pantalla entera escrita de nuevo
desde root con sangría la sustituye en vez de vaciarla."""
import pytest

from alfalfa.pacai import ui_lang
from alfalfa.pacai.sobre import Emisor
from alfalfa.pacai.traductor import Traductor
from alfalfa.pacai.ui import Catalogo, Vistas, partir
from tests.pacai_comun import SESION
from tests.test_pacai_ui_lang import TABLERO, catalogo

SANGRADO = '''root Stack direction=vertical gap=medium
  filtros Filters
  cifras Grid columns=4
    c_subieron Stat "Subieron" icon=subio query={"tipo":"totales","campo":"subieron"}
    c_bajaron Stat "Bajaron" icon=bajo query={"tipo":"totales","campo":"bajaron"}
  p_bajo Panel "Lo que más bajó"
    bajo_top PriceBars query={"tipo":"productos","orden":"baja","limite":6}
  fuente Text "Fuente: MIDAGRI · Gran Mercado Mayorista de Lima." style=caption'''

# El catálogo base (sin CuyMercado), el que tiene cualquier cliente.
BASE = '''root Stack direction=vertical
  resumen Card "Ventas"
    total Text "S/ 900" style=title
    nota Text "Hoy" style=muted
  stock Card "Stock"'''


def base():
    return Catalogo.de({'version': '1'}, {ui_lang.FLAG: '1'})


def plano():
    return ui_lang.traducir(TABLERO, catalogo())[0]


# -- equivalencia -----------------------------------------------------------------------------------------------
@pytest.mark.parametrize('texto', [
    SANGRADO,
    SANGRADO.replace('    ', '\t\t').replace('  ', '\t'),                      # tabuladores: uno cuenta como dos
    '\n'.join('    ' + x for x in SANGRADO.splitlines()),                       # el bloque entero sangrado
    SANGRADO.replace('\n', '\r\n'),
    SANGRADO.replace('    c_', '      c_').replace('    bajo', '      bajo'),    # un nivel saltado es un nivel
], ids=['espacios', 'tabuladores', 'todo-sangrado', 'crlf', 'nivel-saltado'])
def test_con_sangria_salen_los_mismos_nodos_y_en_el_mismo_orden(texto):
    nodos, diagnosticos = ui_lang.traducir(texto, catalogo())
    assert diagnosticos == [] and nodos == plano()


def test_sangria_y_listas_que_dicen_lo_mismo_tambien_valen():
    lineas = SANGRADO.splitlines()
    lineas[0] += ' > filtros,cifras,p_bajo,fuente'
    lineas[2] += ' > c_subieron,c_bajaron'
    nodos, diagnosticos = ui_lang.traducir('\n'.join(lineas), catalogo())
    assert diagnosticos == [] and nodos == plano()


def test_un_hijo_que_nombra_una_lista_va_donde_dice_la_lista():
    texto = 'root Stack\n  a Card "A" > x\n  b Card "B"\n    x Text "X"'
    nodos, diagnosticos = ui_lang.traducir(texto, base())
    hijos = {n['id']: n.get('children') for n in nodos}
    assert diagnosticos == [] and hijos['a'] == ['x'] and hijos['b'] is None


# -- cortes -----------------------------------------------------------------------------------------------------
def test_partida_en_cualquier_punto_acaba_igual_y_lo_publicado_solo_crece():
    texto = SANGRADO + '\n'
    esperado = plano()
    for corte in range(1, len(texto)):
        flujo = ui_lang.Flujo(catalogo())
        publicaciones = flujo.alimentar(texto[:corte]) + flujo.alimentar(texto[corte:])
        nodos, diagnosticos = flujo.cerrar()
        assert diagnosticos == [] and nodos == esperado, corte
        vistos: dict[str, list[str]] = {}
        for publicacion in publicaciones:
            for nodo in publicacion:
                antes = vistos.get(nodo['id'], [])
                assert nodo.get('children', [])[:len(antes)] == antes, corte
                vistos[nodo['id']] = nodo.get('children', [])


def test_letra_a_letra_cada_linea_se_dibuja_al_llegar():
    flujo = ui_lang.Flujo(catalogo())
    # Con sangría cada línea ya dice dónde va: en cuanto llega entera se ve, sin esperar al resto del bloque.
    for linea in SANGRADO.splitlines():
        for letra in linea + '\n':
            flujo.alimentar(letra)
        assert linea.split()[0] in flujo.publicado
    assert flujo.publicado['root']['children'] == ['filtros', 'cifras', 'p_bajo', 'fuente']
    assert flujo.cerrar() == (plano(), [])


def test_la_linea_que_aun_llega_ya_cuelga_de_su_padre():
    flujo = ui_lang.Flujo(base())
    flujo.alimentar('root Stack\n  resumen Card "Ventas"\n')
    publicado = flujo.alimentar('    total Text "S/ 9')
    resumen = next(n for n in publicado[-1] if n['id'] == 'resumen')
    assert resumen['children'] == ['total'] and publicado[-1][-1]['props'] == {'text': 'S/ 9'}


# -- tolerancias y errores ------------------------------------------------------------------------------------
def test_una_linea_al_margen_despues_de_root_cuelga_de_root_si_el_bloque_usa_sangria():
    nodos, diagnosticos = ui_lang.traducir('root Stack\n  a Text "A"\nb Text "B"\nc Card "C"\n  d Text "D"', base())
    assert diagnosticos == [] and nodos[0]['children'] == ['a', 'b', 'c'] and nodos[3]['children'] == ['d']
    # Sin ninguna sangría es la forma plana de siempre: una línea que nadie nombra sigue sin colgar de root.
    _, diagnosticos = ui_lang.traducir('root Stack > a\na Text "A"\nb Text "B"', base())
    assert [d.motivo for d in diagnosticos] == ['b no cuelga de root.']


def test_un_hijo_debajo_de_un_nodo_sin_hijos_es_un_error_y_lo_suyo_no_sube_al_abuelo():
    texto = 'root Stack\n  t Text "T"\n    x Card "X"\n      y Text "Y"\n  z Text "Z"'
    nodos, diagnosticos = ui_lang.traducir(texto, base())
    assert [n['id'] for n in nodos] == ['root', 't', 'z']
    assert diagnosticos[0].ident == 'x' and 'va más adentro que t' in diagnosticos[0].motivo
    assert any(d.ident == 'y' for d in diagnosticos)                 # cuelga de x, que no valió: no sube a root


def test_los_hijos_de_una_linea_rechazada_no_suben_a_un_root_nuevo():
    nodos, diagnosticos = ui_lang.traducir('caja Card "C" estilo=raro\n  x Text "X"\nsuelto Text "S"', base())
    assert [n['id'] for n in nodos] == ['root', 'suelto']
    assert {d.ident for d in diagnosticos} >= {'caja', 'x'}


def test_la_ultima_linea_de_un_id_decide_tambien_donde_va():
    texto = 'root Stack\n  a Card "A"\n    x Text "uno"\n  b Card "B"\n    x Text "dos"'
    flujo = ui_lang.Flujo(base())
    flujo.alimentar(texto + '\n')
    nodos, diagnosticos = flujo.cerrar()
    hijos = {n['id']: n.get('children') for n in nodos}
    assert diagnosticos == [] and hijos['a'] is None and hijos['b'] == ['x']
    assert 'x va dos veces: vale la línea 5.' in flujo.reparaciones


def test_con_sangria_se_pide_el_bloque_entero_y_se_lee_desde_cero():
    flujo = ui_lang.Flujo(base())
    flujo.alimentar(BASE.replace('style=title', 'style=gigante') + '\n')
    _, diagnosticos = flujo.cerrar()
    assert [d.ident for d in diagnosticos] == ['total']
    assert flujo.peticion(diagnosticos).startswith('Reescribe el bloque entero')
    nodos, diagnosticos = flujo.reintentar(BASE)
    assert diagnosticos == [] and nodos == ui_lang.traducir(BASE, base())[0]


# -- vistas: la sangría llega al lector, y en un cambio no se cuela ------------------------------------------------
def bloque(vistas, cuerpo, view='tablero'):
    trozo = next(t for t in partir(f'```pacai-ui-lang view={view}\n{cuerpo}\n```', lang=True) if t[0] == 'ui')
    return vistas.aplicar(trozo[1], trozo[2])


def test_partir_conserva_la_sangria():
    trozo = next(t for t in partir('```pacai-ui-lang view=x\nroot Stack\n  a Text "A"  \n```', lang=True)
                 if t[0] == 'ui')
    assert trozo[2] == ['root Stack', '  a Text "A"']


def test_una_pantalla_nueva_con_sangria_se_dibuja_entera():
    vistas = Vistas(catalogo())
    data, errores = bloque(vistas, SANGRADO)
    assert errores == [] and data['op'] == 'replace' and data['nodes'] == plano()


def test_reescribirla_entera_desde_root_con_sangria_la_sustituye_y_no_la_vacia():
    vistas = Vistas(base())
    bloque(vistas, BASE)
    data, errores = bloque(vistas, 'root Stack direction=vertical\n  stock Card "Stock"\n    hay Text "12 cajas"')
    assert errores == [] and data['op'] == 'replace'
    assert {n['id']: n.get('children') for n in data['nodes']} == {'root': ['stock'], 'stock': ['hay'], 'hay': None}
    assert vistas.reparaciones == ['tablero se escribió entera desde root con sangría: sustituye a la anterior.']


def test_un_cambio_con_sangria_que_quitaria_hijos_se_rechaza_y_la_pantalla_queda_igual():
    vistas = Vistas(base())
    bloque(vistas, BASE)
    antes = dict(vistas.vistas['tablero'].nodos)
    data, errores = bloque(vistas, 'resumen Card "Ventas de hoy"\n  total Text "S/ 950" style=title')
    assert data is None and errores[0].startswith('En un cambio la sangría no cuenta')
    assert vistas.vistas['tablero'].nodos == antes


@pytest.mark.parametrize('cuerpo', [
    'resumen Card "Ventas de hoy" > total,nota\n  total Text "S/ 950" style=title',    # la sangría repite la lista
    '  total Text "S/ 950" style=title\n  nota Text "Ayer" style=muted',               # todo el bloque sangrado igual
], ids=['repite-la-lista', 'sangria-uniforme'])
def test_un_cambio_cuya_sangria_no_dice_nada_nuevo_se_lee_plano(cuerpo):
    vistas = Vistas(base())
    bloque(vistas, BASE)
    data, errores = bloque(vistas, cuerpo)
    assert errores == [] and data['op'] == 'patch'
    assert vistas.vistas['tablero'].nodos['resumen']['children'] == ['total', 'nota']
    assert vistas.vistas['tablero'].nodos['total']['props']['text'] == 'S/ 950'


# -- el motor ---------------------------------------------------------------------------------------------------
def traductor():
    t = Traductor(Emisor('agent', SESION), perfiles=('work', 'ui'), extensiones=('alfalfa',), ui=base())
    t.empezar_turno('c_00000001')
    return t


def estructuras(mensajes, op=None):
    return [b['data'] for m in mensajes if m['type'] in ('message_delta', 'message_end')
            for b in m['payload'].get('blocks', [])
            if b['type'] == 'structured' and (op is None or b['data']['op'] == op)]


def test_el_motor_pinta_a_trozos_una_pantalla_con_sangria_y_cierra_con_la_misma():
    t = traductor()
    respuesta = 'Aquí va:\n```pacai-ui-lang view=ventas\n' + BASE + '\n```\n'
    trozos = [m for fin in range(5, len(respuesta) + 5, 5) for m in t.parcial(respuesta[:fin])]
    parches = estructuras(trozos, 'patch')
    resumen = [n.get('children') for p in parches for n in p['nodes'] if n['id'] == 'resumen']
    assert resumen[-1] == ['total', 'nota']
    fin = t.evento('evento', {'rol': 'agent', 'texto': respuesta})
    fotos = estructuras(fin, 'replace')
    assert fotos and all(f['nodes'] == ui_lang.traducir(BASE, base())[0] for f in fotos)


def test_el_motor_lee_una_pantalla_sin_valla_con_sangria():
    t = traductor()
    fin = t.evento('evento', {'rol': 'agent', 'texto': BASE + '\n'})
    datos = estructuras(fin)
    assert datos and datos[0]['view'] == 'pantalla'
    assert {n['id']: n.get('children') for n in datos[0]['nodes']}['resumen'] == ['total', 'nota']


def test_un_hijo_con_el_mismo_id_que_su_padre_es_otro_nodo_y_se_numera():
    """Visto en las respuestas medidas: `nota Form …` y debajo `nota Input …`."""
    texto = ('root Stack\n  nota Form "Nota" @submit={"send":"guardar","with":["nota"]}\n'
             '    nota Input "Nota" name=nota\n  otra Text "Fin"')
    flujo = ui_lang.Flujo(base())
    flujo.alimentar(texto + '\n')
    nodos, diagnosticos = flujo.cerrar()
    hijos = {n['id']: n.get('children') for n in nodos}
    assert diagnosticos == [] and hijos == {'root': ['nota', 'otra'], 'nota': ['nota_2'], 'nota_2': None,
                                            'otra': None}
    assert nodos[2]['props']['name'] == 'nota'                       # el campo sigue llamándose nota
    assert 'nota va dentro de otro nota: el de dentro se llama nota_2.' in flujo.reparaciones


def test_una_linea_repetida_en_su_sitio_no_cambia_nada():
    texto = 'root Stack\n  a Card "A"\n    x Text "X"\n    x Text "X"\n  b Text "B"'
    nodos, diagnosticos = ui_lang.traducir(texto, base())
    assert diagnosticos == [] and {n['id']: n.get('children') for n in nodos} == {
        'root': ['a', 'b'], 'a': ['x'], 'x': None, 'b': None}
