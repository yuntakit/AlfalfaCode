import asyncio
import base64
import json
from types import SimpleNamespace
from unittest.mock import AsyncMock

import httpx
import pytest

from alfalfa.permisos.modos import AprobacionConModo
from alfalfa.proveedores.nativo import imagenes
from alfalfa.proveedores.nativo.herramientas import TOOLS, WorkspaceTools

PNG = base64.b64decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+'
                       'kX2kAAAAASUVORK5CYII=')
ARGS = {'prompt': 'Un zorro en la nieve', 'path': 'zorro.png'}


@pytest.fixture
def tools(tmp_path, monkeypatch):
    monkeypatch.setattr(imagenes.ajustes, 'openai_clave', lambda: 'clave-ficticia')
    monkeypatch.setattr(imagenes.contenido_externo, 'secretos', lambda runtime: ())
    rt = SimpleNamespace(task={'cwd': str(tmp_path), 'modo': 'omitir'}, manager=SimpleNamespace(),
                         state={}, save=lambda: None, excluded_tools=(), tool_specs=TOOLS, image_provider='openai')
    rt.manager.task = rt.task
    rt.approve = AprobacionConModo(AsyncMock(return_value='una_vez'), rt.manager)
    return WorkspaceTools(rt)


def respuesta(status=200):
    return httpx.Response(status, json={'data': [{'b64_json': base64.b64encode(PNG).decode()}],
                                        'usage': {'input_tokens': 20, 'output_tokens': 1500, 'total_tokens': 1520}})


def responder(monkeypatch, atender):
    """Cambia la API de OpenAI por `atender`, sin red, y devuelve las peticiones que le llegan."""
    peticiones = []

    def guardar(request):
        peticiones.append(request)
        return atender(request)

    cliente = httpx.AsyncClient(transport=httpx.MockTransport(guardar))
    monkeypatch.setattr(imagenes.httpx, 'AsyncClient', lambda **kwargs: cliente)
    return peticiones


@pytest.mark.asyncio
async def test_generacion_aprueba_cada_envio_y_reporta_costo(tools, monkeypatch):
    peticiones = []
    aprobaciones = tools.runtime.approve.interior

    def atender(request):
        assert aprobaciones.await_count == len(peticiones) + 1
        assert str(request.url) == imagenes.URL
        assert request.headers['authorization'] == 'Bearer clave-ficticia'
        assert json.loads(request.content) == {'model': 'gpt-image-2.6-flare', 'prompt': ARGS['prompt'], 'n': 1,
                                               'output_format': 'png', 'size': '1024x1024', 'quality': 'medium'}
        peticiones.append(request)
        return respuesta()

    cliente = httpx.AsyncClient(transport=httpx.MockTransport(atender))
    monkeypatch.setattr(imagenes.httpx, 'AsyncClient', lambda **kwargs: cliente)
    informe = await tools.call('generate_image', ARGS)
    assert (tools.root / ARGS['path']).read_bytes() == PNG
    assert informe['width'] == informe['height'] == 1
    # Con los tokens que dice la respuesta (1500 de imagen y 20 de texto), no con los estimados de antes.
    assert informe['estimated_cost']['estimated_total'] == '0.045100'
    assert informe['usage']['total_tokens'] == 1520 and informe['model'] == 'gpt-image-2.6-flare'
    assert tools.runtime.state['changes'][0]['after'] == informe['sha256']
    permiso = aprobaciones.await_args.args[0]
    assert 'gpt-image-2.6-flare. Salida: USD 0.043 estimados (1449 tokens' in permiso['purpose']
    assert 'No es el cargo final' in permiso['purpose'] and permiso['argv'][-1] == ARGS['prompt']
    assert 'prefijo' not in permiso and permiso['para_sesion'] is True
    monkeypatch.setattr(imagenes, 'solicitar', AsyncMock(return_value=respuesta().json()))
    await tools.call('generate_image', dict(ARGS, path='otro.png'))
    assert aprobaciones.await_count == 2


