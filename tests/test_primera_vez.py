"""La primera vez sin proveedor: los gratis ahora y OpenRouter conectado en el navegador (OAuth PKCE)."""
import base64
import hashlib
import io
import threading
import urllib.request
from urllib.parse import parse_qs, urlsplit

import pytest

from alfalfa import primera_vez, terminal
from alfalfa.proveedores import chatgpt, claude_code, conectar, configuracion, llavero, ollama


class _Respuesta:
    def __init__(self, codigo=200, datos=None):
        self.status_code = codigo
        self._datos = datos or {}

    def json(self):
        return self._datos


def _ficha(ident, nombre=None, ventana=100_000, herramientas=True, fecha='2026-01-01'):
    return {'id': ident, 'nombre': nombre or ident, 'ventana': ventana, 'herramientas': herramientas,
            'fecha': fecha}


GRATIS = [
    ({'id': 'nvidia', 'nombre': 'NVIDIA', 'doc': 'https://build.nvidia.com'}, _ficha('meta/llama-x')),
    ({'id': 'openrouter', 'nombre': 'OpenRouter'}, _ficha('openrouter/free', 'Free Models Router', 2_000_000)),
    ({'id': 'openrouter', 'nombre': 'OpenRouter'}, _ficha('google/gemma-4-31b-it:free', 'Gemma 4 31B (free)')),
    ({'id': 'openrouter', 'nombre': 'OpenRouter'},
     _ficha('nvidia/nemotron-3.5-super-vl:free', 'Nemotron 3.5 Super VL (free)', 1_000_000)),
]


@pytest.fixture
def sin_nada(monkeypatch, tmp_path):
    """Un Mac recién instalado: sin claves, sin Ollama y con estos gratis en el catálogo. Su carpeta de
    AlfalfaCode es un temporal: `terminal.main` creaba ~/.alfalfa/sesiones en la casa de quien corre la suite."""
    from alfalfa import catalogo
    monkeypatch.setenv('ALFALFA_HOME', str(tmp_path / 'alfalfa'))
    monkeypatch.setattr(primera_vez, 'ollama_instalado', lambda: False)
    monkeypatch.setattr(primera_vez, 'ollama_responde', lambda get=None: False)
    monkeypatch.setattr(catalogo, 'gratis_ahora', lambda red=False: list(GRATIS))


@pytest.fixture
def claude(monkeypatch, tmp_path):
    """Instala una CLI `claude` que contesta a `auth status` lo que se le diga."""
    def instalar(contesta):
        cli = tmp_path / 'claude'
        cli.write_text('#!/bin/sh\n[ "$*" = "auth status" ] && cat <<FIN\n' + contesta + '\nFIN\n')
        cli.chmod(0o755)
        monkeypatch.setenv('ALFALFA_CLAUDE_CODE', str(cli))
    return instalar


CON_SESION = '{"loggedIn": true, "email": "ana@example.com", "orgName": "Prueba"}'


def _ollama(monkeypatch, codigos=None, modelos=()):
    """Un Ollama abierto: el código con que contesta a cada ruta (200 si no se dice) y su lista de modelos."""
    monkeypatch.setattr(primera_vez, 'ollama_responde', lambda get=None: True)
    monkeypatch.setattr(primera_vez, '_pregunta_a_ollama',
                        lambda ollama, ruta, datos: (codigos or {}).get(ruta, 200))
    monkeypatch.setattr(ollama.Ollama, 'modelos', lambda self: [
        {'name': nombre, 'nombre': nombre, 'capabilities': sabe} for nombre, sabe in modelos])


def _estados():
    return [(o['id'], o['estado'], o['modelo']) for o in primera_vez.opciones()]


@pytest.fixture
def sin_chatgpt(monkeypatch):
    """Como en Linux, donde el plan de ChatGPT no se puede conectar."""
    monkeypatch.setattr(primera_vez, '_de_chatgpt', lambda proveedor: None)


def test_sin_claves_ni_ollama_es_la_primera_vez(sin_nada):
    assert primera_vez.sin_proveedor()


