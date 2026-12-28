import asyncio
import hashlib
import json
import time
from urllib.parse import parse_qs, urlsplit

import httpx
import jwt
import pytest
from cryptography.hazmat.primitives.asymmetric import rsa

from alfalfa import proveedores
from alfalfa.proveedores import chatgpt, llavero, openai
from alfalfa.proveedores.conectar import ErrorAlConectar

CLIENTE = 'oaiapp_prueba'
MODELO = 'gpt-6.2-sol'
SCOPES = ' '.join(chatgpt.SCOPES)


@pytest.fixture
def almacen(monkeypatch, tmp_path):
    monkeypatch.setattr(llavero, '_almacen', {})
    monkeypatch.setenv('ALFALFA_HOME', str(tmp_path / 'alfalfa'))


def tokens(id_token=None, *, scope=SCOPES):
    return dict(access_token='acceso-de-prueba', refresh_token='renovacion-de-prueba',
                token_type='Bearer', expires_in=600, id_token=id_token, scope=scope)


@pytest.mark.parametrize('nonce_incorrecto', [False, True])
def test_inicio_oauth_oficial_con_pkce_y_oidc(almacen, monkeypatch, nonce_incorrecto):
    clave = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    jwk = jwt.algorithms.RSAAlgorithm.to_jwk(clave.public_key(), as_dict=True)
    jwk['kid'] = 'prueba'
    pedido = {}

    def abrir(url):
        assert url.startswith(chatgpt.AUTORIZAR + '?')
        pedido.update({k: v[0] for k, v in parse_qs(urlsplit(url).query).items()})
        assert pedido['client_id'] == 'dynamic_agent_client'
        assert pedido['agent_name_hint'] == 'AlfalfaCode'
        assert pedido['redirect_uri'].startswith('http://127.0.0.1:')
        assert pedido['redirect_uri'].endswith('/auth/callback')
        assert pedido['ext_agent_host_id'].startswith('urn:uuid:')
        assert pedido['scope'] == SCOPES and pedido['resource'] == chatgpt.RECURSO
        with httpx.Client(trust_env=False) as cliente:
            assert cliente.get(pedido['redirect_uri'], params={'state': 'ajeno', 'code': 'ajeno'}).status_code == 400
            cliente.get(pedido['redirect_uri'], params={'state': pedido['state'], 'code': 'codigo-de-prueba',
                                                       'client_id': CLIENTE}).raise_for_status()

    def http(request):
        if str(request.url) == chatgpt.JWKS:
            return httpx.Response(200, json={'keys': [jwk]})
        assert str(request.url) == chatgpt.TOKEN
        campos = parse_qs(request.content.decode())
        assert campos['client_id'] == [CLIENTE] and campos['redirect_uri'] == [pedido['redirect_uri']]
        assert campos['grant_type'] == ['authorization_code'] and campos['resource'] == [chatgpt.RECURSO]
        digest = hashlib.sha256(campos['code_verifier'][0].encode()).digest()
        from base64 import urlsafe_b64encode
        assert pedido['code_challenge'] == urlsafe_b64encode(digest).decode().rstrip('=')
        id_token = jwt.encode({'iss': chatgpt.AUTORIDAD, 'aud': CLIENTE, 'sub': 'prueba@example.invalid',
                               'exp': int(time.time()) + 600,
                               'nonce': 'otro' if nonce_incorrecto else pedido['nonce']},
                              clave, algorithm='RS256', headers={'kid': 'prueba'})
        return httpx.Response(200, json=tokens(id_token))

    monkeypatch.setattr(chatgpt, '_http', lambda: httpx.Client(transport=httpx.MockTransport(http)))
    if nonce_incorrecto:
        with pytest.raises(ErrorAlConectar, match='verificar la identidad'):
            chatgpt.conectar(abrir=abrir)
        assert not chatgpt.ChatGPT().configurado()
    else:
        assert chatgpt.conectar(abrir=abrir) == {'proveedor': 'chatgpt', 'modelo': None}
        assert chatgpt.acceso() == 'acceso-de-prueba'
        estado = chatgpt.ChatGPT().estado()
        assert estado['configurado'] and 'acceso-de-prueba' not in json.dumps(estado)


