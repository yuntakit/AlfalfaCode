"""Las claves de los proveedores: qué se guarda, dónde y quién puede leerlo.

Casi todas usan una orden `security` simulada en memoria y corren también en Linux. Las «real» usan un
Llavero de macOS de usar y tirar, en un HOME temporal: nunca el del usuario.
"""
import asyncio
import json
import os
import shlex
import subprocess
import sys
import threading
from pathlib import Path
from types import SimpleNamespace

import pytest
from cryptography.fernet import Fernet

from alfalfa import agents_md, terminal
from alfalfa.permisos import guiones, rutas
from alfalfa.permisos.bajo_demanda import with_network, with_proxy
from alfalfa.permisos.denegacion import is_likely_sandbox_denied
from alfalfa.proveedores import chatgpt, llavero
from alfalfa.proveedores.nativo.herramientas import ON_REQUEST_TOOLS, WorkspaceTools
from alfalfa.seatbelt import SANDBOX_EXEC, SeatbeltSandbox

REAL = sys.platform == 'darwin' and os.access(SANDBOX_EXEC, os.X_OK)
real = pytest.mark.skipif(not REAL, reason='requiere el Llavero y sandbox-exec (macOS)')
REPO = Path(__file__).resolve().parents[1]
CLAVE = 'sk-de-mentira-0001'
LLAVE = (llavero.SERVICIO, llavero.CUENTA_DE_LA_LLAVE)


class SecurityFalsa:
    """Lo que hace falta de `/usr/bin/security`: buscar, añadir por la entrada estándar y borrar."""

    TimeoutExpired = subprocess.TimeoutExpired

    def __init__(self):
        self.guardado, self.ordenes = {}, []
        self.nombres = {}  # el nombre visible, si no es el que pone AlfalfaCode
        self.falla = lambda palabras: None  # lo que devuelva sale en lugar de ejecutar esa orden
        self.turno = threading.Lock()

    def run(self, argv, *, input=None, **_):
        with self.turno:
            self.ordenes.append(argv)
            palabras = shlex.split(input) if argv[1] == '-i' else argv[1:]
            if (salida := self.falla(palabras)) is not None:
                return salida
            opciones = {p: palabras[i + 1] for i, p in enumerate(palabras[:-1]) if p in ('-s', '-a', '-w')}
            servicio, cuenta = opciones.get('-s'), opciones.get('-a')
            if palabras[0] == 'add-generic-password':
                self.guardado[servicio, cuenta] = opciones['-w']
                return subprocess.CompletedProcess(argv, 0, '', '')
            hallada = next((c for c in self.guardado if c[0] == servicio and cuenta in (None, c[1])), None)
            if hallada is None:
                return subprocess.CompletedProcess(argv, llavero.NO_ESTA, '', '')
            if palabras[0] == 'delete-generic-password':
                del self.guardado[hallada]
                return subprocess.CompletedProcess(argv, 0, '', '')
            nombre = self.nombres.get(hallada, ' '.join(hallada))
            salida = (self.guardado[hallada] if '-w' in palabras else
                      f'attributes:\n    0x00000007 <blob>="{nombre}"\n    0x00000008 <blob>=<NULL>\n'
                      f'    "acct"<blob>="{hallada[1]}"\n    "svce"<blob>="{hallada[0]}"')
            return subprocess.CompletedProcess(argv, 0, salida + '\n', '')

    def de_antes(self):
        """{cuenta: clave} de lo que guardó una versión anterior y sigue sin recoger."""
        return {c: v for (s, c), v in self.guardado.items() if s == llavero.SERVICIO_ANTERIOR}


@pytest.fixture
def hogar(tmp_path, monkeypatch):
    """Un HOME temporal y el módulo de verdad, sin el diccionario de la suite."""
    casa = tmp_path / 'casa'
    casa.mkdir()
    monkeypatch.setenv('HOME', str(casa))
    monkeypatch.setattr(llavero, '_almacen', None)
    monkeypatch.setattr(llavero, '_leidos', {})
    monkeypatch.setattr(llavero, '_avisado', False)
    return casa