@pytest.mark.asyncio
async def test_rechazo_y_cancelacion_no_envian(tools, monkeypatch):
    enviar = AsyncMock()
    monkeypatch.setattr(imagenes, 'solicitar', enviar)
    tools.runtime.approve.interior.return_value = False
    with pytest.raises(ValueError, match='rechazada'):
        await tools.call('generate_image', ARGS)
    listo = asyncio.Event()

    async def esperar(_):
        listo.set()
        await asyncio.Future()

    tools.runtime.approve.interior.side_effect = esperar
    llamada = asyncio.create_task(tools.call('generate_image', ARGS))
    await listo.wait()
    llamada.cancel()
    with pytest.raises(asyncio.CancelledError):
        await llamada
    enviar.assert_not_awaited()
    assert not (tools.root / ARGS['path']).exists()


@pytest.mark.asyncio
@pytest.mark.parametrize('args', [dict(ARGS, path='../escape.png'), dict(ARGS, path='existe.png'),
                                 dict(ARGS, path='enlace.png'), dict(ARGS, quality='auto')])
async def test_destinos_y_opciones_invalidas(tools, args):
    (tools.root / 'existe.png').write_bytes(b'original')
    (tools.root / 'enlace.png').symlink_to(tools.root / 'existe.png')
    with pytest.raises(ValueError):
        await tools.call('generate_image', args)
    tools.runtime.approve.interior.assert_not_awaited()
    assert (tools.root / 'existe.png').read_bytes() == b'original'


@pytest.mark.asyncio
@pytest.mark.parametrize('cambio', [{'modo': 'plan'}, {'review': True}, {'subagente_de': 'raiz'}])
async def test_sesiones_restringidas(tools, cambio):
    tools.runtime.task.update(cambio)
    with pytest.raises(ValueError, match='deshabilitada'):
        await tools.call('generate_image', ARGS)
    tools.runtime.approve.interior.assert_not_awaited()


@pytest.mark.asyncio
async def test_fallo_de_red_no_se_reintenta(tools, monkeypatch):
    def atender(request):
        raise httpx.ReadTimeout('timeout simulado', request=request)

    peticiones = responder(monkeypatch, atender)
    with pytest.raises(ValueError, match='pudo cobrarla; no se reintentó'):
        await tools.call('generate_image', ARGS)
    assert len(peticiones) == 1
    assert not (tools.root / ARGS['path']).exists()


@pytest.mark.parametrize('modelo,size,quality,aviso', [
    # La tabla de https://developers.openai.com/api/docs/guides/image-generation#calculating-costs
    ('gpt-image-2.6-flare', '1024x1024', 'low', 'USD 0.025 estimados (824 tokens'),
    ('gpt-image-2.6-sunburst', '1536x1024', 'medium', 'USD 0.034 estimados (1132 tokens'),
    ('gpt-image-2.6-sunburst', '1024x1024', 'high', 'USD 0.053 estimados (1756 tokens'),
    ('gpt-image-2.5-flare', '1024x1024', 'medium', 'USD 0.013 estimados (439 tokens'),
    ('gpt-image-2.5-sunburst', '1024x1536', 'low', 'USD 0.005 estimados (158 tokens'),
    ('gpt-image-2.5-sunburst-2026-09-08', '1024x1536', 'high', 'USD 0.041 estimados (1372 tokens')])
async def test_el_modelo_elegido_se_pide_y_se_estima_con_sus_tokens(tools, monkeypatch, modelo, size, quality, aviso):
    imagenes.configurar(openai=modelo)
    peticiones = responder(monkeypatch, lambda request: respuesta())
    informe = await tools.call('generate_image', dict(ARGS, size=size, quality=quality))
    permiso = tools.runtime.approve.interior.await_args.args[0]
    assert aviso in permiso['purpose'] and modelo in permiso['purpose'] and permiso['argv'][2] == modelo
    assert [json.loads(p.content)['model'] for p in peticiones] == [informe['model']] == [modelo]


async def test_sin_los_tokens_de_la_respuesta_vale_lo_estimado(tools, monkeypatch):
    sin_uso = {'data': respuesta().json()['data']}
    responder(monkeypatch, lambda request: httpx.Response(200, json=sin_uso))
    informe = await tools.call('generate_image', ARGS)
    coste = informe['estimated_cost']
    assert coste['estimated_output'] == '0.04347' and coste['estimated_total'] is None and informe['usage'] == {}


