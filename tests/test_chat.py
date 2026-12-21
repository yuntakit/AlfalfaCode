"""`alfalfa --chat`: respuestas de un modelo sin agente, con los proveedores y los topes de AlfalfaCode."""
import asyncio
import io
import json

import httpx
import pytest

from alfalfa import chat
from alfalfa.proveedores import anthropic, llavero

CLAVE = 'sk-ant-prueba-chat-123'


def sse(*eventos):
    return ''.join('event: ' + e['type'] + '\ndata: ' + json.dumps(e) + '\n\n' for e in eventos).encode()


def respuesta_claude(texto='', stop='end_turn', entrada=800, salida=40, categoria=None):
    eventos = [{'type': 'message_start', 'message': {
        'id': 'msg_1', 'type': 'message', 'role': 'assistant', 'model': 'claude-haiku-5-5', 'content': [],
        'usage': {'input_tokens': entrada, 'cache_creation_input_tokens': 0, 'cache_read_input_tokens': 0,
                  'output_tokens': 1}}}]
    if texto:
        eventos += [{'type': 'content_block_start', 'index': 0, 'content_block': {'type': 'text', 'text': ''}},
                    {'type': 'content_block_delta', 'index': 0, 'delta': {'type': 'text_delta', 'text': texto}},
                    {'type': 'content_block_stop', 'index': 0}]
    delta = {'stop_reason': stop, 'stop_sequence': None}
    if categoria:
        delta['stop_details'] = {'type': 'refusal', 'category': categoria, 'explanation': None}
    eventos += [{'type': 'message_delta', 'delta': delta, 'usage': {'output_tokens': salida}},
                {'type': 'message_stop'}]
    return sse(*eventos)


@pytest.fixture
def claude(monkeypatch):
    """La API de mensajes en memoria: guarda los cuerpos y devuelve las respuestas en orden."""
    def con(*respuestas):
        cuerpos, cola = [], list(respuestas)

        def api(request):
            cuerpos.append(json.loads(request.content))
            return httpx.Response(200, content=cola.pop(0), headers={'content-type': 'text/event-stream'})
        real = anthropic.Transporte.__init__

        def init(self, proveedor, url, clave, tarea=None, timeout=None, transporte=None):
            real(self, proveedor, url, clave, tarea, timeout, httpx.MockTransport(api))
        monkeypatch.setattr(anthropic.Transporte, '__init__', init)
        llavero.guardar('anthropic', CLAVE)
        return cuerpos
    return con


def pedir(charla, *lineas):
    entrada = io.StringIO(''.join(json.dumps(x) + '\n' if not isinstance(x, str) else x + '\n' for x in lineas))
    salida = io.StringIO()
    asyncio.run(chat.servir(charla, entrada, salida))
    return [json.loads(x) for x in salida.getvalue().splitlines()]


def test_responde_sin_agente_ni_herramientas_y_cuenta_el_coste(tmp_path, claude):
    cuerpos = claude(respuesta_claude('Con un servidor de prueba y el registro de peticiones.'))
    charla = chat.Charla(tmp_path / 'home')
    [r] = pedir(charla, {'id': 'c1', 'model': 'anthropic/claude-haiku-5-5', 'system': 'Eres Claudia.',
                         'prompt': '¿Cómo pruebo un webhook?', 'max_tokens': 200, 'user': 'a1b2c3'})
    assert r['ok'] and r['id'] == 'c1' and r['text'].startswith('Con un servidor')
    assert r['refusal'] is False and r['truncated'] is False and r['model'] == 'anthropic/claude-haiku-5-5'
    assert r['input_tokens'] == 800 and r['output_tokens'] == 40
    assert r['cost_usd'] == pytest.approx((800 * 0.10 + 40 * 0.50) / 1_000_000)
    [cuerpo] = cuerpos
    # Sólo lo que mandó la app: ni el prompt del agente ni herramientas.
    assert 'tools' not in cuerpo
    assert cuerpo['system'][0]['text'] == 'Eres Claudia.'
    assert cuerpo['messages'] == [{'role': 'user', 'content': [{'type': 'text', 'text': '¿Cómo pruebo un webhook?'}]}]
    assert cuerpo['max_tokens'] == 200 and cuerpo['output_config']['effort'] == 'low'
    assert cuerpo['metadata'] == {'user_id': 'a1b2c3'}
    # Lo gastado cuenta en el registro del mes de este Mac.
    assert charla.presupuesto.gastado_mes() == pytest.approx(r['cost_usd'])


def test_un_rechazo_llega_marcado_y_sin_texto(tmp_path, claude):
    claude(respuesta_claude(stop='refusal', categoria='general_harms'))
    [r] = pedir(chat.Charla(tmp_path / 'home'), {'model': 'anthropic/claude-haiku-5-5', 'prompt': 'algo'})
    assert r['ok'] and r['refusal'] is True and r['refusal_category'] == 'general_harms' and r['text'] == ''


