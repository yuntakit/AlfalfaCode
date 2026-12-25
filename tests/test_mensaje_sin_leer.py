"""Lo que la persona escribe no se pierde si el proveedor falla antes de leerlo: va con su mensaje siguiente."""
import asyncio
import json
from types import SimpleNamespace

import httpx
import pytest

from alfalfa import sesiones as registro
from alfalfa.presupuesto import PresupuestoAgotado
from alfalfa.proveedores.nativo.runtime import NativeRuntime
from alfalfa.stdio import EnCola
from alfalfa.terminal import TerminalManager
from tests.test_alfalfa_hooks import grupo, macos, orden
from tests.test_claude_code import Cliente
from tests.test_claude_code import escena as escena_de_claude  # noqa: F401 (fixture)

ENCARGO = 'Arregla la prueba que falla'
SIGUE = 'Sigue con mi último mensaje: el turno anterior falló antes de terminar.'


class Proveedor:
    """Un modelo que no responde (`caido`) hasta que se arregla. Guarda lo que recibió cada petición."""

    def __init__(self, monkeypatch):
        self.caido, self.recibido, self.al_abrir = True, [], None
        proveedor = self

        async def request(rt, client, endpoint, payload, **kwargs):
            if endpoint == '/api/show':
                if proveedor.al_abrir:
                    await proveedor.al_abrir()
                if proveedor.caido:
                    raise httpx.ConnectError('All connection attempts failed')
                return {'capabilities': ['tools'], 'model_info': {'x.context_length': 131072}}
            proveedor.recibido.append([m['content'] for m in payload['messages'] if m['role'] == 'user'])
            return dict(message={'role': 'assistant', 'content': 'Hecho.'}, done=True, done_reason='stop',
                        prompt_eval_count=900, eval_count=10)
        monkeypatch.setattr(NativeRuntime, 'request', request)


@pytest.fixture
def escena(tmp_path, monkeypatch):
    raiz, hogar = tmp_path / 'proyecto', tmp_path / 'alfalfa'
    raiz.mkdir()
    hogar.mkdir()
    monkeypatch.chdir(raiz)
    abiertas = []

    def abrir(**opciones):
        m = TerminalManager(ENCARGO, home=hogar, transport=Cliente(), **opciones)
        abiertas.append(m)
        return m
    yield SimpleNamespace(abrir=abrir, hogar=hogar, proveedor=Proveedor(monkeypatch))
    for m in abiertas:
        m.close()


def correr(m, texto):
    return asyncio.run(asyncio.wait_for(m.run(texto), 60))


def escritos(m):
    return [f['text'] for f in m.transcript(m.task['id']) if f['role'] == 'user']


def test_el_encargo_llega_con_el_mensaje_siguiente_y_solo_una_vez(escena):
    m = escena.abrir()
    assert correr(m, ENCARGO) == 1 and m.task['turnos'][0]['sin_leer'] is True
    escena.proveedor.caido = False
    assert correr(m, SIGUE) == 0
    mensaje, = escena.proveedor.recibido[-1]
    assert mensaje.index(ENCARGO) < mensaje.index(SIGUE) and 'falló el proveedor' in mensaje
    assert correr(m, 'Gracias') == 0
    assert escena.proveedor.recibido[-1][-1] == 'Gracias'
    assert sum(ENCARGO in t for t in escena.proveedor.recibido[-1]) == 1
    # La conversación que se ve es la que escribió la persona, sin nada añadido.
    assert escritos(m) == [ENCARGO, SIGUE, 'Gracias']
    assert 'sin_leer' not in m.task['turnos'][1] and 'sin_leer' not in json.dumps(registro.turnos(m.task))


def test_reintentar_varias_veces_no_lo_repite(escena):
    m = escena.abrir()
    for texto in (ENCARGO, SIGUE, SIGUE):
        assert correr(m, texto) == 1
    escena.proveedor.caido = False
    correr(m, SIGUE)
    mensaje, = escena.proveedor.recibido[-1]
    assert mensaje.count(ENCARGO) == 1 and mensaje.count(SIGUE) == 1


def test_mandarlo_otra_vez_igual_va_tal_cual(escena):
    m = escena.abrir()
    correr(m, ENCARGO)
    escena.proveedor.caido = False
    correr(m, ENCARGO)
    assert escena.proveedor.recibido[-1] == [ENCARGO]


def test_tambien_al_abrir_la_sesion_otro_dia(escena):
    m = escena.abrir()
    correr(m, ENCARGO)
    m.close()
    escena.proveedor.caido = False
    otra = escena.abrir(resume=m.task['id'])
    correr(otra, SIGUE)
    assert ENCARGO in escena.proveedor.recibido[-1][0]


def test_lo_que_la_persona_detuvo_no_vuelve(escena):
    m = escena.abrir()

    async def detener():
        abierto = asyncio.Event()

        async def esperar():
            abierto.set()
            await asyncio.sleep(60)
        escena.proveedor.al_abrir = esperar
        tarea = asyncio.ensure_future(m.run('Borra la base de datos'))
        await asyncio.wait_for(abierto.wait(), 20)
        tarea.cancel()
        return await tarea
    assert asyncio.run(detener()) == 130
    escena.proveedor.al_abrir, escena.proveedor.caido = None, False
    correr(m, '¿Qué archivos hay?')
    assert escena.proveedor.recibido[-1] == ['¿Qué archivos hay?']