@pytest.fixture
def falso(hogar, monkeypatch):
    security = SecurityFalsa()
    monkeypatch.setattr(llavero, '_security', lambda: '/usr/bin/security')
    monkeypatch.setattr(llavero, 'subprocess', security)
    return security


@pytest.fixture
def llavero_real(hogar):
    """Un Llavero de macOS nuevo, desbloqueado y sin caducidad, que se borra al acabar."""
    (hogar / 'Library' / 'Keychains').mkdir(parents=True)
    archivo = shlex.quote(str(hogar / 'Library' / 'Keychains' / 'login.keychain-db'))

    def sh(guion):
        return subprocess.run(['/bin/sh', '-c', guion], capture_output=True, text=True, timeout=60)

    hecho = sh(f'security create-keychain -p prueba {archivo} && security set-keychain-settings {archivo} '
               f'&& security unlock-keychain -p prueba {archivo}')
    assert hecho.returncode == 0, hecho.stderr
    yield sh
    sh(f'security delete-keychain {archivo}')


# ---------------------------------------------------------------- qué se guarda

def test_la_clave_va_cifrada_al_archivo_y_su_llave_al_llavero(falso):
    llavero.guardar('openai', CLAVE)
    llavero.guardar('openrouter', 'sk-or-de-mentira')
    assert (llavero.leer('openai'), llavero.leer('openrouter')) == (CLAVE, 'sk-or-de-mentira')
    assert llavero.leer('anthropic') is None
    archivo = rutas.archivo_de_claves()
    assert CLAVE not in archivo.read_text() and '"openai"' in archivo.read_text()
    assert list(falso.guardado) == [LLAVE] and falso.guardado[LLAVE] not in archivo.read_text()
    assert archivo.stat().st_mode & 0o777 == 0o600 and archivo.parent.stat().st_mode & 0o777 == 0o700
    # Con la casa entera en un repositorio, ni `git add` ni las instantáneas de deshacer lo copian.
    ignorar = archivo.parent / '.gitignore'
    assert ignorar.read_text() == '*\n'
    ignorar.write_text('')  # se quedó a medias
    llavero.guardar('openai', CLAVE)
    assert ignorar.read_text() == '*\n'
    # Ni la clave ni su llave van en los argumentos, que se ven con `ps`.
    assert not any(s in a for orden in falso.ordenes for a in orden for s in (CLAVE, falso.guardado[LLAVE]))


def desde_otro_proceso(que, *args):
    """La app y la terminal son procesos distintos: lo que recuerda éste no se entera de lo que hace aquél."""
    propio, llavero._leidos = llavero._leidos, {}
    try:
        return que(*args)
    finally:
        llavero._leidos = propio


def test_lo_leido_se_recuerda_hasta_que_alguien_cambia_el_archivo(falso):
    llavero.guardar('openai', CLAVE)
    assert llavero.leer('openai') == CLAVE
    antes = len(falso.ordenes)
    # El protocolo sanea cada línea con todas las claves: ninguna vuelve a lanzar `security`.
    assert llavero.leer('openai') == CLAVE and llavero.leer('nvidia') is None
    assert len(falso.ordenes) == antes
    # «Guardar y usar» en la hoja de la clave: la sesión abierta tiene que verla en el mensaje siguiente.
    desde_otro_proceso(llavero.guardar, 'nvidia', 'nvapi-de-mentira')
    desde_otro_proceso(llavero.guardar, 'openai', 'sk-de-mentira-0002')
    assert (llavero.leer('nvidia'), llavero.leer('openai')) == ('nvapi-de-mentira', 'sk-de-mentira-0002')
    desde_otro_proceso(llavero.borrar, 'openai')
    assert llavero.leer('openai') is None


def test_guardar_y_borrar_quitan_tambien_la_de_antes(falso):
    llavero.guardar('ollama', 'de-ollama-123')
    falso.guardado[llavero.SERVICIO_ANTERIOR, 'openai'] = 'sk-de-antes-1'
    llavero.guardar('openai', CLAVE)
    assert not falso.de_antes()
    falso.guardado[llavero.SERVICIO_ANTERIOR, 'openai'] = 'sk-de-antes-1'
    llavero.borrar('openai')
    assert not falso.de_antes()
    assert llavero.leer('openai') is None and llavero.leer('ollama') == 'de-ollama-123'
    llavero.borrar('openai')  # no falla si no estaba