def test_renueva_y_revoca_sin_volver_a_usar_la_credencial_anterior(almacen, monkeypatch):
    chatgpt._guardar(chatgpt._tokens(tokens()) | {'client_id': CLIENTE, 'host': 'host', 'vence': 0})
    peticiones = []

    def http(request):
        datos = parse_qs(request.content.decode())
        peticiones.append((str(request.url), datos))
        assert datos['client_id'] == [CLIENTE]
        if str(request.url) == chatgpt.TOKEN:
            assert datos['refresh_token'] == ['renovacion-de-prueba'] and 'scope' not in datos
            nuevos = dict(tokens(), access_token='acceso-nuevo', refresh_token='renovacion-nueva')
            return httpx.Response(200, json=nuevos)
        assert str(request.url) == chatgpt.REVOCAR and datos['token'] == ['renovacion-nueva']
        return httpx.Response(200)

    monkeypatch.setattr(chatgpt, '_http', lambda: httpx.Client(transport=httpx.MockTransport(http)))
    assert chatgpt.acceso() == chatgpt.acceso() == 'acceso-nuevo'
    assert len(peticiones) == 1
    assert chatgpt.desconectar()
    assert len(peticiones) == 2 and not chatgpt.ChatGPT().configurado()
    assert chatgpt._leer()['host'] == 'host'
    assert 'renovacion-nueva' not in chatgpt._archivo().read_text()
    assert chatgpt._archivo().stat().st_mode & 0o777 == 0o600


@pytest.fixture
def conexion_sin_clave(almacen):
    """Conectado, pero sin la clave que cifra los tokens: un Llavero nuevo, o el archivo de claves borrado."""
    chatgpt._guardar(chatgpt._tokens(tokens()) | {'client_id': CLIENTE, 'host': 'host', 'vence': 0})
    llavero._almacen.clear()
    with pytest.raises(ErrorAlConectar, match='alfalfa --connect chatgpt'):
        chatgpt.acceso()


def test_sin_su_clave_se_puede_conectar_otra_vez(conexion_sin_clave):
    def abrir(_):
        raise ErrorAlConectar('llegó al navegador')

    with pytest.raises(ErrorAlConectar, match='llegó al navegador'):
        chatgpt.conectar(abrir=abrir)
    assert not chatgpt.ChatGPT().configurado()


def test_sin_su_clave_se_puede_desconectar(conexion_sin_clave):
    assert chatgpt.desconectar() is False  # lo que habría que revocar no se puede leer: se avisa
    assert not chatgpt.ChatGPT().configurado() and not chatgpt._archivo().exists()


def test_sin_su_clave_los_demas_proveedores_siguen_en_la_lista(conexion_sin_clave, monkeypatch):
    class Otro:
        id, nombre = 'otro', 'Otro'

        def configurado(self):
            return True

        def modelos(self):
            return [{'name': 'otro/modelo'}]

    monkeypatch.setattr(proveedores, 'disponibles', lambda: [chatgpt.ChatGPT(), Otro()])
    modelos, fallos = proveedores.listar_modelos()
    assert 'otro/modelo' in [m['name'] for m in modelos]
    assert fallos == {'chatgpt': 'No se pudo consultar Plan de ChatGPT.'}


@pytest.mark.parametrize('evento, estado', [
    ({'type': 'response.completed', 'response': {'status': 'completed', 'output': [
        {'type': 'function_call', 'name': 'read_file', 'arguments': '{"path":"README.md"}', 'call_id': 'call_1'}]}},
     200),
    ({'type': 'response.failed',
      'response': {'error': {'code': 'subscription_sharing_usage_limit_exceeded', 'message': 'dato-privado'}}}, 403),
    ({'type': 'response.output_text.delta', 'delta': 'parcial'}, 502),
])
def test_responses_de_plan_respeta_el_contrato_y_devuelve_herramientas_al_motor(monkeypatch, evento, estado):
    monkeypatch.setattr(chatgpt, 'acceso', lambda: 'acceso-de-prueba')

    def http(request):
        assert str(request.url) == chatgpt.RECURSO + '/responses'
        assert request.headers['Authorization'] == 'Bearer acceso-de-prueba'
        datos = json.loads(request.content)
        assert datos['model'] == MODELO and datos['stream'] is True and datos['store'] is False
        assert 'max_output_tokens' not in datos
        assert datos['tools'][0]['name'] == 'read_file' and datos['tools'][0]['type'] == 'function'
        return httpx.Response(200, text='data: ' + json.dumps(evento) + '\n\ndata: [DONE]\n')

    async def turno():
        async with httpx.AsyncClient(base_url='https://local.invalid',
                                     transport=chatgpt.Transporte(5, transporte=httpx.MockTransport(http))) as cliente:
            return await cliente.post('/api/chat', json={
                'model': MODELO, 'messages': [{'role': 'user', 'content': 'Lee el README'}],
                'options': {'num_predict': 100}, 'tools': [{'function': {'name': 'read_file'}}]})

    respuesta = asyncio.run(turno())
    assert respuesta.status_code == estado
    if estado == 200:
        llamada, = respuesta.json()['message']['tool_calls']
        assert llamada['function'] == {'name': 'read_file', 'arguments': {'path': 'README.md'}}
    assert 'dato-privado' not in respuesta.text