def test_una_clave_un_proveedor_elegido_o_ollama_ya_no(sin_nada, monkeypatch):
    llavero._almacen['openai'] = 'sk-prueba-123456'
    assert not primera_vez.sin_proveedor()
    llavero._almacen.clear()
    configuracion.cambiar(None, 'por_defecto', 'ollama')
    assert not primera_vez.sin_proveedor()
    configuracion.escribir({})
    monkeypatch.setattr(primera_vez, 'ollama_instalado', lambda: True)
    assert not primera_vez.sin_proveedor()


def test_ollama_responde_mira_la_url_local_y_acepta_una_remota(monkeypatch):
    llamadas = []

    def get(url, **kw):
        llamadas.append(url)
        return _Respuesta(200)

    assert primera_vez.ollama_responde(get)
    assert llamadas == ['http://127.0.0.1:11434/api/version']

    def caido(url, **kw):
        raise OSError('conexión rechazada')

    assert not primera_vez.ollama_responde(caido)
    configuracion.cambiar('ollama', 'url', 'https://ollama.example.com')
    assert primera_vez.ollama_responde(caido)


def test_el_recomendado_es_el_probado_y_nunca_un_enrutador(sin_nada):
    assert primera_vez.recomendado('openrouter') == 'nvidia/nemotron-3.5-super-vl:free'
    sin_preferido = [f for d, f in GRATIS if d['id'] == 'openrouter' and 'nemotron' not in f['id']]
    assert primera_vez.recomendado('openrouter', sin_preferido) == 'google/gemma-4-31b-it:free'
    assert primera_vez.recomendado('nadie', []) is None


def test_ofertas_pone_primero_lo_que_se_conecta_sin_clave(sin_nada):
    datos = primera_vez.ofertas()
    assert datos['sin_proveedor'] and datos['aviso'].startswith('Gratis')
    primero, segundo = datos['proveedores']
    assert primero['id'] == 'openrouter' and primero['conectar']
    assert primero['recomendado'] == 'openrouter/nvidia/nemotron-3.5-super-vl:free'
    assert len(primero['modelos']) == 3
    assert segundo['id'] == 'nvidia' and not segundo['conectar']
    texto = primera_vez.texto(datos)
    assert 'alfalfa --connect openrouter' in texto
    assert 'alfalfa --save-key nvidia' in texto
    assert 'puede usar tus datos para entrenar' in texto


# Con qué se puede empezar ya


def test_el_modelo_de_siempre_vale_si_ollama_lo_puede_usar(sin_nada, monkeypatch):
    assert primera_vez.modelo_para_empezar() is None  # sin Ollama no hay quien lo use
    _ollama(monkeypatch)
    assert primera_vez.modelo_para_empezar() == terminal.MODELO_POR_DEFECTO


@pytest.mark.parametrize('codigos, vale', [
    ({'/api/me': 401}, False),     # Ollama abierto, pero nadie inició sesión en su nube
    ({'/api/show': 410}, False),   # el modelo se retiró
    ({'/api/show': 404}, False),
    ({'/api/me': 404}, True),      # un Ollama anterior, que no lo sabe decir
    ({'/api/show': None, '/api/me': None}, True),  # red lenta o caída: no se pide otro por eso
    ({'/api/show': 500}, True),
])
def test_solo_se_pide_otro_modelo_si_ollama_dice_que_no(sin_nada, monkeypatch, codigos, vale):
    _ollama(monkeypatch, codigos)
    assert (primera_vez.modelo_para_empezar() is not None) == vale


def test_con_un_proveedor_elegido_se_empieza_con_su_modelo(sin_nada):
    configuracion.cambiar(None, 'por_defecto', 'openai')
    assert primera_vez.modelo_para_empezar() is None  # todavía sin su clave
    llavero._almacen['openai'] = 'sk-prueba-123456'
    assert primera_vez.modelo_para_empezar() == 'openai/gpt-6-luna'


@pytest.mark.parametrize('contesta, dentro', [
    (CON_SESION, True), ('{"loggedIn": false, "authMethod": "none"}', False),
    ('esto no es JSON', None), ('[]', None), ('{"loggedIn": "sí"}', None)])