@pytest.mark.parametrize('llave', [None, 'no-es-una-llave'])
def test_sin_su_llave_no_hay_clave_y_se_puede_guardar_otra(falso, llave):
    llavero.guardar('openai', CLAVE)
    llavero.guardar('ollama', 'de-ollama-123')
    del falso.guardado[LLAVE]
    if llave:
        falso.guardado[LLAVE] = llave
    assert llavero.leer('openai', actual=True) is None
    llavero.guardar('openai', 'sk-de-mentira-0002')
    assert llavero.leer('openai') == 'sk-de-mentira-0002' and llavero.leer('ollama') is None


def _no_se_puede_escribir(*_, **__):
    raise OSError(28, 'No space left on device')


def _a_medias(cifradas, archivo, **_):
    archivo.write('{"open')
    _no_se_puede_escribir()


def test_un_corte_al_escribir_no_toca_lo_que_habia(falso, monkeypatch):
    llavero.guardar('openai', CLAVE)
    with monkeypatch.context() as corte:
        corte.setattr(llavero.json, 'dump', _a_medias)
        with pytest.raises(llavero.LlaveroNoDisponible, match='clave de ollama: No space left'):
            llavero.guardar('ollama', 'de-ollama-123')
    assert llavero.leer('openai', actual=True) == CLAVE
    assert sorted(p.name for p in rutas.carpeta_de_claves().iterdir()) == [
        '.gitignore', rutas.ARCHIVO_DE_CLAVES, rutas.ARCHIVO_DE_CLAVES + '.lock']


def test_un_archivo_danado_no_se_pisa(falso, capsys):
    llavero.guardar('openai', CLAVE)
    archivo = rutas.archivo_de_claves()
    danado = archivo.read_text().rstrip().rstrip('}')
    archivo.write_text(danado)
    for cambiar in (lambda: llavero.guardar('ollama', 'de-ollama-123'), lambda: llavero.borrar('openai')):
        with pytest.raises(llavero.LlaveroNoDisponible, match='dañado') as fallo:
            cambiar()
        assert str(archivo) in str(fallo.value) and archivo.read_text() == danado
    assert llavero.leer('openai') is None and llavero.leer('ollama') is None
    assert capsys.readouterr().err.count('dañado') == 1  # se dice una vez, no en cada mensaje
    archivo.unlink()
    llavero.guardar('ollama', 'de-ollama-123')
    assert llavero.leer('ollama') == 'de-ollama-123'


def test_dos_procesos_no_cambian_el_archivo_a_la_vez(falso):
    llavero.guardar('openai', CLAVE)
    with llavero._cerrojo():
        otro = threading.Thread(target=llavero.guardar, args=('ollama', 'de-ollama-123'))
        otro.start()
        otro.join(0.3)
        assert otro.is_alive()  # espera a que éste termine
    otro.join(30)
    assert llavero.leer('openai') == CLAVE and llavero.leer('ollama') == 'de-ollama-123'


# ---------------------------------------------------------------- cuando el Llavero falla

def _bloqueado(palabras):
    """Dice qué hay, pero ni lo enseña (`-w`) ni lo cambia."""
    if palabras[0] == 'find-generic-password' and '-w' not in palabras:
        return None
    return subprocess.CompletedProcess(palabras, 36, '', 'no')  # errSecInteractionNotAllowed


def _no_contesta(palabras):
    raise subprocess.TimeoutExpired(palabras, llavero.ESPERA)


@pytest.fixture
def reloj(monkeypatch):
    """El reloj de lo que se recuerda, en segundos, para no esperar de verdad."""
    ahora = SimpleNamespace(segundos=1000.0)
    monkeypatch.setattr(llavero, 'time', SimpleNamespace(monotonic=lambda: ahora.segundos))
    return ahora