async def test_de_un_modelo_que_no_conoce_no_se_inventa_el_precio(tools, monkeypatch):
    imagenes.configurar(openai='gpt-image-3')
    peticiones = responder(monkeypatch, lambda request: respuesta())
    informe = await tools.call('generate_image', ARGS)
    proposito = tools.runtime.approve.interior.await_args.args[0]['purpose']
    assert 'gpt-image-3' in proposito and 'no sabe cuánto gasta' in proposito and imagenes.TARIFAS in proposito
    assert 'USD' not in proposito
    assert json.loads(peticiones[0].content)['model'] == 'gpt-image-3'
    assert informe['usage']['output_tokens'] == 1500
    assert [informe['estimated_cost'][c] for c in ('estimated_output', 'estimated_text_input', 'estimated_total')] \
        == [None] * 3


@pytest.mark.parametrize('estado,cuerpo', [
    (404, {'error': {'message': 'The model `gpt-image-1.5` has been deprecated', 'code': 'model_not_found'}}),
    (404, 'sin JSON'),
    (403, {'error': {'message': 'Project `proj_ficticio` does not have access', 'code': 'model_not_found'}}),
    (400, {'error': {'message': "Invalid value: 'gpt-image-1.5'.", 'param': 'model', 'code': 'invalid_value'}})])
async def test_un_modelo_retirado_dice_donde_cambiarlo(tools, monkeypatch, estado, cuerpo):
    imagenes.configurar(openai='gpt-image-1.5')
    peticiones = responder(monkeypatch, lambda request: httpx.Response(estado, json=cuerpo))
    with pytest.raises(ValueError) as fallo:
        await tools.call('generate_image', ARGS)
    texto = str(fallo.value)
    assert f'HTTP {estado}' in texto and '«gpt-image-1.5» no existe, está retirado o tu clave no puede usarlo' in texto
    assert 'como gpt-image-2.6-flare' in texto and 'Ajustes ▸ Proveedores' in texto and '--openai-image-model' in texto
    assert 'proj_' not in texto                                # lo que contesta OpenAI no se repite
    assert len(peticiones) == 1 and not (tools.root / ARGS['path']).exists()


async def test_si_falla_el_de_por_defecto_propone_otro(tools, monkeypatch):
    responder(monkeypatch, lambda request: httpx.Response(404))
    with pytest.raises(ValueError, match='«gpt-image-2.6-flare» no existe.*como gpt-image-2.6-sunburst'):
        await tools.call('generate_image', ARGS)


@pytest.mark.parametrize('estado,cuerpo,mensaje', [
    (400, {'error': {'type': 'image_generation_user_error', 'code': 'moderation_blocked'}}, 'moderada'),
    (400, {'error': {'param': 'size', 'code': 'invalid_value'}}, 'no admitida'),
    (400, {'error': {'param': 'model', 'relleno': 'x' * imagenes.MAX_FALLO}}, 'no admitida'),
    (400, ['no es un objeto'], 'no admitida'), (400, {'error': 'sólo texto'}, 'no admitida'),
    (401, {'error': {'code': 'invalid_api_key'}}, 'clave inválida'),
    (403, {'error': {'message': 'Your organization must be verified', 'param': 'model'}}, 'verificación de la org'),
    (429, {'error': {'code': 'credit_balance_exhausted'}}, 'límite de uso o cuota'),
    (500, {}, 'el cargo no se pudo confirmar')])
async def test_los_demas_fallos_no_culpan_al_modelo(tools, monkeypatch, estado, cuerpo, mensaje):
    responder(monkeypatch, lambda request: httpx.Response(estado, json=cuerpo))
    with pytest.raises(ValueError, match=mensaje) as fallo:
        await tools.call('generate_image', ARGS)
    assert 'el modelo de imágenes' not in str(fallo.value)


@pytest.mark.asyncio
async def test_sin_clave_no_pide_pago(tools, monkeypatch):
    monkeypatch.setattr(imagenes.ajustes, 'openai_clave', lambda: None)
    with pytest.raises(ValueError, match='Configura la clave'):
        await tools.call('generate_image', ARGS)
    tools.runtime.approve.interior.assert_not_awaited()