def test_claude_code_dice_si_tiene_sesion(claude, contesta, dentro):
    claude(contesta)
    assert claude_code.ClaudeCode().con_sesion() is dentro


def test_claude_code_se_ofrece_segun_su_sesion(sin_nada, sin_chatgpt, claude):
    assert _estados() == []
    claude(CON_SESION)
    assert _estados() == [('claude-code', 'listo', 'claude-code/default')]
    claude('{"loggedIn": false}')
    assert _estados() == [('claude-code', 'sin_sesion', None)]
    claude('no se sabe')  # si no lo dice, se prueba: al fallar, la propia sesión explica cómo entrar
    assert _estados() == [('claude-code', 'listo', 'claude-code/default')]


def test_ollama_se_ofrece_con_lo_que_puede_usar(sin_nada, sin_chatgpt, monkeypatch):
    monkeypatch.setattr(primera_vez, 'ollama_instalado', lambda: True)
    assert _estados() == [('ollama', 'cerrado', None)]
    lista = [('grande:cloud', ['completion', 'tools']), ('nomic-embed-text:latest', ['embedding']),
             ('sin-herramientas:4b', ['completion']), ('gemma4:12b', ['completion', 'tools'])]
    _ollama(monkeypatch, {'/api/me': 401}, lista)
    assert _estados() == [('ollama', 'listo', 'gemma4:12b')]  # los de la nube, no: nadie inició sesión
    _ollama(monkeypatch, {'/api/me': 401}, lista[:3])
    assert _estados() == [('ollama', 'sin_sesion', None)]
    _ollama(monkeypatch, None, lista)
    assert _estados() == [('ollama', 'listo', 'grande:cloud')]
    _ollama(monkeypatch, None, [('anterior:7b', None)])  # un Ollama que no dice lo que sabe hacer cada uno
    assert _estados() == [('ollama', 'listo', 'anterior:7b')]


def test_lo_listo_va_antes_que_lo_que_pide_un_paso(sin_nada, monkeypatch, claude):
    monkeypatch.setattr(llavero, 'disponible', lambda: True)
    monkeypatch.setattr(primera_vez, 'ollama_instalado', lambda: True)
    claude(CON_SESION)
    llavero._almacen['openai'] = 'sk-prueba-123456'
    assert [(i, e) for i, e, _ in _estados()] == [('openai', 'listo'), ('claude-code', 'listo'),
                                                  ('ollama', 'cerrado'), ('chatgpt', 'conectar')]
    _ollama(monkeypatch, {'/api/me': 401}, [('gemma4:12b', ['tools'])])
    assert [i for i, _, _ in _estados()] == ['openai', 'claude-code', 'ollama', 'chatgpt']


def test_un_gratis_no_se_ofrece_como_listo(sin_nada, sin_chatgpt):
    # Con la clave de OpenRouter y sin modelo elegido: sus gratis pueden usar los datos para entrenar.
    llavero._almacen['openrouter'] = 'sk-or-v1-de-pago'
    configuracion.cambiar('openrouter', 'guardada', True)
    configuracion.cambiar('openrouter', 'url', 'https://openrouter.ai/api/v1')
    assert _estados() == []
    configuracion.cambiar('openrouter', 'modelo', 'anthropic/claude-sonnet-5')
    assert _estados() == [('openrouter', 'listo', 'openrouter/anthropic/claude-sonnet-5')]


def test_la_primera_clave_deja_listo_el_primer_encargo(sin_nada, monkeypatch, capsys):
    monkeypatch.setattr('sys.stdin', io.StringIO('sk-prueba-123456\n'))
    assert terminal.main(['--save-key', 'openai']) == 0
    assert 'Es tu proveedor por defecto' in capsys.readouterr().out
    assert terminal.modelo_por_defecto() == 'openai/gpt-6-luna'
    # La segunda, no: ya hay con qué trabajar.
    monkeypatch.setattr('sys.stdin', io.StringIO('sk-ant-prueba-123456\n'))
    assert terminal.main(['--save-key', 'anthropic']) == 0
    assert 'por defecto' not in capsys.readouterr().out
    assert configuracion.por_defecto() == 'openai'