def test_un_fallo_despues_de_leerlo_no_lo_repite(escena, monkeypatch):
    m = escena.abrir()
    escena.proveedor.caido = False
    normal = NativeRuntime.request

    async def se_corta(rt, client, endpoint, payload, **kwargs):
        if endpoint == '/api/show':
            return await normal(rt, client, endpoint, payload, **kwargs)
        raise ValueError('Se cortó a media respuesta.')
    monkeypatch.setattr(NativeRuntime, 'request', se_corta)
    assert correr(m, ENCARGO) == 1 and 'sin_leer' not in m.task['turnos'][0]
    monkeypatch.setattr(NativeRuntime, 'request', normal)
    correr(m, SIGUE)
    # Ya estaba en la conversación: va como su propio mensaje.
    assert escena.proveedor.recibido[-1][0] == ENCARGO and escena.proveedor.recibido[-1][-1] == SIGUE


@macos
def test_lo_que_bloqueo_un_hook_no_llega_por_detras(escena, tmp_path):
    apuntes = tmp_path / 'hook.jsonl'
    (escena.hogar / 'hooks.json').write_text(json.dumps({'hooks': {
        'UserPromptSubmit': [grupo(orden(apuntes, 'bloquear', 'Lleva un secreto'))]}}))
    m = escena.abrir()
    correr(m, 'Mi clave es 1234')
    escena.proveedor.caido = False
    # El hook ve también lo que quedó sin leer: con él delante, el mensaje entero no sale.
    assert correr(m, SIGUE) == 1 and escena.proveedor.recibido == []
    entrada = json.loads(apuntes.read_text().splitlines()[-1])['entrada']
    assert 'Mi clave es 1234' in entrada['prompt'] and SIGUE in entrada['prompt']
    m.close()
    (escena.hogar / 'hooks.json').unlink()
    otra = escena.abrir(resume=m.task['id'])
    correr(otra, 'Otra cosa')
    assert escena.proveedor.recibido[-1] == ['Otra cosa']


def test_con_el_tope_de_gasto_alcanzado_tampoco_se_pierde(escena, monkeypatch):
    m = escena.abrir()
    escena.proveedor.caido = False
    comprobar = NativeRuntime._comprobar_presupuesto

    def agotado(rt):
        raise PresupuestoAgotado('Se agotó el presupuesto.', 'sesion')
    monkeypatch.setattr(NativeRuntime, '_comprobar_presupuesto', agotado)
    assert correr(m, ENCARGO) == 1 and m.task['status'] == 'blocked' and escena.proveedor.recibido == []
    monkeypatch.setattr(NativeRuntime, '_comprobar_presupuesto', comprobar)
    correr(m, 'Ya subí el tope')
    assert ENCARGO in escena.proveedor.recibido[-1][0]


def test_volver_atras_quita_lo_que_quedaba_por_leer(escena):
    m = escena.abrir()
    escena.proveedor.caido = False
    correr(m, 'Hola')
    escena.proveedor.caido = True
    correr(m, ENCARGO)
    m.close()
    primero, segundo = (t['id'] for t in m.task['turnos'])
    escena.proveedor.caido = False
    sesiones = escena.hogar / 'sesiones'
    # Desde antes del mensaje que falló: la persona lo está cambiando por otro.
    correr(escena.abrir(resume=registro.bifurcar(sesiones, m.task['id'], primero)), 'Mejor esto')
    assert escena.proveedor.recibido[-1] == ['Hola', 'Mejor esto']
    # Desde después: sigue pendiente.
    correr(escena.abrir(resume=registro.bifurcar(sesiones, m.task['id'], segundo)), SIGUE)
    assert ENCARGO in escena.proveedor.recibido[-1][-1]


def test_una_orden_aprender_sin_leer_llega_como_plantilla(escena):
    m = escena.abrir()
    correr(m, '/aprender Pasa make test antes de cada commit')
    escena.proveedor.caido = False
    vistos = []
    escena.proveedor.al_abrir = lambda: _apuntar(vistos, m)
    correr(m, SIGUE)
    assert 'El usuario pide con /aprender' in escena.proveedor.recibido[-1][0] and vistos == [True]
    correr(m, 'Gracias')
    assert vistos == [True, False]


async def _apuntar(vistos, m):
    vistos.append(m.aprendizaje.turno_aprender)


def test_conserva_la_pantalla_del_mensaje_de_ahora(escena):
    m = escena.abrir()
    correr(m, ENCARGO)
    ahora = EnCola(SIGUE, 'x')
    ahora.vista = {'id': 'v1'}
    junto = m._con_lo_no_leido(registro.sin_leer(m.task), ahora, ahora, lambda texto: None)
    assert junto.vista == {'id': 'v1'} and ENCARGO in junto and junto.endswith(SIGUE)


# MARK: - Cambiar de modelo tras el fallo

def test_claude_code_recibe_el_encargo_que_otro_modelo_no_leyo(escena_de_claude, monkeypatch):  # noqa: F811
    Proveedor(monkeypatch)
    m = escena_de_claude.sesion([{'texto': 'Listo'}], model='glm:cloud')
    assert correr(m, ENCARGO) == 1
    m.task['model'] = 'claude-code/opus'
    assert correr(m, SIGUE) == 0
    mensaje, = escena_de_claude.mensajes()
    assert mensaje.index(ENCARGO) < mensaje.index(SIGUE)


def test_otro_modelo_recibe_el_encargo_que_claude_code_no_leyo(escena_de_claude, monkeypatch):  # noqa: F811
    proveedor = Proveedor(monkeypatch)
    proveedor.caido = False
    m = escena_de_claude.sesion([])
    monkeypatch.setenv('ALFALFA_CLAUDE_CODE', '/no/existe/claude')
    assert correr(m, ENCARGO) == 1
    m.task['model'] = 'glm:cloud'
    assert correr(m, SIGUE) == 0
    assert ENCARGO in proveedor.recibido[-1][0] and SIGUE in proveedor.recibido[-1][0]