async def test_codex_usa_el_plan_y_devuelve_las_dimensiones_reales(tools, monkeypatch, tmp_path):
    from alfalfa.proveedores.nativo import imagenes_codex

    binary = tmp_path / 'codex'
    monkeypatch.setattr(imagenes_codex, 'ejecutable', lambda: binary)
    imagenes.configurar(codex=('gpt-6.2-sol', 'low'))
    no_api = AsyncMock(side_effect=AssertionError('No se usa la API de imágenes'))
    monkeypatch.setattr(imagenes, 'solicitar', no_api)

    def no_key():
        raise AssertionError('No se consulta la clave de la API')

    monkeypatch.setattr(imagenes.ajustes, 'openai_clave', no_key)
    generate = AsyncMock(return_value=PNG)
    monkeypatch.setattr(imagenes_codex, 'generar', generate)
    tools.runtime.image_provider = 'codex'
    args = ARGS
    approval = tools.runtime.approve.interior
    approval.return_value = False
    with pytest.raises(ValueError, match='rechazada'):
        await tools.call('generate_image', args)
    generate.assert_not_awaited()

    approval.return_value = 'una_vez'
    output = await tools.call('generate_image', args)
    generate.assert_awaited_once_with(binary, ARGS['prompt'], '1024x1024', 'medium', model='gpt-6.2-sol', effort='low')
    no_api.assert_not_awaited()
    assert 'plan de ChatGPT' in approval.await_args.args[0]['purpose']
    assert 'Modelo de Codex: gpt-6.2-sol. Esfuerzo: low.' in approval.await_args.args[0]['purpose']
    assert output['provider'] == 'codex' and 'estimated_cost' not in output
    assert output['requested_size'] == '1024x1024'
    assert (output['width'], output['height']) == (1, 1)
    assert (tools.root / ARGS['path']).read_bytes() == PNG


async def test_codex_rechaza_autenticacion_por_api():
    from alfalfa.proveedores.nativo import imagenes_codex

    session = imagenes_codex._Sesion(None)
    session.pedir = AsyncMock(side_effect=[{}, {'account': {'type': 'apiKey'}}])
    session.enviar = AsyncMock()
    with pytest.raises(ValueError, match='Inicia sesión con ChatGPT'):
        await session.generar(None, '/tmp', 'sprout', '1024x1024', 'low')
    assert [call.args[0] for call in session.pedir.await_args_list] == ['initialize', 'account/read']


async def test_codex_solo_envia_los_ajustes_del_encargo_de_imagen(tmp_path):
    from alfalfa.proveedores.nativo import imagenes_codex

    folder = tmp_path / 'generated_images' / 'thread1'
    folder.mkdir(parents=True)
    image = folder / 'image.png'
    image.write_bytes(PNG)
    for options in ({'model': 'gpt-6.2-sol', 'effort': 'low'}, {}, {'effort': 'high'}, {'model': 'gpt-6-luna'}):
        session = imagenes_codex._Sesion(None)
        session.pedir = AsyncMock(side_effect=[
            {}, {'account': {'type': 'chatgpt'}}, {'thread': {'id': 'thread1'}}, {'turn': {'id': 'turn1'}},
        ])
        session.enviar = AsyncMock()
        session.recibir = AsyncMock(side_effect=[
            {'method': 'item/completed', 'params': {'threadId': 'thread1', 'turnId': 'turn1',
                                                   'item': {'type': 'imageGeneration', 'savedPath': str(image)}}},
            {'method': 'turn/completed', 'params': {'threadId': 'thread1',
                                                   'turn': {'id': 'turn1', 'status': 'completed'}}},
        ])
        assert await session.generar(tmp_path, '/tmp', 'sprout', '1024x1024', 'low', **options) == PNG
        calls = session.pedir.await_args_list
        assert [call.args[0] for call in calls] == ['initialize', 'account/read', 'thread/start', 'turn/start']
        thread, turn = calls[2].kwargs, calls[3].kwargs
        assert thread['ephemeral'] is True
        assert ('model' in thread) == ('model' in options)
        assert ('effort' in turn) == ('effort' in options)
        assert thread.get('model') == options.get('model')
        assert turn.get('effort') == options.get('effort')
        assert 'effort' not in thread and 'model' not in turn