def test_el_tope_de_gasto_corta_antes_de_pedir(tmp_path, claude):
    cuerpos = claude(respuesta_claude('uno', entrada=200_000 - 1, salida=10))
    charla = chat.Charla(tmp_path / 'home', presupuesto='0.01')
    primera, segunda = pedir(charla, {'model': 'anthropic/claude-haiku-5-5', 'prompt': 'a'},
                             {'id': 7, 'model': 'anthropic/claude-haiku-5-5', 'prompt': 'b'})
    assert primera['ok'] and primera['cost_usd'] > 0.01
    assert segunda == {'id': 7, 'ok': False, 'kind': 'budget', 'error': segunda['error']}
    assert 'presupuesto' in segunda['error'].lower()
    assert len(cuerpos) == 1


def test_sin_usuario_no_se_manda_metadata_y_el_historial_se_respeta(tmp_path, claude):
    cuerpos = claude(respuesta_claude('Sí.'))
    [r] = pedir(chat.Charla(tmp_path / 'home', 'anthropic/claude-haiku-5-5'),
                {'messages': [{'role': 'user', 'content': 'Hola'}, {'role': 'assistant', 'content': 'Hola, Eva'},
                              {'role': 'user', 'content': '¿Seguro?'}]})
    assert r['ok'] and 'metadata' not in cuerpos[0]
    assert [m['role'] for m in cuerpos[0]['messages']] == ['user', 'assistant', 'user']


class ProveedorFalso:
    """Un proveedor sin precio (como Ollama Cloud) que contesta en el formato de Ollama."""
    id = 'ollama'
    nombre = 'Ollama'

    def __init__(self, configurado=True, estado=200):
        self.pedidos, self._configurado, self.estado = [], configurado, estado

    def configurado(self):
        return self._configurado

    def falta(self):
        return 'Falta la clave de Ollama.'

    def precio(self, modelo):
        return None

    def secretos(self):
        return ['clave-secreta']

    def cliente(self, timeout, tarea=None, al_cambiar_cuota=None):
        def api(request):
            self.pedidos.append(json.loads(request.content))
            if self.estado != 200:
                return httpx.Response(self.estado, json={'error': 'falló con clave-secreta'})
            return httpx.Response(200, json={'message': {'role': 'assistant', 'content': 'técnico'},
                                             'done': True, 'done_reason': 'stop',
                                             'prompt_eval_count': 50, 'eval_count': 2})
        return httpx.AsyncClient(base_url='http://ollama.invalid', transport=httpx.MockTransport(api))


def test_ollama_sin_precio_no_gasta_y_respeta_think(tmp_path):
    falso = ProveedorFalso()
    charla = chat.Charla(tmp_path / 'home', presupuesto='0.000001', para_modelo=lambda m: (falso, 'gemma4:31b-cloud'))
    [r] = pedir(charla, {'model': 'gemma4:31b-cloud', 'prompt': 'clasifica', 'think': False, 'user': 'x1'})
    assert r['ok'] and r['text'] == 'técnico' and r['cost_usd'] is None
    [pedido] = falso.pedidos
    assert pedido['think'] is False and pedido['stream'] is False and pedido['options'] == {'num_predict': 512}
    # El identificador del espectador sólo va a Anthropic.
    assert 'alfalfa_usuario' not in pedido


def test_los_errores_no_tumban_el_proceso_ni_dejan_ver_la_clave(tmp_path):
    caido = ProveedorFalso(estado=500)
    charla = chat.Charla(tmp_path / 'home', para_modelo=lambda m: (caido, 'm'))
    respuestas = pedir(charla, 'no es json', {'id': 'a', 'model': 'm'}, {'id': 'b', 'model': 'm', 'prompt': 'x',
                                                                         'user': 'Eva García'},
                       {'id': 'c', 'model': 'm', 'prompt': 'x'})
    assert [r['kind'] for r in respuestas] == ['request', 'request', 'request', 'model']
    assert respuestas[1]['id'] == 'a' and respuestas[3]['status'] == 500
    assert 'clave-secreta' not in respuestas[3]['error'] and '***' in respuestas[3]['error']


def test_un_proveedor_sin_configurar_lo_dice(tmp_path):
    charla = chat.Charla(tmp_path / 'home', para_modelo=lambda m: (ProveedorFalso(configurado=False), 'm'))
    [r] = pedir(charla, {'model': 'm', 'prompt': 'x'})
    assert r == {'id': None, 'ok': False, 'kind': 'provider', 'error': 'Falta la clave de Ollama.'}


def test_la_opcion_no_se_mezcla_con_un_encargo():
    from alfalfa.terminal import main
    with pytest.raises(SystemExit):
        main(['--chat', 'haz algo'])