@pytest.mark.parametrize('falla', [_bloqueado, _no_contesta], ids=['bloqueado', 'no contesta'])
def test_si_el_llavero_falla_no_cambia_nada_ni_se_olvida_lo_leido(falso, reloj, falla):
    llavero.guardar('openai', CLAVE)
    assert llavero.leer('openai') == CLAVE
    llave, archivo = falso.guardado[LLAVE], rutas.archivo_de_claves().read_text()
    sano, falso.falla = falso.falla, falla
    for cambiar in (lambda: llavero.guardar('ollama', 'de-ollama-123'), lambda: llavero.borrar('openai')):
        with pytest.raises(llavero.LlaveroNoDisponible):
            cambiar()
    reloj.segundos += llavero.VIGENCIA
    assert llavero.leer('openai') == CLAVE  # caducó, pero lo último leído sigue valiendo
    falso.falla = sano
    assert falso.guardado[LLAVE] == llave and rutas.archivo_de_claves().read_text() == archivo


@pytest.mark.parametrize('falla', [_bloqueado, _no_contesta], ids=['bloqueado', 'no contesta'])
@pytest.mark.parametrize('mudada', [True, False], ids=['ya en el archivo', 'sin mudar'])
def test_tras_un_fallo_se_reintenta_pronto_pero_no_en_cada_mensaje(falso, reloj, falla, mudada):
    if mudada:
        llavero.guardar('openai', CLAVE)
    else:
        falso.guardado[llavero.SERVICIO_ANTERIOR, 'openai'] = CLAVE
    sano, falso.falla = falso.falla, falla
    assert llavero.leer('openai') is None
    lanzadas = len(falso.ordenes)
    falso.falla = sano
    reloj.segundos += llavero.REINTENTO - 1
    assert llavero.leer('openai') is None and len(falso.ordenes) == lanzadas
    reloj.segundos += 1
    assert llavero.leer('openai') == CLAVE


def test_la_llave_que_el_llavero_no_guardo_no_cifra_nada(falso):
    falso.guardado[llavero.SERVICIO_ANTERIOR, 'openai'] = CLAVE
    falso.falla = lambda palabras: (subprocess.CompletedProcess(palabras, 0, '', '')
                                    if palabras[0] == 'add-generic-password' else None)
    with pytest.raises(llavero.LlaveroNoDisponible):
        llavero.guardar('ollama', 'de-ollama-123')
    # Con una llave que nadie tiene, borrar la de antes sería perderla.
    assert llavero.leer('openai') == CLAVE and falso.de_antes() == {'openai': CLAVE}


def test_guardada_queda_aunque_no_se_pueda_quitar_la_de_antes(falso):
    falso.guardado[llavero.SERVICIO_ANTERIOR, 'openai'] = 'sk-de-antes-1'
    falso.falla = lambda palabras: _no_contesta(palabras) if palabras[0] == 'delete-generic-password' else None
    llavero.guardar('openai', CLAVE)
    assert llavero.leer('openai') == CLAVE


# ---------------------------------------------------------------- lo que dejó una versión anterior

DE_ANTES = {'openai': CLAVE, 'ollama': 'de-ollama-123', 'openrouter': 'sk-or-de-mentira',
            'chatgpt-0123456789abcdef': 'llave-de-chatgpt'}


@pytest.fixture
def con_claves_de_antes(falso):
    for cuenta, clave in DE_ANTES.items():
        falso.guardado[llavero.SERVICIO_ANTERIOR, cuenta] = clave
    return falso


def test_las_claves_de_antes_pasan_todas_al_archivo(con_claves_de_antes):
    # Basta con leer una: las demás también dejan de estar enteras en el Llavero.
    assert llavero.leer('openai') == CLAVE
    assert list(con_claves_de_antes.guardado) == [LLAVE]
    assert {c: llavero.leer(c) for c in DE_ANTES} == DE_ANTES
    assert not any(clave in a for orden in con_claves_de_antes.ordenes for a in orden for clave in DE_ANTES.values())