def test_codex_solo_acepta_archivos_de_la_sesion(tmp_path):
    from alfalfa.proveedores.nativo import imagenes_codex

    folder = tmp_path / 'generated_images' / 'thread1'
    folder.mkdir(parents=True)
    image = folder / 'image.png'
    image.write_bytes(PNG)
    assert imagenes_codex._artefacto(tmp_path, 'thread1', str(image)) == PNG
    with pytest.raises(ValueError, match='fuera de la carpeta'):
        imagenes_codex._artefacto(tmp_path, 'other-thread', str(image))
    outside = tmp_path / 'outside.png'
    outside.write_bytes(PNG)
    link = folder / 'link.png'
    link.symlink_to(outside)
    with pytest.raises(ValueError, match='No se pudo leer'):
        imagenes_codex._artefacto(tmp_path, 'thread1', str(link))


def test_preferencia_de_imagen_preserva_otros_ajustes_y_no_recurre_a_la_api(monkeypatch):
    from alfalfa.proveedores import configuracion
    from alfalfa.proveedores.nativo import imagenes_codex

    configuracion.escribir({'por_defecto': 'ollama'})
    monkeypatch.setattr(imagenes.ajustes, 'openai_clave', lambda: 'clave-ficticia')
    assert imagenes.configurar() == {'preferencia': None, 'proveedor': 'none'}
    monkeypatch.setattr(imagenes_codex, 'conectado', lambda: True)
    assert imagenes.configurar() == {'preferencia': None, 'proveedor': 'codex'}
    assert imagenes.configurar('none')['proveedor'] == 'none'
    assert imagenes.configurar()['proveedor'] == 'none'
    assert imagenes.configurar('openai')['proveedor'] == 'openai'
    assert configuracion.por_defecto() == 'ollama'
    monkeypatch.setattr(imagenes.ajustes, 'openai_clave', lambda: None)
    assert imagenes.configurar() == {'preferencia': 'openai', 'proveedor': 'none'}
    assert imagenes.configurar('codex')['proveedor'] == 'codex'
    monkeypatch.setattr(imagenes_codex, 'conectado', lambda: False)
    assert imagenes.configurar() == {'preferencia': 'codex', 'proveedor': 'none'}


def test_los_ajustes_de_imagen_se_guardan_y_se_borran_sin_cambiar_otros():
    from alfalfa.proveedores import configuracion

    existente = {'por_defecto': 'ollama', 'proveedor_imagen': 'none', 'ollama': {'url': 'http://localhost:11434'}}
    configuracion.escribir(existente)
    imagenes.configurar(codex=('gpt-6.2-sol', 'low'))
    configurado = dict(existente, modelo_codex_imagen='gpt-6.2-sol', esfuerzo_codex_imagen='low')
    assert configuracion.leer() == configurado
    assert imagenes.configurar()['esfuerzo_codex_imagen'] == 'low'
    with pytest.raises(ValueError, match='Esfuerzo de Codex desconocido'):
        imagenes.configurar(codex=('gpt-6-luna', 'invalido'))
    assert configuracion.leer() == configurado
    imagenes.configurar(codex=('-', '-'))
    assert configuracion.leer() == existente


def test_el_modelo_de_la_api_se_guarda_y_se_quita_sin_cambiar_otros():
    from alfalfa.proveedores import configuracion

    existente = {'por_defecto': 'ollama', 'proveedor_imagen': 'none', 'modelo_codex_imagen': 'gpt-6.2-sol'}
    configuracion.escribir(existente)
    assert 'modelo_openai_imagen' not in imagenes.configurar()
    assert imagenes.configurar(openai='gpt-image-2.6-sunburst')['modelo_openai_imagen'] == 'gpt-image-2.6-sunburst'
    configurado = dict(existente, modelo_openai_imagen='gpt-image-2.6-sunburst')
    assert configuracion.leer() == configurado
    for malo in ('', 'con espacios', '../fuera', 'x' * 200):
        with pytest.raises(ValueError, match='identificador de modelo de imágenes'):
            imagenes.configurar(openai=malo)
    assert configuracion.leer() == configurado
    imagenes.configurar(openai='-')
    assert configuracion.leer() == existente


