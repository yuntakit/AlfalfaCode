"""`Metric`, una cifra cualquiera ya escrita: no es del catálogo base, lo declara cada cliente de AlfalfaCode que sabe
dibujarlo (la app de Mac, VS Code y la demo web) con `docs/pacai/ejemplos/componente-metric.json`. Un cliente que no lo
declara nunca lo recibe."""
import json
from pathlib import Path

from alfalfa.pacai import ui_lang
from alfalfa.pacai.sobre import Emisor
from alfalfa.pacai.traductor import Traductor
from alfalfa.pacai.ui import Catalogo, errores_de
from tests.pacai_comun import SESION

RAIZ = Path(__file__).resolve().parent.parent
METRIC = json.loads((RAIZ / 'docs' / 'pacai' / 'ejemplos' / 'componente-metric.json').read_text(encoding='utf-8'))
DECLARACION = {'version': '1', 'catalog': 'base', 'actions': ['send', 'set', 'open_url'],
               'limits': {'max_nodes': 300, 'max_depth': 12}, 'components': METRIC}


def con_metric():
    return Catalogo.de(DECLARACION, {ui_lang.FLAG: '1'})


def test_la_declaracion_compartida_es_valida_y_su_ejemplo_pasa_el_catalogo():
    assert errores_de('declaration', DECLARACION) == []
    catalogo = con_metric()
    assert [n['id'] for n in catalogo.ejemplos() if n['component'] == 'Metric'] == ['abiertos']


def test_el_modelo_lo_aprende_del_manual_con_su_firma_y_su_ejemplo():
    manual = con_metric().manual()
    assert 'Metric "label" value=… detail=…' in manual
    assert '  abiertos Metric "Open tickets" value="128" detail="12 more than yesterday"' in manual
    assert 'Figures: Metric shows any figure' in manual
    assert 'written in value as text (value="1,284"); $key only reads what an Input or Select stores' in manual
    plano = Catalogo.de(DECLARACION, {ui_lang.FLAG: 'plano'}).manual()
    assert 'abiertos Metric "Tickets abiertos" value="128" detail="12 más que ayer"' in plano


def test_una_linea_de_metric_es_su_nodo():
    nodos, diagnosticos = ui_lang.traducir(
        'root Stack > vencidos\nvencidos Metric "Vencidos" value="7 de 40" detail="Desde el lunes"', con_metric())
    assert diagnosticos == []
    assert nodos[1] == {'id': 'vencidos', 'component': 'Metric',
                        'props': {'label': 'Vencidos', 'value': '7 de 40', 'detail': 'Desde el lunes'}}


def test_un_numero_sin_comillas_donde_va_texto_se_lee_como_texto_y_se_anota():
    flujo = ui_lang.Flujo(con_metric())
    flujo.alimentar('root Stack > a,b\na Metric "Vencidos" value=7\nb Metric "Margen" value=12.5\n')
    nodos, diagnosticos = flujo.cerrar()
    assert diagnosticos == [] and [n['props']['value'] for n in nodos[1:]] == ['7', '12.5']
    assert 'a: value=7 se lee como texto.' in flujo.reparaciones
    # Sólo números: un booleano, una lista o un objeto siguen siendo un error.
    for valor in ('true', '[7]', '{"n":7}'):
        _, diagnosticos = ui_lang.traducir(f'root Stack > a\na Metric "Vencidos" value={valor}', con_metric())
        assert [d.ident for d in diagnosticos] == ['a'], valor


def test_en_un_cambio_tambien_y_queda_en_los_avisos():
    antes = {n['id']: n for n in ui_lang.traducir('root Stack > a\na Metric "Vencidos" value="7"', con_metric())[0]}
    cambio, diagnosticos = ui_lang.aplicar_cambio(antes, 'a Metric "Vencidos" value=8', con_metric())
    assert diagnosticos == [] and cambio.nodos['a']['props']['value'] == '8'
    assert 'a: value=8 se lee como texto.' in cambio.avisos


def test_un_cliente_que_no_lo_declara_no_lo_recibe():
    _, diagnosticos = ui_lang.traducir('root Stack > a\na Metric "Vencidos" value="7"',
                                       Catalogo.de({'version': '1'}, {ui_lang.FLAG: '1'}))
    assert [d.ident for d in diagnosticos] == ['a']
    assert 'Metric' not in ui_lang.prompt(Catalogo.de({'version': '1'}, {ui_lang.FLAG: '1'}))


def test_el_motor_manda_el_nodo_al_cliente_que_lo_declara():
    t = Traductor(Emisor('agent', SESION), perfiles=('work', 'ui'), extensiones=('alfalfa',), ui=con_metric())
    t.empezar_turno('c_00000001')
    fin = t.evento('evento', {'rol': 'agent', 'texto': '```pacai-ui-lang view=tickets\nroot Stack\n'
                                                         '  abiertos Metric "Abiertos" value=128\n```\n'})
    datos = [b['data'] for m in fin for b in m['payload'].get('blocks', []) if b.get('type') == 'structured']
    assert datos and datos[-1]['nodes'][1] == {'id': 'abiertos', 'component': 'Metric',
                                               'props': {'label': 'Abiertos', 'value': '128'}}


def test_la_demo_web_declara_el_mismo_archivo():
    servidor = (RAIZ / 'docs' / 'demos' / 'pacai-ui' / 'servidor.mjs').read_text(encoding='utf-8')
    assert "'componente-metric.json'" in servidor and 'components: PROPIOS' in servidor