@pytest.fixture
def con_una_ajena(con_claves_de_antes):
    """Además, la primera que da `security` es de alguien que la guardó a mano con el nombre «AlfalfaCode»."""
    ajena = (llavero.SERVICIO_ANTERIOR, 'ana')
    con_claves_de_antes.guardado = {ajena: 'de-ana', **con_claves_de_antes.guardado}
    con_claves_de_antes.nombres[ajena] = 'AlfalfaCode'
    return con_claves_de_antes


@pytest.mark.parametrize('caso', ['con_claves_de_antes', 'con_una_ajena'])
def test_al_abrir_una_sesion_ya_no_queda_ninguna_en_el_llavero(caso, request, tmp_path, monkeypatch):
    """También si la sesión no necesita ninguna: con Claude Code o con la clave en el entorno nadie las lee."""
    falso = request.getfixturevalue(caso)
    monkeypatch.setattr(chatgpt, '_cuenta', lambda: 'chatgpt-0123456789abcdef')
    carpeta = tmp_path / 'proyecto'
    carpeta.mkdir()
    sesion = terminal.TerminalManager('encargo', home=tmp_path / 'hogar', cwd=carpeta, model='claude-code/opus')
    try:
        assert DE_ANTES.items() <= falso.de_antes().items()
        sesion.runtime()
        assert falso.de_antes() == ({'ana': 'de-ana'} if caso == 'con_una_ajena' else {})
    finally:
        sesion.close()
    assert {c: llavero.leer(c) for c in DE_ANTES} == DE_ANTES


def test_una_clave_ajena_con_ese_nombre_se_queda_donde_esta(con_una_ajena):
    assert {c: llavero.leer(c) for c in DE_ANTES} == DE_ANTES
    assert con_una_ajena.de_antes() == {'ana': 'de-ana'}
    assert 'ana' not in rutas.archivo_de_claves().read_text()


@pytest.mark.parametrize('donde, falla', [('_escribir_archivo', _no_se_puede_escribir),
                                          ('_escribir_archivo', lambda *_: None),
                                          ('_cerrojo', _no_se_puede_escribir)],
                         ids=['no escribe', 'escribe mal', 'sin cerrojo'])
def test_si_no_quedan_bien_guardadas_siguen_donde_estaban(con_claves_de_antes, monkeypatch, donde, falla):
    monkeypatch.setattr(llavero, donde, falla)
    assert {c: llavero.leer(c) for c in DE_ANTES} == DE_ANTES
    assert con_claves_de_antes.de_antes() == DE_ANTES


@pytest.mark.parametrize('perdida', ['sin llave', 'con otra llave', 'entrada dañada'])
def test_si_la_del_archivo_no_se_abre_vale_la_del_llavero(falso, perdida):
    """Un Llavero restaurado de una copia de antes de la mudanza, o un archivo traído de otro Mac."""
    for cuenta in DE_ANTES:
        llavero.guardar(cuenta, 'la-del-archivo-' + cuenta)
    if perdida == 'entrada dañada':
        rutas.archivo_de_claves().write_text(json.dumps(dict.fromkeys(DE_ANTES, 'gAAAAA')))
    else:
        del falso.guardado[LLAVE]
        if perdida == 'con otra llave':
            falso.guardado[LLAVE] = Fernet.generate_key().decode()
    falso.guardado |= {(llavero.SERVICIO_ANTERIOR, c): clave for c, clave in DE_ANTES.items()}
    assert {c: llavero.leer(c, actual=True) for c in DE_ANTES} == DE_ANTES
    assert not falso.de_antes()
    assert desde_otro_proceso(lambda: {c: llavero.leer(c) for c in DE_ANTES}) == DE_ANTES


@pytest.mark.parametrize('caso', ['con_claves_de_antes', 'con_una_ajena'])
def test_varios_a_la_vez_no_pierden_ninguna(caso, request):
    falso, leidas = request.getfixturevalue(caso), []
    hilos = [threading.Thread(target=lambda c=c: leidas.append((c, llavero.leer(c, actual=True))))
             for c in list(DE_ANTES) * 3]
    hilos.append(threading.Thread(target=llavero.guardar, args=('anthropic', 'sk-ant-de-mentira')))
    for hilo in hilos:
        hilo.start()
    for hilo in hilos:
        hilo.join(30)
    assert set(leidas) == set(DE_ANTES.items()) and not DE_ANTES.keys() & falso.de_antes().keys()
    assert llavero.leer('anthropic', actual=True) == 'sk-ant-de-mentira'