@pytest.mark.parametrize('guardado', [None, '', 'con espacios', 7, ['gpt-image-2.6-sunburst']])
async def test_un_modelo_guardado_que_no_se_entiende_es_el_de_por_defecto(tools, monkeypatch, guardado):
    from alfalfa.proveedores import configuracion

    configuracion.escribir({'modelo_openai_imagen': guardado})
    assert 'modelo_openai_imagen' not in imagenes.configurar()
    responder(monkeypatch, lambda request: respuesta())
    assert (await tools.call('generate_image', ARGS))['model'] == 'gpt-image-2.6-flare'


async def test_sin_proveedor_no_pide_permiso_ni_escribe(tools):
    tools.runtime.image_provider = 'none'
    with pytest.raises(ValueError, match='herramienta para generar imágenes'):
        await tools.call('generate_image', ARGS)
    tools.runtime.approve.interior.assert_not_awaited()
    assert not (tools.root / ARGS['path']).exists()


@pytest.fixture
def envios(tools, monkeypatch):
    """Generaciones que llegan al servicio y lo que se anota en la conversación, sin red."""
    from alfalfa.proveedores.nativo import imagenes_codex

    tools.runtime.manager.avisos = []
    tools.runtime.manager.event = lambda task, rol, texto: tools.runtime.manager.avisos.append(texto)
    monkeypatch.setattr(imagenes_codex, 'ejecutable', lambda: '/codex')
    monkeypatch.setattr(imagenes_codex, 'generar', AsyncMock(return_value=PNG))
    enviar = AsyncMock(return_value=respuesta().json())
    monkeypatch.setattr(imagenes, 'solicitar', enviar)
    return enviar


async def test_sin_pedir_permiso_se_genera_y_se_cuenta_lo_que_cuesta(tools, envios):
    imagenes.configurar(permiso='nunca')
    tools.runtime.task['modo'] = 'auto'
    await tools.call('generate_image', ARGS)
    tools.runtime.approve.interior.assert_not_awaited()
    assert envios.await_count == 1 and (tools.root / ARGS['path']).read_bytes() == PNG
    aviso, = tools.runtime.manager.avisos
    assert 'sin preguntar' in aviso and 'Ajustes' in aviso and ARGS['path'] in aviso
    assert 'gpt-image-2.6-flare' in aviso and 'USD 0.043' in aviso


@pytest.mark.parametrize('modo,externo,pregunta', [
    ('auto', False, False), ('ediciones', False, False), ('turbo', False, False), ('omitir', False, False),
    ('manual', False, True), ('auto', True, True), ('manual', True, True), ('omitir', True, False)])
async def test_sin_pedir_permiso_siguen_mandando_el_modo_y_el_contenido_externo(tools, envios, modo, externo, pregunta):
    imagenes.configurar(permiso='nunca')
    tools.runtime.task['modo'] = modo
    if externo:
        tools.runtime.state[imagenes.contenido_externo.MOTIVO] = ['https://example.com']
    aprobar = tools.runtime.approve.interior
    aprobar.return_value = 'sesion' if externo else 'una_vez'
    await tools.call('generate_image', ARGS)
    assert aprobar.await_count == int(pregunta)
    if pregunta:
        permiso = aprobar.await_args.args[0]
        # Lo que pudo pedir una página no se aprueba para el resto de la sesión.
        assert ('justificacion' in permiso) is externo and permiso.get('para_sesion', False) is not externo
        assert not tools.runtime.task.get('permisos_encargo')


@pytest.mark.parametrize('guardado', [None, 'siempre', 'NUNCA', True, ['nunca']])
async def test_sin_un_ajuste_claro_se_pregunta(tools, envios, guardado):
    from alfalfa.proveedores import configuracion

    if guardado is not None:
        configuracion.escribir({'aprobacion_imagen': guardado})
    await tools.call('generate_image', ARGS)
    assert tools.runtime.approve.interior.await_count == 1