@pytest.mark.parametrize('nombres, elegido', [
    (['gpt-6-sol', 'gpt-6-luna'], 'gpt-6-luna'), (['gpt-6-sol', 'gpt-6-terra'], 'gpt-6-sol'), ([], None)])
def test_conectar_chatgpt_la_primera_vez_elige_su_modelo(sin_nada, monkeypatch, nombres, elegido):
    monkeypatch.setattr(chatgpt, 'conectar', lambda **kw: {'proveedor': 'chatgpt', 'modelo': None})
    monkeypatch.setattr(chatgpt.ChatGPT, 'modelos', lambda self: [
        {'name': 'chatgpt/' + n, 'herramientas': True} for n in nombres])
    assert conectar.conectar('chatgpt')['modelo'] is None
    assert configuracion.leer() == {}
    assert conectar.conectar('chatgpt', elegir=True)['modelo'] == (elegido and 'chatgpt/' + elegido)
    assert configuracion.leer().get('por_defecto') == (elegido and 'chatgpt')


def test_con_ollama_que_no_sirve_se_elige_solo_si_se_pide(sin_nada, monkeypatch, capsys):
    import json
    monkeypatch.setattr(conectar, 'obtener_clave', lambda **kw: 'sk-or-v1-guardada')
    monkeypatch.setattr(primera_vez, 'ollama_instalado', lambda: True)  # cerrado: hay proveedor, pero no sirve
    assert terminal.main(['--connect', 'openrouter', '--json']) == 0
    assert json.loads(capsys.readouterr().out.splitlines()[-1])['modelo'] is None
    # La app, que enseña el aviso de datos junto al botón, sí lo pide.
    assert terminal.main(['--connect', 'openrouter', '--make-default', '--json']) == 0
    assert json.loads(capsys.readouterr().out.splitlines()[-1])['modelo'] == \
        'openrouter/nvidia/nemotron-3.5-super-vl:free'


def _navegador_que_autoriza(codigo='codigo-1', estado=None, rutas=None):
    """Hace de navegador: sigue la callback_url con el código como haría OpenRouter."""
    vistos = {}

    def abrir(url):
        q = parse_qs(urlsplit(url).query)
        vistos.update(q)
        destino = q['callback_url'][0]
        sufijo = {'state': estado or q['state'][0]}
        sufijo.update({'code': codigo} if codigo else {'error': 'denied'})

        def ir():
            from urllib.parse import urlencode
            for extra in rutas or []:
                try:
                    urllib.request.urlopen(destino.replace('localhost', '127.0.0.1') + extra, timeout=5)
                except Exception:
                    pass
            urllib.request.urlopen(destino.replace('localhost', '127.0.0.1') + '?' + urlencode(sufijo), timeout=5)
        threading.Thread(target=ir, daemon=True).start()
    return abrir, vistos


def test_obtener_clave_hace_pkce_y_canjea_el_codigo():
    abrir, vistos = _navegador_que_autoriza()
    pedidos = []

    def post(url, json, timeout):
        pedidos.append((url, json))
        return _Respuesta(200, {'key': 'sk-or-v1-prueba'})

    clave = conectar.obtener_clave(abrir=abrir, post=post, espera=10)
    assert clave == 'sk-or-v1-prueba'
    assert vistos['code_challenge_method'] == ['S256'] and vistos['key_label'] == ['AlfalfaCode']
    assert vistos['callback_url'][0].startswith('http://localhost:')
    url, cuerpo = pedidos[0]
    assert url == 'https://openrouter.ai/api/v1/auth/keys' and cuerpo['code'] == 'codigo-1'
    reto = base64.urlsafe_b64encode(hashlib.sha256(cuerpo['code_verifier'].encode()).digest()).rstrip(b'=')
    assert vistos['code_challenge'] == [reto.decode()]


def test_una_vuelta_con_otro_state_no_vale():
    # Primero llega una petición ajena con otro state; la buena después.
    abrir, _ = _navegador_que_autoriza(rutas=['?code=robado&state=otro'])
    clave = conectar.obtener_clave(abrir=abrir, post=lambda url, json, timeout: _Respuesta(
        200, {'key': 'sk-or-buena'} if json['code'] == 'codigo-1' else {}), espera=10)
    assert clave == 'sk-or-buena'