def test_lo_que_aparezca_despues_en_el_llavero_no_cambia_una_clave_guardada(falso, capsys):
    """Una orden del agente puede escribir en el Llavero: no debe poder cambiar la clave por otra."""
    llavero.guardar('openai', CLAVE)
    falso.guardado[llavero.SERVICIO_ANTERIOR, 'openai'] = CLAVE  # la mudanza se cortó antes de borrarla
    assert llavero.leer('openai', actual=True) == CLAVE and not falso.de_antes()
    assert not capsys.readouterr().err
    falso.guardado[llavero.SERVICIO_ANTERIOR, 'openai'] = 'sk-de-otra-persona'
    assert llavero.leer('openai', actual=True) == CLAVE and not falso.de_antes()
    aviso = capsys.readouterr().err
    assert 'openai' in aviso and 'guárdala de nuevo' in aviso and 'sk-' not in aviso


# ---------------------------------------------------------------- quién puede leerlo

def test_las_herramientas_de_archivos_no_abren_el_archivo(falso, hogar):
    llavero.guardar('openai', CLAVE)
    archivo = rutas.archivo_de_claves()
    for raiz in (hogar, archivo.parent):
        tools = WorkspaceTools(SimpleNamespace(task={'cwd': str(raiz)}, manager=SimpleNamespace(home=None),
                                               excluded_tools=(), tool_specs=ON_REQUEST_TOOLS))
        ruta = str(archivo.resolve().relative_to(raiz.resolve()))
        with pytest.raises(ValueError):
            asyncio.run(tools.call('read_file', {'path': ruta}))


def test_ni_la_tarjeta_de_un_guion_ni_las_instrucciones_enlazadas_lo_ensenan(falso, hogar):
    llavero.guardar('openai', CLAVE)
    archivo = rutas.archivo_de_claves()
    (hogar / 'x.py').symlink_to(archivo)
    for ruta in (str(archivo), 'x.py'):
        guion = guiones.leer(['python3', ruta], hogar)
        assert 'texto' not in guion and 'claves' in guion['error']
    # Con la casa entera en un repositorio, el enlace no sale del proyecto.
    (hogar / '.git').mkdir()
    proyecto = hogar / 'proyecto'
    proyecto.mkdir()
    (proyecto / 'AGENTS.md').symlink_to(archivo)
    hallado = agents_md.cargar(proyecto)
    assert not hallado.proyecto and any('AGENTS.md' in a for a in hallado.avisos)


def test_sin_permiso_para_leerlas_se_dice_por_que(falso, monkeypatch, capsys):
    llavero.guardar('openai', CLAVE)

    def negado(*_, **__):
        raise PermissionError(1, 'Operation not permitted')

    monkeypatch.setattr(Path, 'read_text', negado)
    assert llavero.leer('openai') is None and llavero.leer('ollama') is None
    aviso = capsys.readouterr().err
    assert aviso.count('\n') == 1 and CLAVE not in aviso
    # Con ese texto, la tarjeta ofrece repetir la orden fuera del sandbox.
    assert is_likely_sandbox_denied('seatbelt', 1, aggregated=aviso)


def sandboxes(carpeta):
    """Las tres variantes con que corre una orden del agente."""
    base = SeatbeltSandbox(str(carpeta))
    return {'sin red': base, 'por dominios': with_proxy(base, 9), 'con red': with_network(base)}


def en_el_sandbox(sandbox, orden, carpeta):
    argv = asyncio.run(sandbox.prepare(orden))
    return subprocess.run(argv, cwd=carpeta, capture_output=True, text=True, timeout=60)