async def test_permitir_en_esta_sesion_vale_para_ese_servicio_y_se_puede_quitar(tools, envios):
    from alfalfa.permisos import sesion

    task, aprobar = tools.runtime.task, tools.runtime.approve.interior
    task['modo'] = 'manual'
    aprobar.return_value = 'sesion'
    for nombre in ('una.png', 'dos.png'):
        await tools.call('generate_image', dict(ARGS, path=nombre))
    assert aprobar.await_count == 1 and envios.await_count == 2
    assert 'en esta sesión' in tools.runtime.manager.avisos[0]
    fila, = sesion.visibles(task)
    assert 'la API de OpenAI' in fila['texto']
    # El plan de ChatGPT es otro servicio: se pregunta aparte.
    tools.runtime.image_provider = 'codex'
    aprobar.return_value = 'una_vez'
    await tools.call('generate_image', dict(ARGS, path='tres.png'))
    assert aprobar.await_count == 2
    # Tras leer contenido externo, el permiso de antes no basta.
    tools.runtime.image_provider = 'openai'
    tools.runtime.state[imagenes.contenido_externo.MOTIVO] = ['https://example.com']
    await tools.call('generate_image', dict(ARGS, path='cuatro.png'))
    assert aprobar.await_count == 3
    tools.runtime.state.clear()
    sesion.quitar(task, fila['id'])
    await tools.call('generate_image', dict(ARGS, path='cinco.png'))
    assert aprobar.await_count == 4


@pytest.mark.parametrize('proveedor,otro', [('openai', 'otro servicio u otro modelo de imagen'),
                                            ('codex', 'otro servicio')])
def test_el_agente_sabe_que_el_modelo_de_la_api_se_cambia_en_ajustes(tmp_path, monkeypatch, proveedor, otro):
    from alfalfa.terminal import TerminalManager

    monkeypatch.chdir(tmp_path)
    m = TerminalManager('Dibuja un zorro.', home=tmp_path / 'hogar')
    try:
        rt = m.runtime()
        rt.image_provider = proveedor
        texto = rt.system_instructions(m.task['model'])
        assert f'pide usar {otro}, indícale que puede cambiarlo en Ajustes' in texto
    finally:
        m.close()


def _orden(capsys, *argumentos):
    from alfalfa.proveedores import orden
    from alfalfa.terminal import parser_de_la_orden

    args = parser_de_la_orden().parse_args([*argumentos, '--json'])
    assert orden.pedida(args)
    codigo = orden.orden(args)
    return codigo, json.loads(capsys.readouterr().out.splitlines()[-1])


def test_la_orden_quita_y_devuelve_el_permiso_pero_no_desde_una_sesion(monkeypatch, capsys):
    from alfalfa.proveedores import configuracion

    monkeypatch.delenv('ALFALFA_SESION', raising=False)
    configuracion.escribir({'por_defecto': 'ollama', 'proveedor_imagen': 'none'})
    assert 'aprobacion_imagen' not in _orden(capsys, '--image-provider')[1]
    codigo, datos = _orden(capsys, '--image-approval', 'nunca')
    assert codigo == 0 and datos['tipo'] == 'proveedor_imagen' and datos['aprobacion_imagen'] == 'nunca'
    assert datos['preferencia'] == 'none'
    assert _orden(capsys, '--image-provider')[1]['aprobacion_imagen'] == 'nunca'
    # Un agente puede volver a pedirlo, pero no quitárselo.
    monkeypatch.setenv('ALFALFA_SESION', 's1')
    assert _orden(capsys, '--permiso-imagen', 'siempre')[0] == 0
    codigo, datos = _orden(capsys, '--permiso-imagen', 'nunca')
    assert codigo == 1 and datos['tipo'] == 'error' and 'Dentro de una sesión' in datos['texto']
    assert configuracion.leer() == {'por_defecto': 'ollama', 'proveedor_imagen': 'none'}
    with pytest.raises(ValueError, match='siempre o nunca'):
        imagenes.configurar(permiso='a veces')


def test_la_orden_elige_el_modelo_de_la_api_y_dice_cuales_conoce(capsys):
    conocidos = ['gpt-image-2.6-flare', 'gpt-image-2.6-sunburst', 'gpt-image-2.5-flare', 'gpt-image-2.5-sunburst']
    codigo, datos = _orden(capsys, '--image-provider')
    assert codigo == 0 and 'modelo_openai_imagen' not in datos and datos['modelos_openai_imagen'] == conocidos
    codigo, datos = _orden(capsys, '--openai-image-model', 'gpt-image-2.5-flare')
    assert codigo == 0 and datos['tipo'] == 'proveedor_imagen'
    assert datos['modelo_openai_imagen'] == 'gpt-image-2.5-flare' and datos['modelos_openai_imagen'] == conocidos
    # También uno que AlfalfaCode no conoce: así se sigue cuando OpenAI retire estos.
    assert _orden(capsys, '--modelo-imagen-openai', 'gpt-image-3')[1]['modelo_openai_imagen'] == 'gpt-image-3'
    codigo, datos = _orden(capsys, '--openai-image-model', 'no vale')
    assert codigo == 1 and datos['tipo'] == 'error' and 'identificador de modelo de imágenes' in datos['texto']
    assert 'modelo_openai_imagen' not in _orden(capsys, '--openai-image-model', '-')[1]


