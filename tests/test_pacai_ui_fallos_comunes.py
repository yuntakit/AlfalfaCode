"""Los fallos más comunes que quedaban con el prompt de sangría: dos los arregla el motor (un tipo de campo que no
existe y el nombre del componente traducido delante del de verdad) y dos los explica el prompt (`with` con valores y
`open_url` con `tel:`)."""
from alfalfa.pacai import ui_lang
from alfalfa.pacai.ui import Catalogo, Vistas


def catalogo():
    return Catalogo.de({'version': '1'}, {})


def leer(bloque):
    flujo = ui_lang.Flujo(catalogo())
    flujo.alimentar(bloque + '\n')
    nodos, diagnosticos = flujo.cerrar()
    return {n['id']: n for n in nodos}, [d.texto() for d in diagnosticos], flujo.reparaciones


# -- el nombre del componente traducido delante ------------------------------------------------------------------
def test_una_palabra_que_no_es_componente_delante_de_uno_que_si_sobra():
    nodos, errores, reparaciones = leer('root Stack\n  riesgo Tabla Table columns=[{"key":"a","label":"A"}] rows=[]\n'
                                        '  avisos Lista List items=[{"id":"a","title":"A"}]')
    assert errores == []
    assert nodos['riesgo']['component'] == 'Table' and nodos['avisos']['component'] == 'List'
    assert reparaciones == ['riesgo: «Tabla» sobraba antes de Table.', 'avisos: «Lista» sobraba antes de List.']


def test_si_la_de_delante_es_un_componente_o_la_de_detras_no_sigue_siendo_un_error():
    for linea, palabra in (('t Text Hola', 'Hola'), ('t Text Card', 'Card'), ('t Cosa Otra', 'Otra')):
        nodos, errores, _ = leer('root Stack\n  ' + linea)
        assert 't' not in nodos and errores == [f'línea 2 (t): Esperaba clave=valor en «{palabra}».']


def test_tambien_en_un_cambio():
    vistas = Vistas(catalogo())
    vistas.aplicar_lang({'view': 'v', 'lang': True}, ['root Stack', '  t Text "Hola"'])
    vistas.aplicar_lang({'view': 'v', 'lang': True}, ['root Stack > t,lista', 'lista Lista List items=[]'])
    assert vistas.vistas['v'].nodos['lista']['component'] == 'List'
    assert 'lista: «Lista» sobraba antes de List.' in vistas.reparaciones


# -- un tipo de campo que no existe --------------------------------------------------------------------------------
def test_kind_time_se_pide_como_texto_con_la_forma_de_ejemplo():
    nodos, errores, reparaciones = leer('root Stack\n  hora Input "Hora" name=hora kind=time\n'
                                        '  fin Input "Fin" name=fin kind=time placeholder="18:00"\n'
                                        '  web Input "Web" name=web kind=url\n  tel Input "Teléfono" name=tel kind=tel')
    assert errores == []
    assert nodos['hora']['props'] == {'label': 'Hora', 'name': 'hora', 'kind': 'text', 'placeholder': 'HH:MM'}
    assert nodos['fin']['props']['placeholder'] == '18:00'
    assert nodos['web']['props']['placeholder'] == 'https://…' and 'placeholder' not in nodos['tel']['props']
    assert 'hora: kind=time se pide como texto.' in reparaciones and 'tel: kind=tel se pide como texto.' in reparaciones


def test_otro_tipo_que_no_existe_sigue_siendo_un_error():
    nodos, errores, _ = leer('root Stack\n  clave Input "Clave" name=clave kind=password')
    assert 'clave' not in nodos and len(errores) == 1 and "'password' is not one of" in errores[0]