def test_si_el_usuario_no_autoriza_se_dice():
    abrir, _ = _navegador_que_autoriza(codigo=None)
    with pytest.raises(conectar.ErrorAlConectar, match='no dio permiso'):
        conectar.obtener_clave(abrir=abrir, post=lambda *a, **k: None, espera=10)


def test_una_vuelta_sin_state_no_corta_la_espera():
    # Sin `code` ni `state` (o una denegación sin `state`, que OpenRouter no devuelve): se sigue
    # esperando y la vuelta buena, después, vale.
    abrir, _ = _navegador_que_autoriza(rutas=['', '?error=denied', '?code=robado'])
    clave = conectar.obtener_clave(abrir=abrir, post=lambda url, json, timeout: _Respuesta(
        200, {'key': 'sk-or-buena'} if json['code'] == 'codigo-1' else {}), espera=10)
    assert clave == 'sk-or-buena'


def test_sin_state_no_termina_ni_con_error():
    def abrir(url):
        destino = parse_qs(urlsplit(url).query)['callback_url'][0].replace('localhost', '127.0.0.1')
        threading.Thread(target=lambda: urllib.request.urlopen(destino + '?error=denied', timeout=5),
                         daemon=True).start()
    with pytest.raises(conectar.ErrorAlConectar, match='a tiempo'):
        conectar.obtener_clave(abrir=abrir, espera=1)


def test_sin_respuesta_a_tiempo_se_dice():
    with pytest.raises(conectar.ErrorAlConectar, match='a tiempo'):
        conectar.obtener_clave(abrir=lambda url: None, espera=0.2)


def test_un_canje_fallido_se_dice_sin_detalles():
    abrir, _ = _navegador_que_autoriza()
    with pytest.raises(conectar.ErrorAlConectar, match='HTTP 403'):
        conectar.obtener_clave(abrir=abrir, post=lambda *a, **k: _Respuesta(403, {'error': 'x'}), espera=10)


def test_conectar_guarda_la_clave_en_el_llavero_y_elige_un_gratis(sin_nada, monkeypatch):
    monkeypatch.setattr(conectar, 'obtener_clave', lambda **kw: 'sk-or-v1-guardada')
    hecho = conectar.conectar('openrouter', elegir=True)
    assert hecho == {'proveedor': 'openrouter', 'modelo': 'openrouter/nvidia/nemotron-3.5-super-vl:free'}
    assert llavero._almacen['openrouter'] == 'sk-or-v1-guardada'
    datos = configuracion.leer()
    assert datos['por_defecto'] == 'openrouter'
    assert datos['openrouter'] == {'url': 'https://openrouter.ai/api/v1', 'guardada': True,
                                   'modelo': 'nvidia/nemotron-3.5-super-vl:free'}
    assert 'sk-or' not in configuracion.ruta().read_text()
    assert terminal.modelo_por_defecto() == 'openrouter/nvidia/nemotron-3.5-super-vl:free'
    assert not primera_vez.sin_proveedor()


def test_conectar_sin_elegir_no_cambia_el_modelo_ni_el_proveedor(sin_nada, monkeypatch):
    # La hoja de la clave de la app (--key-only): el usuario ya eligió su modelo, quizá de pago.
    configuracion.cambiar(None, 'por_defecto', 'openai')
    monkeypatch.setattr(conectar, 'obtener_clave', lambda **kw: 'sk-or-v1-guardada')
    assert conectar.conectar('openrouter') == {'proveedor': 'openrouter', 'modelo': None}
    assert llavero._almacen['openrouter'] == 'sk-or-v1-guardada'
    datos = configuracion.leer()
    assert datos['por_defecto'] == 'openai' and 'modelo' not in datos['openrouter']