def _fila(modelo, *esfuerzos, **mas):
    return {'model': modelo, 'displayName': modelo.upper(), 'hidden': False, 'isDefault': False,
            'defaultReasoningEffort': 'medium',
            'supportedReasoningEfforts': [{'reasoningEffort': e, 'description': ''} for e in esfuerzos], **mas}


def _con_codex(monkeypatch, leido):
    from alfalfa.proveedores.nativo import imagenes_codex

    monkeypatch.setattr(imagenes_codex, 'conectado', lambda: True)
    monkeypatch.setattr(imagenes_codex, 'ejecutable', lambda: '/codex')
    monkeypatch.setattr(imagenes_codex, 'catalogo', AsyncMock(return_value=leido))


def test_la_orden_dice_los_modelos_y_esfuerzos_de_codex(monkeypatch, capsys):
    filas = [_fila('gpt-6.3-astra', 'low', 'high', 'persistent', isDefault=True), _fila('gpt-6-luna', 'max', 'low'),
             _fila('oculto', 'low', hidden=True), _fila('no vale', 'low'), 'rota']
    _con_codex(monkeypatch, (filas, {'model': 'gpt-6-luna', 'model_reasoning_effort': 'low'}))
    datos = _orden(capsys, '--image-provider')[1]
    # Un esfuerzo que AlfalfaCode no conoce no se ofrece: no se podría guardar.
    assert datos['modelos_codex_imagen'] == [
        {'modelo': 'gpt-6.3-astra', 'nombre': 'GPT-6.3-ASTRA', 'esfuerzos': ['low', 'high']},
        {'modelo': 'gpt-6-luna', 'nombre': 'GPT-6-LUNA', 'esfuerzos': ['low', 'max']}]
    assert datos['codex_por_defecto'] == {'modelo': 'gpt-6-luna', 'esfuerzo': 'low'}
    # Sin nada en la configuración de Codex, lo de fábrica.
    _con_codex(monkeypatch, (filas, {}))
    assert _orden(capsys, '--image-provider')[1]['codex_por_defecto'] == {'modelo': 'gpt-6.3-astra',
                                                                         'esfuerzo': 'medium'}


@pytest.mark.parametrize('leido', [None, (None, {}), ([], {})])
def test_sin_lista_de_codex_la_orden_sigue_valiendo(monkeypatch, capsys, leido):
    _con_codex(monkeypatch, leido)
    codigo, datos = _orden(capsys, '--codex-image-settings', 'gpt-6.3-astra', 'low')
    assert codigo == 0 and datos['modelo_codex_imagen'] == 'gpt-6.3-astra'
    assert 'modelos_codex_imagen' not in datos and 'codex_por_defecto' not in datos


async def test_la_lista_de_codex_no_empieza_ningun_encargo(tmp_path):
    from alfalfa.proveedores.nativo import imagenes_codex

    codex, pedidos = tmp_path / 'codex', tmp_path / 'pedidos'
    codex.write_text(f"""#!/usr/bin/python3
import json, sys
for linea in sys.stdin:
    d = json.loads(linea)
    open({str(pedidos)!r}, 'a').write(d['method'] + '\\n')
    r = {{'model/list': {{'data': [1]}}, 'config/read': {{'config': {{'model': 'm'}}}}}}.get(d['method'], {{}})
    if 'id' in d:
        print(json.dumps({{'id': d['id'], 'result': r}}), flush=True)
""")
    codex.chmod(0o755)
    assert await imagenes_codex.catalogo(codex) == ([1], {'model': 'm'})
    assert pedidos.read_text().split() == ['initialize', 'initialized', 'model/list', 'config/read']
    codex.write_text('#!/bin/sh\nexit 1\n')
    assert await imagenes_codex.catalogo(codex) is None