@real
def test_real_una_orden_del_sandbox_no_lee_las_claves(llavero_real, tmp_path):
    carpeta = tmp_path / 'proyecto'
    carpeta.mkdir()
    llavero.guardar('openai', CLAVE)
    assert llavero.leer('openai', actual=True) == CLAVE
    # Lo que haría un guion del agente que conozca AlfalfaCode por dentro: usar su propio código.
    # Va dentro de un guion de sh porque la suite aísla los Python que lanza directamente.
    (carpeta / 'x.py').write_text('import sys\nsys.path.insert(0, ' + repr(str(REPO)) + ')\n'
                                  'from alfalfa.proveedores import llavero\nprint(llavero.leer("openai"))\n')
    (carpeta / 'x.sh').write_text('exec ' + shlex.quote(sys.executable) + ' -B x.py\n')
    fuera = subprocess.run(['/bin/sh', 'x.sh'], cwd=carpeta, capture_output=True, text=True, timeout=60)
    assert fuera.stdout.strip() == CLAVE, fuera.stderr
    for nombre, sandbox in sandboxes(carpeta).items():
        dentro = en_el_sandbox(sandbox, ['/bin/sh', 'x.sh'], carpeta)
        assert dentro.stdout.strip() == 'None', nombre + ': ' + dentro.stderr


@real
def test_real_el_archivo_no_se_lee_por_ninguna_ruta_ni_se_cambia(llavero_real, hogar):
    """Con la casa entera como carpeta de trabajo, donde el sandbox sí deja escribir."""
    llavero.guardar('openai', CLAVE)
    archivo = rutas.archivo_de_claves().resolve()
    contenido = archivo.read_text()
    dato = os.stat(archivo)
    (hogar / 'enlace').symlink_to(archivo)
    copia = hogar / 'copia'
    copia.mkdir()
    (copia / archivo.name).write_text(contenido)
    caminos = [archivo, str(archivo).upper(), hogar / 'enlace', copia / archivo.name,
               '/System/Volumes/Data' + str(archivo), f'/.vol/{dato.st_dev}/{dato.st_ino}']
    q = shlex.quote
    guion = '\n'.join([*('cat ' + q(str(c)) for c in caminos),
                       f'cp {q(str(archivo))} c1; cat c1', f'cp -c {q(str(archivo))} c2; cat c2',
                       f'ln {q(str(archivo))} c3; cat c3', f'mv {q(str(archivo))} c4; cat c4',
                       f'mv {q(str(archivo.parent))} c5; cat c5/*', f'echo cambiado > {q(str(archivo))}',
                       f'echo nuevo > {q(str(archivo.parent / "nuevo"))}', f'rm -f {q(str(archivo))}', 'echo fin'])
    for nombre, sandbox in sandboxes(hogar).items():
        hecho = en_el_sandbox(sandbox, ['/bin/sh', '-c', guion], hogar)
        assert hecho.stdout.strip() == 'fin', nombre + ': ' + hecho.stdout
        assert archivo.read_text() == contenido and sorted(p.name for p in archivo.parent.iterdir()) == [
            '.gitignore', archivo.name, archivo.name + '.lock']


@real
def test_real_otras_apps_siguen_llegando_al_llavero_desde_el_sandbox(llavero_real, tmp_path):
    """`gh` y `git-credential-osxkeychain` guardan ahí sus credenciales: con red tienen que poder leerlas."""
    llavero_real('security add-generic-password -s otra-app -a yo -w de-otra-app')
    for nombre, sandbox in sandboxes(tmp_path).items():
        hecho = en_el_sandbox(sandbox, ['/bin/sh', '-c', 'security find-generic-password -s otra-app -w'], tmp_path)
        assert (hecho.stdout.strip() == 'de-otra-app') is (nombre != 'sin red'), nombre


@real
def test_real_las_claves_de_antes_salen_del_llavero(llavero_real):
    for cuenta, clave in DE_ANTES.items():
        assert llavero_real(f'security add-generic-password -s AlfalfaCode -a {cuenta} -l "AlfalfaCode {cuenta}" '
                            f'-w {clave}').returncode == 0
    assert {c: llavero.leer(c) for c in DE_ANTES} == DE_ANTES
    assert llavero_real('security find-generic-password -s AlfalfaCode').returncode == llavero.NO_ESTA
    llavero.borrar('openai')
    assert llavero.leer('openai') is None and llavero.leer('ollama') == DE_ANTES['ollama']