def test_la_orden_solo_elige_el_gratis_la_primera_vez(sin_nada, monkeypatch, capsys):
    import json
    monkeypatch.setattr(conectar, 'obtener_clave', lambda **kw: 'sk-or-v1-guardada')
    assert terminal.main(['--connect', 'openrouter', '--key-only', '--json']) == 0
    salida = [json.loads(linea) for linea in capsys.readouterr().out.splitlines()]
    assert salida[-1]['tipo'] == 'conectado' and salida[-1]['modelo'] is None
    assert 'por_defecto' not in configuracion.leer()
    # Ya hay proveedor (la clave de OpenRouter): otro --connect tampoco elige nada.
    assert terminal.main(['--connect', 'openrouter', '--json']) == 0
    assert json.loads(capsys.readouterr().out.splitlines()[-1])['modelo'] is None
    # Sin nada configurado, sí: es la bienvenida.
    llavero._almacen.clear()
    configuracion.escribir({})
    assert terminal.main(['--connect', 'openrouter', '--json']) == 0
    assert json.loads(capsys.readouterr().out.splitlines()[-1])['modelo'] == \
        'openrouter/nvidia/nemotron-3.5-super-vl:free'


def test_nunca_se_usa_un_gratis_que_el_usuario_no_eligio(sin_nada):
    # Clave de pago de OpenRouter y OpenRouter por defecto, sin modelo elegido: no va a «:free».
    llavero._almacen['openrouter'] = 'sk-or-v1-de-pago'
    configuracion.cambiar('openrouter', 'guardada', True)
    configuracion.cambiar('openrouter', 'url', 'https://openrouter.ai/api/v1')
    configuracion.cambiar(None, 'por_defecto', 'openrouter')
    with pytest.raises(ValueError, match='no tiene un modelo elegido'):
        terminal.modelo_por_defecto()
    configuracion.cambiar('openrouter', 'modelo', 'anthropic/claude-sonnet-5')
    assert terminal.modelo_por_defecto() == 'openrouter/anthropic/claude-sonnet-5'


def test_un_encargo_sin_modelo_elegido_lo_pide(sin_nada, capsys):
    llavero._almacen['openrouter'] = 'sk-or-v1-de-pago'
    configuracion.cambiar('openrouter', 'guardada', True)
    configuracion.cambiar('openrouter', 'url', 'https://openrouter.ai/api/v1')
    configuracion.cambiar(None, 'por_defecto', 'openrouter')
    assert terminal.main(['arregla el test']) == 1
    assert '--model openrouter/' in capsys.readouterr().err


def test_sin_proveedor_no_lee_el_llavero_si_hay_ollama(monkeypatch):
    from alfalfa import ajustes
    leidas = []
    monkeypatch.setattr(ajustes, 'openai_clave', lambda: leidas.append(1))
    monkeypatch.setattr(primera_vez, 'ollama_instalado', lambda: True)
    assert not primera_vez.sin_proveedor()
    monkeypatch.setattr(primera_vez, 'ollama_instalado', lambda: False)
    assert not primera_vez.sin_proveedor(lambda url, **kw: _Respuesta(200))
    assert leidas == []


def test_solo_se_conecta_openrouter():
    with pytest.raises(conectar.ErrorAlConectar, match='save-key nvidia'):
        conectar.conectar('nvidia')


def test_alfalfa_sin_nada_ensena_los_gratis_en_vez_de_un_error(sin_nada, capsys):
    assert terminal.main([]) == 0
    err = capsys.readouterr().err
    assert 'No hay ningún proveedor configurado' in err and 'alfalfa --connect openrouter' in err


def test_un_encargo_sin_proveedor_no_va_a_ollama(sin_nada, capsys):
    assert terminal.main(['arregla el test']) == 1
    assert 'alfalfa --connect openrouter' in capsys.readouterr().err