def test_catalogo_usa_los_modelos_visibles_de_la_cuenta(almacen, monkeypatch):
    chatgpt._guardar(chatgpt._tokens(tokens()))
    def http(request):
        assert str(request.url) == chatgpt.RECURSO + '/models'
        return httpx.Response(200, json={'models': [
            {'slug': MODELO, 'display_name': 'Sol del plan', 'visibility': 'list'},
            {'slug': 'otro', 'visibility': 'hidden'}]})
    monkeypatch.setattr(chatgpt, 'cliente_de_lista', lambda: httpx.Client(transport=httpx.MockTransport(http)))
    proveedor, modelo = proveedores.para_modelo('chatgpt/' + MODELO)
    fila, = proveedor.modelos()
    assert modelo == MODELO and fila['name'] == 'chatgpt/' + MODELO and proveedor.precio(modelo) is None
    # El tramo de la API decide cuándo compactar, sin que el plan parezca cobrar por token.
    assert 'precio' not in fila and fila['herramientas'] and fila['ventana'] <= chatgpt.VENTANA_DEL_PLAN


def test_la_ventana_es_la_del_plan_y_no_la_de_la_api(monkeypatch):
    """Con los 1,05M de la API, Contexto completo compactaba a los 945.000: el plan admite menos."""
    from alfalfa import catalogo
    ventanas = {'gpt-6.2-sol': 1_050_000, 'corto': 400_000}
    monkeypatch.setattr(catalogo, 'ficha', lambda p, m, *a, **k: {'ventana': ventanas[m]})
    assert openai.mostrar('gpt-6.2-sol')['model_info']['openai.context_length'] == 1_050_000
    assert chatgpt.mostrar('corto')['model_info']['openai.context_length'] == 400_000

    async def show():
        async with httpx.AsyncClient(base_url='https://local.invalid', transport=chatgpt.Transporte(5)) as cliente:
            return (await cliente.post('/api/show', json={'model': 'gpt-6.2-sol'})).json()
    assert asyncio.run(show())['model_info']['openai.context_length'] == chatgpt.VENTANA_DEL_PLAN


def test_el_plan_compacta_por_el_tramo_de_la_api_sin_cobrar_por_token(monkeypatch):
    """Antes `tarifa` salía de `precio`, que en el plan es None: compactaba al 90 % de la ventana."""
    from alfalfa import catalogo
    precio = {'entrada': 2, 'salida': 10, 'cache_lectura': 0.1,
              'tramo': {'desde': 272_000, 'entrada': 4, 'salida': 15, 'cache_lectura': 0.2}}
    fichas = {'gpt-6.2-sol': {'id': 'gpt-6.2-sol', 'nombre': 'GPT-6.2 Sol', 'precio': precio}}
    monkeypatch.setattr(catalogo, 'ficha', lambda p, m, *a, **k: fichas.get(m) if p == 'openai' else None)
    plan = chatgpt.ChatGPT()
    esperada = {'desde': 272_000, 'entrada': 2.0, 'salida': 1.5, 'orientativa': True}
    assert plan.precio('gpt-6.2-sol') is None and plan.precio_de_referencia('gpt-6.2-sol') == precio
    assert plan.tarifa('gpt-6.2-sol') == esperada
    assert plan._tramo('gpt-6.2-sol', 1_050_000) == {'barato_hasta': 272_000,
                                                     'tarifa_larga': {'entrada': 2.0, 'salida': 1.5}}
    assert plan._tramo('gpt-6.2-sol', 272_000) == {}
    assert plan._precio_api('gpt-6.2-sol') == {'precio_api': {'entrada': 2, 'salida': 10}}
    # Un catálogo que aún no trae el modelo: la tabla propia. Un modelo que nadie describe: sin inventar tramo.
    fichas.clear()
    assert plan.tarifa('gpt-6.2-sol') == esperada and plan.precio_de_referencia('gpt-6.2-sol') is None
    assert plan.tarifa('gpt-6.2-astra') == esperada
    assert plan.tarifa('gpt-desconocido') is None