# -- lo que explica el prompt --------------------------------------------------------------------------------------
def test_el_prompt_dice_que_with_lleva_campos_y_open_url_solo_https():
    manual = catalogo().manual()
    assert 'with names fields (the name of an Input or Select), never values' in manual
    assert 'give each button its own action (ver_t104) or use a List or Table, which sends the item' in manual
    assert ('open_url opens only https:// links (never tel: or mailto:): write a phone number or an email as text, '
            'not as a button.') in manual
    # El anterior no cambia.
    assert 'never values' not in Catalogo.de({'version': '1'}, {ui_lang.FLAG: 'plano'}).manual()


# -- una línea con sangría sin id ----------------------------------------------------------------------------------
BLOQUE_SIN_IDS = '''root Stack
  abiertas Card "Pistas"
    Stack direction=grid
      a Text "A"
      b Text "B"
  Table columns=[{"key":"x","label":"X"}] rows=[]
  Form "Cerrar" @submit={"send":"cerrar","with":["pista"]}
    pista Input "Pista" name=pista'''


def test_una_linea_con_sangria_sin_id_recibe_uno_y_sus_hijos_cuelgan_de_ella():
    nodos, errores, reparaciones = leer(BLOQUE_SIN_IDS)
    assert errores == []
    assert nodos['root']['children'] == ['abiertas', 'table_1', 'form_1']
    assert nodos['abiertas']['children'] == ['stack_1'] and nodos['stack_1']['children'] == ['a', 'b']
    assert nodos['form_1']['children'] == ['pista']
    assert reparaciones == ['Una línea Stack sin id: se llama stack_1.', 'Una línea Table sin id: se llama table_1.',
                            'Una línea Form sin id: se llama form_1.']


def test_llegando_a_trozos_acaba_igual():
    flujo = ui_lang.Flujo(catalogo())
    for i in range(0, len(BLOQUE_SIN_IDS), 7):
        flujo.alimentar(BLOQUE_SIN_IDS[i:i + 7])
    flujo.alimentar('\n')
    nodos, diagnosticos = flujo.cerrar()
    assert diagnosticos == [] and {n['id']: n for n in nodos} == leer(BLOQUE_SIN_IDS)[0]


def test_el_id_que_se_pone_no_choca_con_uno_escrito():
    nodos, errores, _ = leer('root Stack\n  table_1 Text "Ya existe"\n'
                             '  Table columns=[{"key":"x","label":"X"}] rows=[]')
    assert errores == [] and nodos['root']['children'] == ['table_1', 'table_2']


def test_sin_sangria_o_sin_componente_sigue_siendo_un_error():
    for bloque in ('root Stack > a\nGrid columns=2', 'root Stack\n  Tabla columns=[]', 'root Stack\n  Texto "Hola"'):
        _, errores, reparaciones = leer(bloque)
        assert any('Una línea empieza por un id' in e for e in errores) and not reparaciones


# -- @change con send en un campo ----------------------------------------------------------------------------------
def test_un_change_con_send_en_un_select_se_quita_y_el_campo_no_se_pierde():
    """Visto con Haiku en encargos en inglés: un Select para filtrar con `@change={"send":…}`. change sólo admite
    set."""
    nodos, errores, reparaciones = leer(
        'root Stack\n  estado Select "Status" name=estado options=[{"value":"a","label":"A"}] '
        '@change={"send":"filtrar_estado","with":["estado"]}\n'
        '  otro Select "Otro" name=otro options=[{"value":"a","label":"A"}] '
        '@change=[{"set":{"visto":true}},{"send":"x"}]')
    assert errores == []
    assert 'events' not in nodos['estado'] and nodos['estado']['props']['name'] == 'estado'
    assert nodos['otro']['events'] == {'change': [{'set': {'visto': True}}]}
    assert 'estado: @change no llama al modelo (sólo admite set); se quita el send.' in reparaciones


def test_un_change_con_set_sigue_igual():
    nodos, errores, reparaciones = leer('root Stack\n  e Select "S" name=e options=[{"value":"a","label":"A"}] '
                                        '@change={"set":{"visto":true}}')
    assert errores == [] and nodos['e']['events'] == {'change': {'set': {'visto': True}}} and reparaciones == []