def test_en_la_terminal_se_ofrece_conectar_y_se_sigue_con_el_gratis(sin_nada, monkeypatch):
    class Tty(io.StringIO):
        def isatty(self):
            return True

    preguntas = []
    respuestas = iter(['', 's'])
    monkeypatch.setattr('builtins.input', lambda texto: preguntas.append(texto) or next(respuestas))
    monkeypatch.setattr(conectar, 'obtener_clave', lambda **kw: 'sk-or-v1-guardada')
    salida = io.StringIO()
    # Enter no acepta: hay que decir que sí, y la pregunta lleva el aviso de datos.
    assert terminal.bienvenida(None, entrada=Tty(), salida=salida) is None
    assert 'puede usar tus datos para entrenar' in preguntas[0] and '[s/N]' in preguntas[0]
    assert 'nemotron-3.5-super-vl:free' in preguntas[0]
    modelo = terminal.bienvenida(None, entrada=Tty(), salida=salida)
    assert modelo == 'openrouter/nvidia/nemotron-3.5-super-vl:free'
    assert 'OpenRouter conectado' in salida.getvalue() and 'sk-or' not in salida.getvalue()


def test_en_la_terminal_se_ofrece_antes_lo_que_ya_esta_listo(sin_nada, monkeypatch, claude):
    class Tty(io.StringIO):
        def isatty(self):
            return True

    claude(CON_SESION)
    preguntas = []
    respuestas = iter(['', '', 's'])
    monkeypatch.setattr('builtins.input', lambda texto: preguntas.append(texto) or next(respuestas))
    salida = io.StringIO()
    # Enter es que no, y entonces se ofrece lo gratis.
    assert terminal.bienvenida(None, entrada=Tty(), salida=salida) is None
    assert 'Claude Code' in preguntas[0] and 'OpenRouter' in preguntas[1]
    assert 'alfalfa --default-provider claude-code' in salida.getvalue()
    assert terminal.bienvenida(None, entrada=Tty(), salida=salida) == 'claude-code/default'
    assert terminal.modelo_por_defecto() == 'claude-code/default' and not primera_vez.sin_proveedor()
    assert 'ana@example.com' not in salida.getvalue() + ''.join(preguntas)


@pytest.mark.parametrize('opcion, paso', [
    (('claude-code', 'sin_sesion'), 'claude auth login'), (('ollama', 'cerrado'), 'ábrelo'),
    (('ollama', 'sin_sesion'), 'ollama signin'), (('chatgpt', 'conectar'), 'alfalfa --connect chatgpt')])
def test_la_bienvenida_dice_el_paso_que_falta(opcion, paso):
    datos = {'sin_proveedor': False, 'aviso': 'Gratis: x', 'proveedores': [], 'opciones': [
        {'id': opcion[0], 'nombre': opcion[0], 'estado': opcion[1], 'modelo': None}]}
    texto = primera_vez.texto(datos)
    assert paso in texto and 'Falta elegir con qué modelo trabajar' in texto


def test_con_modelo_explicito_no_hay_bienvenida(sin_nada, monkeypatch):
    llamadas = []
    monkeypatch.setattr(terminal, 'bienvenida', lambda *a, **k: llamadas.append(1))

    async def ejecutar(args):
        return 0
    monkeypatch.setattr(terminal, 'execute', ejecutar)
    assert terminal.main(['--model', 'gpt-oss:20b', 'hola']) == 0
    assert not llamadas


def test_primera_vez_en_json_para_la_app(sin_nada, capsys):
    import json
    assert terminal.main(['--first-run', '--json']) == 0
    datos = json.loads(capsys.readouterr().out)
    assert datos['tipo'] == 'primera_vez' and datos['sin_proveedor']
    assert datos['proveedores'][0]['id'] == 'openrouter'
    assert datos['modelo'] is None and isinstance(datos['opciones'], list)


def test_primera_vez_con_proveedor_no_busca_opciones(sin_nada, monkeypatch, capsys):
    import json
    llavero._almacen['openai'] = 'sk-prueba-123456'
    configuracion.cambiar(None, 'por_defecto', 'openai')
    monkeypatch.setattr(primera_vez, 'opciones', lambda: pytest.fail('no hacen falta'))
    assert terminal.main(['--first-run', '--json']) == 0
    datos = json.loads(capsys.readouterr().out)
    assert datos['modelo'] == 'openai/gpt-6-luna' and datos['opciones'] == [] and not datos['sin_proveedor']
    assert terminal.main(['--first-run']) == 0
    assert 'empiezan con openai/gpt-6-luna' in capsys.readouterr().out
