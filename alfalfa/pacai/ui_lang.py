"""PACAI UI Lang (3.ª lluvia de ideas): una forma compacta, sólo datos, de escribir nodos `pacai.ui/1`.

Encendido con todos los modelos: es el formato en que el modelo escribe las pantallas. `MODELOS_MEDIDOS` sólo
dice con cuáles se midió y cumple el criterio de adopción (perfil-ui.md §10). `ALFALFA_PACAI_UI_LANG=0` lo apaga
con todos y deja el JSON con ejemplos; `ALFALFA_PACAI_UI_LANG=1` enciende además las piezas declarativas si el
cliente las declara. Los clientes no cambian: el motor lo traduce exacto a `pacai.ui/1`.

El prompt (`prompt_sangria`) va en inglés y sólo enseña a crear, con sangría; los textos que se ven siguen el idioma del
usuario. Cómo se cambia una pantalla va en el mensaje, junto a la pantalla actual (`pantalla_para_el_modelo`).
`ALFALFA_PACAI_UI_LANG=plano` vuelve al prompt anterior (en español, crear y cambiar con `> hijos`), sin pantalla en
el mensaje.

Una línea por nodo, en DFS desde `root`:

    id Comp ["posicional"] clave=valor … > hijo,hijo

- El posicional es una sola cadena JSON justo después del componente y es la prop que declara el catálogo
  (`Text.text`, `Panel.title`…). Nombrarla además, o ponerlo en un componente que no lo declara, es un error.
- Valores: JSON (`"texto"`, números, `true`, objetos, listas: `query` va como JSON compacto), una palabra suelta es
  un enum (`direction=vertical`) y `$clave` lee el estado (`{"$": "clave"}`). `@evento=` lleva las acciones.
- Sangría (sólo en un alta): el árbol también puede ir en la sangría, sin `> hijos`. Una línea cuelga de la última con
  menos sangría que tiene encima; un id que nombra la lista `>` de algún nodo va donde dice la lista. En un cambio no
  cuenta: si diría otra cosa que la lectura plana se rechaza, y la pantalla entera escrita desde root la sustituye
  (`lectura_de_cambio`).
- Herencia: el catálogo declara `inherit` (`{"period": "periodo"}`) y el motor pone `{"$": "periodo"}` si la prop
  falta. Un valor explícito prevalece.

Cambios (versión 3: el mismo bloque `view=…`; si la vista ya existe es un cambio contra la última revisión que el
motor le enseñó al modelo, y el modelo nunca escribe `rev`), aplicados enteros o nada. Sin
operadores, como el JSON de hoy: cada línea es el nodo entero.

    id Comp …                    alta si el id es nuevo; si ya existe, lo sustituye (con todos sus hijos tras >)
    -id                          borra el nodo, lo quita de su padre y se lleva lo que sólo colgaba de él

Un hijo que la línea del padre deja fuera también se va. Una línea idéntica a lo que ya hay se ignora, y en el
reintento de un alta la línea de un id que ya existe lo sustituye. En un alta sin `root`, la primera línea, si es un
contenedor que no cuelga de nadie, es la raíz con otro nombre (`raiz`, `fila`) y pasa a llamarse `root`; si no, un
Stack vertical nuevo envuelve los nodos de primer nivel. Son reparaciones que nunca cambian lo pedido.

Streaming (`Flujo`): se parsea sólo la línea completa; cada una se valida al llegar y se publica en cuanto ella y
sus ancestros hasta `root` existen. Por contenedor se publica sólo el prefijo contiguo de hijos llegados, así que
cada publicación es un árbol válido y sólo crece. Una línea mala se descarta sin corregirla; al cerrar, el motor
pide de una vez todas las que faltan y acepta un solo reintento.
"""
from __future__ import annotations

import copy
import json
import os
import re
import unicodedata
from collections.abc import Iterable
from dataclasses import dataclass, field
from typing import Any

from . import piezas
from .ui import BASE, CON_HIJOS, EVENTOS, Catalogo, ascii_de, eventos_en_ascii

__all__ = ['FLAG', 'VALLA_LANG', 'MODELOS_MEDIDOS', 'activo', 'forzado', 'medido', 'para_modelo', 'Ficha', 'fichas',
           'ErrorDeLinea', 'Linea', 'leer_linea', 'nodo_de',
           'Flujo', 'traducir', 'aplicar_cambio', 'a_lang', 'a_lang_sangria', 'resumen', 'prompt', 'prompt_sangria',
           'prompt_piezas', 'MAX_LINEAS_PROMPT', 'plano', 'cabecera_de_pantalla', 'pantalla_para_el_modelo',
           'LINEA_IDIOMA']

FLAG = 'ALFALFA_PACAI_UI_LANG'
VALLA_LANG = 'pacai-ui-lang'
MAX_LINEAS_PROMPT = 15

# El posicional y la línea del prompt de cada componente base (el catálogo base no lleva estas marcas en su esquema).
POSICIONAL_BASE = {'Text': 'text', 'Card': 'title', 'Button': 'label', 'Input': 'label', 'Select': 'label',
                   'Form': 'submit_label', 'Code': 'code'}
# Componentes sin título: un texto posicional (`ventas Table "Best sellers" columns=…`) es el título que el modelo
# quería ponerle. En un alta va encima, como Text, dentro del mismo padre (`Flujo._titulo_encima`); si no hay dónde, se
# quita.
TITULO_ENCIMA = ('Table', 'List', 'Chart')
# Cada prop como se escribe (`clave=…`, `clave=a|b`, `clave=true`): una palabra suelta la copia el modelo tal cual.
PROMPT_BASE = {
    'Stack': 'direction=vertical|horizontal|grid gap=none|small|medium|large',
    'Card': 'subtitle="…" meta="…" tags=[…] detail="…" image="https://…"',
    'Text': 'style=body|title|subtitle|caption|muted',
    'Table': 'columns=[{"key":…,"label":…}] rows=[…] filter={"$":"key","key":"column"} search=$key',
    'List': 'items=[{"id":…,"title":…,"subtitle":…}] search=$key',
    'Button': 'variant=primary|secondary|danger disabled=true',
    'Form': '',
    'Input': 'name=… kind=text|number|multiline|email|date placeholder="…" required=true',
    'Select': 'name=… options=[{"value":…,"label":…}] multiple=true required=true',
    'Chart': 'kind=bar|line|pie labels=[…] series=[{"name":…,"values":[…]}]',
    'Image': 'src="https://…" alt="…"',
    'Code': 'language=…',
    'Calc': 'name=m preset=margen compra=$… venta=$… cantidad=$…',
    'Data': 'name=q query={"tipo":…}',
}

# Tipos de campo que el catálogo base no tiene y que se escriben como texto, con el ejemplo que se pone si falta.
KIND_COMO_TEXTO = {'time': 'HH:MM', 'tel': '', 'url': 'https://…'}

_ID = re.compile(r'[a-z][a-z0-9_]*')
# Un id como lo escriben a veces los modelos: con tildes, eñes o mayúsculas después de la primera letra
# (`previsión_panel`, `serviceTable`). Se lee como su forma ASCII en minúsculas si el resultado es un id válido; dos ids
# distintos que dan la misma forma son un error (lo comprueba `Alias`), así que el árbol nunca cambia.
_ID_ANCHO = re.compile(r'[^\W\d_A-Z][\w]*')
_COMP = re.compile(r'[A-Z][A-Za-z0-9]*')
# `id "texto"` sin componente delante; detrás puede ir el componente (`comida "Comidas" Panel`).
_SIN_COMPONENTE = re.compile(r'([a-z][a-z0-9_]*)\s+("(?:[^"\\]|\\.)*")(?:\s+([A-Z][A-Za-z0-9]*))?(.*)$')
_CLAVE = re.compile(r'(@?)([A-Za-z_][A-Za-z0-9_]*)=')
_ENLACE = re.compile(r'\$([A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*)?)')
_PALABRA = re.compile(r'[^\s"{}\[\]>,=]+')
_JSON = json.JSONDecoder()


# Los modelos con los que PACAI UI Lang cumple el criterio de adopción (perfil-ui.md §10: ≥95 % de pantallas
# válidas a la primera, límite inferior de Wilson ≥90 % y al menos un 20 % menos de coste por pantalla exacta que el
# JSON con ejemplos). Es informativo: el formato va encendido con todos (`para_modelo`).
MODELOS_MEDIDOS = frozenset({'gpt-6-luna', 'claude-haiku-5-5'})
_SI = ('1', 'true', 'si', 'sí')
_NO = ('0', 'false', 'no')
_PLANO = 'plano'
_INSTANTANEA = re.compile(r'-(?:\d{4}-\d{2}-\d{2}|\d{8})$')


def forzado(entorno: dict | None = None) -> bool | None:
    """Lo que dice `ALFALFA_PACAI_UI_LANG`: True (encendido, con las piezas declarativas), False (apagado con todos:
    el JSON con ejemplos) o None (sin la variable, o con otro valor: encendido sin piezas)."""
    valor = (os.environ if entorno is None else entorno).get(FLAG, '').strip().lower()
    return True if valor in _SI else False if valor in _NO else None


def plano(entorno: dict | None = None) -> bool:
    """`ALFALFA_PACAI_UI_LANG=plano`: el formato sigue encendido, con el prompt anterior (en español, crear y cambiar
    con `> hijos`) y sin la pantalla en el mensaje. Es la vuelta atrás del prompt con sangría."""
    return (os.environ if entorno is None else entorno).get(FLAG, '').strip().lower() == _PLANO


def activo(entorno: dict | None = None) -> bool:
    """Si el flag fuerza el formato con cualquier modelo (y con él, las piezas declarativas)."""
    return forzado(entorno) is True


def medido(modelo: str | None) -> bool:
    """Si `modelo` es uno de `MODELOS_MEDIDOS`, con o sin el prefijo del proveedor (`chatgpt/gpt-6-luna`,
    `openrouter/anthropic/claude-haiku-5.5`) o una instantánea con fecha."""
    nombre = str(modelo or '').strip().lower().rsplit('/', 1)[-1].split(':', 1)[0].replace('.', '-')
    return _INSTANTANEA.sub('', nombre) in MODELOS_MEDIDOS


def para_modelo(modelo: str | None, entorno: dict | None = None) -> bool:
    """Si el modelo de la sesión escribe las pantallas en PACAI UI Lang: sí con cualquier modelo, salvo que
    `ALFALFA_PACAI_UI_LANG=0` lo apague. `modelo` se mantiene por si un modelo concreto necesitara el JSON."""
    return forzado(entorno) is not False


# -- catálogo ------------------------------------------------------------------------------------------------
@dataclass
class Ficha:
    """Lo que el formato necesita saber de un componente."""
    componente: str
    posicional: str | None = None
    hereda: dict[str, str] = field(default_factory=dict)
    hijos: bool = False
    eventos: tuple[str, ...] = ()
    resumen: str = ''


def fichas(catalogo: Catalogo) -> dict[str, Ficha]:
    """Las fichas de los componentes del catálogo. Uno propio declara `positional` (nombre de prop) e `inherit`
    (prop → clave del estado) junto a su `props`; el esquema de sus props da la línea del prompt."""
    salida: dict[str, Ficha] = {}
    if catalogo.base:
        for nombre in BASE:
            salida[nombre] = Ficha(nombre, POSICIONAL_BASE.get(nombre), {}, nombre in CON_HIJOS,
                                   tuple(EVENTOS.get(nombre, ())), PROMPT_BASE[nombre])
    if catalogo.piezas:
        salida['Calc'] = Ficha('Calc', resumen=PROMPT_BASE['Calc'])
        salida['Data'] = Ficha('Data', hijos=True, resumen=PROMPT_BASE['Data'])
    for nombre, spec in catalogo.propios.items():
        hereda = spec.get('inherit') if isinstance(spec.get('inherit'), dict) else {}
        posicional = spec.get('positional') if isinstance(spec.get('positional'), str) else None
        salida[nombre] = Ficha(nombre, posicional, dict(hereda), bool(spec.get('children')),
                               tuple(spec.get('events') or ()), _resumen_de(spec, posicional, hereda))
    return salida


def _resumen_de(spec: dict, posicional: str | None, hereda: dict) -> str:
    """La línea del prompt de un componente propio, sacada de su esquema: enums como `a|b` y las consultas con su
    `tipo` fijo y el resto de sus claves."""
    partes = []
    for clave, esquema in ((spec.get('props') or {}).get('properties') or {}).items():
        if clave == posicional or clave in hereda:
            continue
        if isinstance(esquema.get('enum'), list):
            partes.append(clave + '=' + '|'.join(str(v) for v in esquema['enum']))
        elif esquema.get('type') == 'object' and isinstance(esquema.get('properties'), dict):
            # Una pista que ya es JSON válido: el modelo la copia tal cual (`"campo":"subieron|bajaron"`).
            interior = []
            for k, v in esquema['properties'].items():
                if 'const' in v:
                    interior.append(json.dumps(k) + ':' + json.dumps(v['const'], ensure_ascii=False))
                elif isinstance(v.get('enum'), list):
                    interior.append(json.dumps(k) + ':"' + '|'.join(str(x) for x in v['enum']) + '"')
                elif v.get('type') == 'array':
                    interior.append(json.dumps(k) + ':[…]')
                else:
                    interior.append(json.dumps(k) + ':…')
            partes.append(clave + '={' + ','.join(interior) + '}')
        elif esquema.get('type') == 'boolean':
            partes.append(clave + '=true')
        else:
            partes.append(clave + '=…')
    return ' '.join(partes)


# -- una línea -----------------------------------------------------------------------------------------------
class ErrorDeLinea(ValueError):
    def __init__(self, motivo: str, ident: str | None = None):
        super().__init__(motivo)
        self.motivo, self.ident = motivo, ident


@dataclass
class Linea:
    tipo: str                                   # alta | cambio | baja
    ident: str
    componente: str | None = None
    sobrante: str | None = None                 # una palabra con mayúscula antes del componente (`riesgo Tabla Table`)
    posicional: Any = None
    hay_posicional: bool = False
    props: dict[str, Any] = field(default_factory=dict)
    eventos: dict[str, Any] = field(default_factory=dict)
    operador: str | None = None                 # None | '>' | '+>'
    hijos: list[str] = field(default_factory=list)
    escritos: dict[str, str] = field(default_factory=dict)    # id normalizado → como lo escribió el modelo


def _valor(texto: str, i: int) -> tuple[Any, int]:
    """El valor que empieza en `texto[i]` y dónde acaba."""
    if texto.startswith('$', i):
        m = _ENLACE.match(texto, i)
        if not m:
            raise ErrorDeLinea('Un enlace es $clave (letras, cifras y _).')
        return {'$': m.group(1)}, m.end()
    if texto[i] in '"{[' or texto[i] == '-' or texto[i].isdigit() or texto.startswith(('true', 'false', 'null'), i):
        try:
            valor, fin = _JSON.raw_decode(texto, i)
        except ValueError:
            valor, fin = None, -1
        if fin != -1 and (fin == len(texto) or texto[fin].isspace()):
            return valor, fin
        if texto[i] in '"{[':
            raise ErrorDeLinea('JSON mal cerrado en «' + texto[i:i + 40] + '».')
    m = _PALABRA.match(texto, i)
    if not m:
        raise ErrorDeLinea('No entiendo «' + texto[i:i + 30] + '».')
    return m.group(0), m.end()


def normalizar_id(texto: str) -> str | None:
    """`previsión_panel` → `prevision_panel`, `serviceTable` → `servicetable`; None si no queda un id válido."""
    if _ID.fullmatch(texto):
        return texto
    if not _ID_ANCHO.fullmatch(texto):
        return None
    sin_tildes = ''.join(c for c in unicodedata.normalize('NFD', texto) if not unicodedata.combining(c)).lower()
    return sin_tildes if _ID.fullmatch(sin_tildes) else None


def _id(texto: str, salida: Linea) -> str | None:
    ident = normalizar_id(texto)
    if ident is not None and ident != texto:
        salida.escritos[ident] = texto
    return ident


class Alias:
    """Los ids que se normalizaron en un bloque: dos formas distintas que dan el mismo id no se juntan nunca (sería
    adivinar que son el mismo nodo). Los ids de la pantalla que ya existe cuentan como escritos tal cual."""

    def __init__(self, existentes=()):
        self.formas: dict[str, str] = {i: i for i in existentes}

    def comprobar(self, linea: Linea) -> list[str]:
        """Las reparaciones que deja la línea. `ErrorDeLinea` si choca con otra forma del mismo id."""
        notas = []
        for ident in [linea.ident, *linea.hijos]:
            forma = linea.escritos.get(ident, ident)
            antes = self.formas.setdefault(ident, forma)
            if antes != forma:
                raise ErrorDeLinea(f'«{antes}» y «{forma}» son ids distintos que sólo cambian en tildes o mayúsculas; '
                                   'los ids van en a-z, 0-9 y _.', linea.ident)
            if ident in linea.escritos and f'{forma} → {ident}' not in notas:
                notas.append(f'{forma} → {ident}')
        return notas


def leer_linea(linea: str) -> Linea:
    """Una línea de PACAI UI Lang, sin mirar el catálogo. `ErrorDeLinea` si no sigue la gramática."""
    texto = linea.strip()
    if texto.startswith('-'):
        crudo = texto[1:].strip()                  # `- fuente` también: el espacio no cambia lo que pide
        salida = Linea('baja', crudo)
        ident = _id(crudo, salida)
        if ident is None:
            raise ErrorDeLinea('Una baja es -id, sin nada más.')
        salida.ident = ident
        return salida
    if texto.startswith('~'):
        m = _ID.match(texto, 1)
        if not m:
            raise ErrorDeLinea('Un cambio empieza por ~id.')
        salida, i = Linea('cambio', m.group(0)), m.end()
    else:
        m = _ID_ANCHO.match(texto)
        salida = Linea('alta', '')
        ident = _id(m.group(0), salida) if m else None
        if ident is None or m.end() < len(texto) and not texto[m.end()].isspace():
            raise ErrorDeLinea('Una línea empieza por un id [a-z][a-z0-9_]*.')
        salida.ident = ident
        j = m.end()
        while j < len(texto) and texto[j].isspace():
            j += 1
        c = _COMP.match(texto, j) if j > m.end() else None
        if not c or c.end() < len(texto) and not texto[c.end()].isspace():
            raise ErrorDeLinea('Falta el componente después del id.', salida.ident)
        salida.componente, i = c.group(0), c.end()
        # `riesgo Tabla Table …`: el nombre del componente traducido delante del de verdad. Lo decide `nodo_de`, que
        # mira el catálogo.
        k = i
        while k < len(texto) and texto[k].isspace():
            k += 1
        otro = _COMP.match(texto, k) if k > i else None
        if otro and (otro.end() == len(texto) or texto[otro.end()].isspace()):
            salida.sobrante, salida.componente, i = salida.componente, otro.group(0), otro.end()
    primero = True
    try:
        while i < len(texto):
            if texto[i].isspace():
                i += 1
                continue
            if texto.startswith(('+>', '>'), i):
                salida.operador = '+>' if texto[i] == '+' else '>'
                resto = texto[i + len(salida.operador):].strip()
                if not resto and salida.operador == '>':
                    salida.operador = None             # `>` sin nada detrás: sin hijos, como si no estuviera
                    break
                hijos = [_id(h.strip(), salida) for h in resto.split(',')] if resto else []
                if not hijos or any(h is None for h in hijos):
                    raise ErrorDeLinea('Los hijos van como id,id tras ' + salida.operador + ', al final de la línea.')
                if len(set(hijos)) != len(hijos):
                    raise ErrorDeLinea('Un hijo repetido en la lista.')
                salida.hijos = hijos
                break
            if texto[i] == '"' or (texto[i] == '$' and primero and not _CLAVE.match(texto, i)):
                if not primero:
                    raise ErrorDeLinea('Un texto suelto sólo va justo después del componente.')
                salida.posicional, i = _valor(texto, i)      # un texto o un enlace $clave: un valor por posición
                salida.hay_posicional = True
                primero = False
                continue
            m = _CLAVE.match(texto, i)
            if not m:
                raise ErrorDeLinea('Esperaba clave=valor en «' + texto[i:i + 30] + '».')
            if m.end() >= len(texto) or texto[m.end()].isspace():
                raise ErrorDeLinea(m.group(2) + '= sin valor.')
            valor, i = _valor(texto, m.end())
            destino = salida.eventos if m.group(1) else salida.props
            if m.group(2) in destino:
                raise ErrorDeLinea(m.group(2) + ' repetida.')
            if m.group(1) and not isinstance(valor, (dict, list)):
                raise ErrorDeLinea('@' + m.group(2) + ' lleva acciones en JSON: {"send":"…"}.')
            destino[m.group(2)] = valor
            primero = False
    except ErrorDeLinea as exc:
        exc.ident = salida.ident
        raise
    return salida


def _filtro_que_vale(ident: str, componente: str, props: dict, notas: list[str] | None) -> None:
    """`filter` y `search` de Table y List, como el esquema los admite; lo que no se puede leer se quita con una nota en
    vez de perder la tabla. `filter={"$":"prio","key":"priority"}` sólo en Table, con `key` entre las columnas;
    `search=$q` en las dos. Las claves del estado pasan a ASCII, como `name`."""
    def quitar(prop: str, motivo: str) -> None:
        del props[prop]
        nota = f'{ident}: {prop} ignorado, {motivo}.'
        if notas is not None and nota not in notas:
            notas.append(nota)

    if 'filter' in props:
        filtro = props['filter']
        columnas = {c.get('key') for c in props.get('columns') or [] if isinstance(c, dict)}
        if componente != 'Table':
            quitar('filter', 'sólo una Table filtra por columna; List admite search')
        elif not (isinstance(filtro, dict) and isinstance(filtro.get('$'), str) and isinstance(filtro.get('key'), str)
                  and set(filtro) == {'$', 'key'}):
            quitar('filter', 'se escribe filter={"$":"clave","key":"columna"}')
        elif filtro['key'] not in columnas:
            quitar('filter', f'{filtro["key"]} no es una columna')
        else:
            filtro['$'] = ascii_de(filtro['$'])
    if 'search' in props:
        busca = props['search']
        if not (isinstance(busca, dict) and set(busca) == {'$'} and isinstance(busca['$'], str)):
            quitar('search', 'se escribe search=$clave, la de un Input')
        else:
            busca['$'] = ascii_de(busca['$'])


# Una opción que quiere decir «todas» (`All`, `All regions`, `Todas`, `Any`…) en el Select de un filtro.
_OPCION_TODAS = re.compile(r'(all|any|every|tod[oa]s?|cualquiera?)\b', re.I)


def filtros_que_casan(nodos: dict[str, dict]) -> list[str]:
    """Lo que hace que el filtro de una Table esconda filas sin querer, arreglado en la pantalla ya entera:

    - Una opción «todas» (`{"value":"all","label":"All regions"}`) cuyo valor no está en la columna pasa a valor vacío,
      que deja ver todas las filas. Si ese valor sí está en alguna fila, no se toca.
    - Una opción que ya casa con una fila sin mayúsculas o por su etiqueta (`high` y `High`) pasa a llevar el texto
      exacto de la fila, para que quien lee la pantalla vea lo mismo en los dos sitios.
    - Si el Select del filtro comparte `name` con un campo de un Form (el filtro de departamento y el departamento de un
      alta), el del filtro pasa a llamarse `<name>_filtro`, también en `filter` y `search`.

    Devuelve las notas. Cambia los nodos en su sitio. Sólo mira filas escritas en la pantalla, no las que vienen del
    estado."""
    from .ui import _plano

    notas: list[str] = []
    padres = {h: n['id'] for n in nodos.values() for h in n.get('children') or []}

    def en_form(ident: str) -> bool:
        vistos = set()
        while ident in padres and ident not in vistos:
            vistos.add(ident)
            ident = padres[ident]
            if (nodos.get(ident) or {}).get('component') == 'Form':
                return True
        return False

    for tabla in nodos.values():
        props = tabla.get('props') or {}
        filtro = props.get('filter')
        if tabla.get('component') != 'Table' or not isinstance(filtro, dict) or not isinstance(filtro.get('$'), str):
            continue
        clave = filtro['$']
        campos = [n for n in nodos.values() if n.get('component') in ('Select', 'Input')
                  and (n.get('props') or {}).get('name') == clave]
        selects = [n for n in campos if n['component'] == 'Select' and not en_form(n['id'])]
        if len(campos) > 1 and len(selects) == 1 and any(en_form(n['id']) for n in campos):
            nuevo = clave + '_filtro'
            selects[0]['props']['name'] = nuevo
            for otra in nodos.values():
                for prop in ('filter', 'search'):
                    enlace = (otra.get('props') or {}).get(prop)
                    if isinstance(enlace, dict) and enlace.get('$') == clave:
                        enlace['$'] = nuevo
            notas.append(f'{selects[0]["id"]}: name={clave} también es un campo de un Form; el filtro pasa a {nuevo}.')
            clave = nuevo
        filas = props.get('rows')
        if not isinstance(filas, list) or len(selects) != 1:
            continue
        exactos = {}
        for f in filas:
            v = f.get(filtro.get('key')) if isinstance(f, dict) else None
            if isinstance(v, str) and _plano(v):
                exactos.setdefault(_plano(v), v)
        valores = {_plano(f.get(filtro.get('key'))) for f in filas if isinstance(f, dict)}
        for opcion in (selects[0]['props'].get('options') or []):
            if not isinstance(opcion, dict) or opcion.get('value') in exactos.values() \
                    or _plano(opcion.get('value')) == '':
                continue
            igual = next((exactos[_plano(x)] for x in (opcion.get('value'), opcion.get('label'))
                          if _plano(x) in exactos), None)
            if igual is not None:
                # El filtro ya la encuentra (sin mayúsculas o por la etiqueta), pero quien lee la pantalla ve dos
                # textos distintos: «high» en la opción y «High» en la fila. Se escribe como en la fila.
                notas.append(f'{selects[0]["id"]}: la opción {json.dumps(opcion.get("value"), ensure_ascii=False)} '
                             f'se escribe como en las filas, {json.dumps(igual, ensure_ascii=False)}.')
                opcion['value'] = igual
                continue
            if _plano(opcion.get('value')) in valores:
                continue
            texto = f'{opcion.get("label") or ""} {opcion.get("value") or ""}'.strip()
            if _OPCION_TODAS.match(texto):
                notas.append(f'{selects[0]["id"]}: la opción {json.dumps(opcion.get("value"), ensure_ascii=False)} '
                             '(todas) no está en las filas; pasa a valor vacío, que las deja ver todas.')
                opcion['value'] = ''
    return notas


def _selects_por_nombre(nodos: dict[str, dict]) -> dict[str, dict]:
    """El Select de una sola opción elegida que escribe cada clave (el primero, si hay varios)."""
    salida: dict[str, dict] = {}
    for nodo in nodos.values():
        p = nodo.get('props') or {}
        if nodo.get('component') == 'Select' and isinstance(p.get('name'), str) and not p.get('multiple'):
            salida.setdefault(p['name'], nodo)
    return salida


def si_que_vale(nodos: dict[str, dict]) -> list[str]:
    """`si={"$":"k","es":"v"}`: el nodo sólo se ve mientras el Select de `name` k guarda v. Con la pantalla ya entera:

    - Si `es` casa con una opción sin mayúsculas o por su etiqueta (`marzo` y `{"value":"mar","label":"Marzo"}`), pasa
      a llevar el valor exacto de la opción.
    - Si no lo escribe ningún Select, o no casa con ninguna opción, el `si` se quita y el nodo se ve siempre: mejor
      enseñar de más que esconder para siempre.

    Devuelve las notas. Cambia los nodos en su sitio."""
    from .ui import _plano

    notas: list[str] = []
    selects = _selects_por_nombre(nodos)
    for nodo in nodos.values():
        props = nodo.get('props') or {}
        si = props.get('si')
        if si is None:
            continue
        if not (isinstance(si, dict) and isinstance(si.get('$'), str) and isinstance(si.get('es'), str)):
            del props['si']
            notas.append(f'{nodo["id"]}: si ignorado, se escribe si={{"$":"clave","es":"valor"}}.')
            continue
        select = selects.get(si['$'])
        if select is None:
            del props['si']
            notas.append(f'{nodo["id"]}: si ignorado, ningún Select guarda {si["$"]}; se ve siempre.')
            continue
        opciones = [o for o in (select['props'].get('options') or []) if isinstance(o, dict)]
        if any(o.get('value') == si['es'] for o in opciones):
            continue
        igual = next((o.get('value') for o in opciones for x in (o.get('value'), o.get('label'))
                      if _plano(x) and _plano(x) == _plano(si['es'])), None)
        if isinstance(igual, str):
            notas.append(f'{nodo["id"]}: si es="{si["es"]}" se escribe como la opción, "{igual}".')
            si['es'] = igual
        else:
            del props['si']
            notas.append(f'{nodo["id"]}: si ignorado, "{si["es"]}" no es una opción de {si["$"]}; se ve siempre.')
    return notas


def estado_de_si(nodos: dict[str, dict], estado: dict) -> dict:
    """El valor de partida de cada Select del que depende un `si` y que aún no está en `estado`: su primera opción (o
    vacío si es `required`). Sin él, la app y la web empiezan sin valor y esconderían todos los paneles."""
    claves = {(n.get('props') or {}).get('si', {}).get('$') for n in nodos.values()
              if isinstance((n.get('props') or {}).get('si'), dict)}
    salida = {}
    for nombre, select in _selects_por_nombre(nodos).items():
        if nombre not in claves or nombre in estado:
            continue
        opciones = [o for o in (select['props'].get('options') or []) if isinstance(o, dict)]
        salida[nombre] = '' if select['props'].get('required') is True or not opciones else opciones[0].get('value')
    return salida


def nodo_de(linea: Linea, catalogo: Catalogo, tabla: dict[str, Ficha], ficha: Ficha | None = None,
            reparaciones: list[str] | None = None, avisos: list[str] | None = None) -> dict:
    """El nodo `pacai.ui/1` de una línea de alta, ya validado contra el catálogo. `ErrorDeLinea` si no vale.
    Con `reparaciones` (sólo en un alta) el texto posicional y la misma prop nombrada no son un error: se queda la
    nombrada y se anota ahí. `avisos`: dónde anotar lo que se arregla también en un cambio (por defecto, ahí mismo)."""
    notas = reparaciones if avisos is None else avisos
    if linea.sobrante is not None:
        # Sólo si la palabra de delante no es un componente y la de detrás sí: si no, es un valor sin `clave=`.
        if linea.sobrante in tabla or linea.componente not in tabla:
            raise ErrorDeLinea(f'Esperaba clave=valor en «{linea.componente}».', linea.ident)
        nota = f'{linea.ident}: «{linea.sobrante}» sobraba antes de {linea.componente}.'
        if notas is not None and nota not in notas:
            notas.append(nota)
    ficha = ficha or tabla.get(linea.componente or '')
    if ficha is None:
        raise ErrorDeLinea(f'{linea.componente} no está en el catálogo.', linea.ident)
    props = _props_con_posicional(linea, ficha, reparaciones)
    if ficha.componente == 'Input' and props.get('kind') in KIND_COMO_TEXTO:
        # Un tipo de campo que el catálogo no tiene y que se escribe igual como texto: se pide como texto, con un
        # ejemplo de la forma si no lo trae. Cambia sólo el teclado del campo, no lo que se pide.
        ejemplo = KIND_COMO_TEXTO[props['kind']]
        nota = f'{linea.ident}: kind={props["kind"]} se pide como texto.'
        props['kind'] = 'text'
        if ejemplo:
            props.setdefault('placeholder', ejemplo)
        if notas is not None and nota not in notas:
            notas.append(nota)
    if ficha.componente == 'Select' and props.get('kind') == 'text':
        # `kind` es de Input. Con `text`, su valor por defecto, no pide nada; con otro (`date`) no se adivina.
        del props['kind']
        nota = f'{linea.ident}: kind=text ignorado, Select no lo tiene.'
        if notas is not None and nota not in notas:
            notas.append(nota)
    for prop, clave in ficha.hereda.items():
        props.setdefault(prop, {'$': clave})
    spec = catalogo.propios.get(ficha.componente) or {}
    esquema = spec.get('props') or {}
    for prop in esquema.get('required') or []:
        defecto = (esquema.get('properties') or {}).get(prop, {})
        if prop not in props and 'default' in defecto:
            props[prop] = copy.deepcopy(defecto['default'])     # sólo los defaults que declara el catálogo
    for prop, valor in list(props.items()):
        # Un número sin comillas donde el componente propio pide texto (`Metric "Vencidos" value=7`) se lee como el
        # mismo texto: se ve igual y no cambia lo pedido. Cualquier otra cosa sigue validándose tal cual.
        tipo = ((esquema.get('properties') or {}).get(prop) or {}).get('type')
        if tipo == 'string' and isinstance(valor, (int, float)) and not isinstance(valor, bool):
            props[prop] = json.dumps(valor)
            nota = f'{linea.ident}: {prop}={props[prop]} se lee como texto.'
            if notas is not None and nota not in notas:
                notas.append(nota)
    if 'gap' in props and spec and esquema.get('additionalProperties') is False and \
            'gap' not in (esquema.get('properties') or {}):
        # El espacio entre hijos de Stack, escrito en un componente propio que no lo tiene (`resumen Grid columns=3
        # gap=small`): sólo cambia cómo se ve, así que se quita en vez de perder la pieza y todo lo que lleva dentro.
        del props['gap']
        nota = f'{linea.ident}: gap ignorado, {ficha.componente} no lo tiene.'
        if notas is not None and nota not in notas:
            notas.append(nota)
    if ficha.componente in ('Table', 'List') and not spec:
        _filtro_que_vale(linea.ident, ficha.componente, props, notas)
    if isinstance(props.get('name'), str) and ascii_de(props['name']) != props['name']:
        # El campo y las acciones que lo leen (`with`) pasan a ASCII igual, como en JSON (`ui._normalizar_nodo`).
        if reparaciones is not None:
            reparaciones.append(f'{props["name"]} → {ascii_de(props["name"])}: los nombres van en a-z, 0-9 y _.')
        props['name'] = ascii_de(props['name'])
    nodo: dict[str, Any] = {'id': linea.ident, 'component': ficha.componente}
    if props:
        nodo['props'] = props
    if linea.operador == '+>':
        raise ErrorDeLinea('+> sólo va en un cambio (~id); en un alta los hijos van con >.', linea.ident)
    if linea.hijos:
        if not ficha.hijos:
            raise ErrorDeLinea(f'{ficha.componente} no admite hijos.', linea.ident)
        nodo['children'] = list(linea.hijos)
    if linea.eventos:
        fuera = set(linea.eventos) - set(ficha.eventos)
        if fuera:
            raise ErrorDeLinea(f'{ficha.componente} no tiene el evento ' + ', '.join(sorted(fuera))
                               + (' (tiene ' + ', '.join(ficha.eventos) + ')' if ficha.eventos else '') + '.',
                               linea.ident)
        nodo['events'] = eventos_en_ascii(linea.eventos)
        if reparaciones is not None:
            reparaciones += [nota for nota in _acciones_en_ascii(linea.eventos, nodo['events'])
                             if nota not in reparaciones]
        cambio = nodo['events'].get('change')
        acciones = cambio if isinstance(cambio, list) else [cambio]
        quedan = [a for a in acciones if not (isinstance(a, dict) and 'send' in a)]
        if cambio is not None and len(quedan) < len(acciones):
            # `@change={"send":"filtrar_estado","with":["estado"]}` en un Select, para filtrar: change sólo admite
            # set. El campo ya guarda su valor solo, y otra acción lo manda con `with`; sin el send la pieza no se
            # pierde.
            if quedan:
                nodo['events']['change'] = quedan if isinstance(cambio, list) else quedan[0]
            else:
                del nodo['events']['change']
            if not nodo['events']:
                del nodo['events']
            nota = f'{linea.ident}: @change no llama al modelo (sólo admite set); se quita el send.'
            if notas is not None and nota not in notas:
                notas.append(nota)
    _validar(nodo, catalogo, linea.ident)
    return nodo


def _acciones_en_ascii(escritos: dict, leidos: dict) -> list[str]:
    """Las reparaciones de los nombres de acción que se pasaron a ASCII, como las de los ids: `añadir_gasto →
    anadir_gasto`. En JSON el motor ya los pasaba (`ui.eventos_en_ascii`); en PACAI UI Lang se perdía el botón."""
    def nombres(eventos):
        for spec in eventos.values():
            for accion in spec if isinstance(spec, list) else [spec]:
                if isinstance(accion, dict):
                    yield accion.get('send')
                    yield from accion.get('with') or []
                    yield from accion.get('set') or {}
    return [f'{a} → {b}: los nombres van en a-z, 0-9 y _.'
            for a, b in zip(nombres(escritos), nombres(leidos)) if isinstance(a, str) and a != b]


def _props_con_posicional(linea: Linea, ficha: Ficha, reparaciones: list[str] | None = None) -> dict:
    props = dict(linea.props)
    if linea.hay_posicional:
        if ficha.posicional is None:
            if reparaciones is not None and ficha.componente in TITULO_ENCIMA and isinstance(linea.posicional, str):
                reparaciones.append(f'{linea.ident}: {ficha.componente} no lleva título; se quita '
                                    f'{json.dumps(linea.posicional, ensure_ascii=False)}.')
                return props
            raise ErrorDeLinea(f'{ficha.componente} no tiene texto posicional; nombra la prop.', linea.ident)
        if ficha.posicional in props:
            if reparaciones is None:
                raise ErrorDeLinea(f'{ficha.posicional} va posicional o nombrada, no las dos.', linea.ident)
            reparaciones.append(f'{linea.ident}: {ficha.posicional} iba posicional y nombrada; se queda la nombrada.')
            return props
        props = {ficha.posicional: linea.posicional, **props}
    return props


def _validar(nodo: dict, catalogo: Catalogo, ident: str) -> None:
    errores = catalogo.errores_del_nodo(nodo)
    if errores:
        raise ErrorDeLinea('; '.join(errores[:3]), ident)


# -- alta completa en streaming --------------------------------------------------------------------------------
@dataclass
class Diagnostico:
    linea: int | None
    ident: str | None
    motivo: str

    def texto(self) -> str:
        donde = (f'línea {self.linea}' if self.linea else '') + (f' ({self.ident})' if self.ident else '')
        return (donde.strip() + ': ' if donde.strip() else '') + self.motivo


class Flujo:
    """Un alta completa que llega por trozos. `alimentar` devuelve las publicaciones nuevas (listas de nodos
    `pacai.ui/1` a mandar como `patch`); `cerrar` da el árbol final y lo que hay que pedirle al modelo."""

    def __init__(self, catalogo: Catalogo, tabla: dict[str, Ficha] | None = None):
        self.catalogo = catalogo
        self.tabla = tabla if tabla is not None else fichas(catalogo)
        self.pendiente = ''
        self.nodos: dict[str, dict] = {}            # válidos, en orden de llegada
        self.publicado: dict[str, dict] = {}        # id → el nodo tal como se publicó (con sus hijos visibles)
        self.diagnosticos: list[Diagnostico] = []
        self.n = 0
        self.cerrado = False
        self.reintentado = False
        self.reparaciones: list[str] = []          # lo que el motor arregló sin cambiar lo pedido
        self.root_rechazado = False                # una línea de root (aunque sea ilegible) no valió
        self.hijos_rechazados: set[str] = set()    # hijos de una línea de alta que no valió
        self.primero: str | None = None            # el id de la primera línea si valió; '' si no valió
        self.provisional: dict[str, dict] = {}     # el nodo de la línea que aún no llegó entera, si ya se lee
        self.alias = Alias()                       # ids escritos con tildes o mayúsculas, y cómo
        self.titulos: dict[str, str] = {}          # id de una tabla, lista o gráfica → el Text de su título encima
        self._empezar_sangria()

    def _empezar_sangria(self) -> None:
        """El árbol que dice la sangría: una línea más adentro cuelga de la última con menos sangría que tiene encima.
        Se suma a las listas `>`: un hijo que nombra la lista de algún nodo va donde dice esa lista."""
        self.base: int | None = None               # la sangría de la primera línea (el bloque puede ir sangrado entero)
        self.pila: list[tuple[int, str | None]] = []   # (sangría, id) de las líneas leídas, válidas o no
        self.implicitos: dict[str, list[str]] = {}  # padre → hijos que dice la sangría, en orden de llegada
        self.al_margen: set[str] = set()           # líneas sin sangría después de root: sólo cuelgan de él con sangría
        self.con_sangria = False                   # alguna línea va más adentro que la primera
        self.hay_root = False                      # ya llegó la línea de root (aunque no valiera)
        self.provisional_padre: str | None = None  # de quién cuelga la línea que aún llega

    def _situar(self, sangria_linea: int, ident: str | None) -> tuple[int, str | None, bool]:
        """La sangría relativa de una línea, el padre que le da la sangría (None si no tiene) y si va al margen
        después de root (entonces cuelga de root, pero sólo si el bloque usa la sangría). No cambia nada."""
        base = sangria_linea if self.base is None else self.base
        relativa = max(0, sangria_linea - base)
        if ident == 'root':
            return relativa, None, False
        pila = list(self.pila)
        while pila and pila[-1][0] >= relativa:
            pila.pop()
        if pila:
            return relativa, pila[-1][1], False
        if relativa == 0 and self.hay_root:
            return relativa, 'root', True
        return relativa, None, False

    def _apilar(self, relativa: int, ident: str | None) -> None:
        while self.pila and self.pila[-1][0] >= relativa:
            self.pila.pop()
        self.pila.append((relativa, ident))
        self.con_sangria = self.con_sangria or relativa > 0
        self.hay_root = self.hay_root or ident == 'root'

    def _colgar(self, padre: str | None, hijo: str, al_margen: bool) -> None:
        """`hijo` pasa a colgar, por la sangría, de `padre`: la última línea de un id decide dónde va."""
        for hijos in self.implicitos.values():
            if hijo in hijos:
                hijos.remove(hijo)
        self.al_margen.discard(hijo)
        if padre is None:
            return
        self.implicitos.setdefault(padre, []).append(hijo)
        if al_margen:
            self.al_margen.add(hijo)
        if padre not in self.nodos:
            self.hijos_rechazados.add(hijo)        # su padre no valió: no sube a una raíz nueva

    def _puede_colgar(self, padre: str, hijo: str) -> None:
        """`ErrorDeLinea` si el nodo `padre` no admite a `hijo` debajo (no tiene hijos, o el catálogo lo rechaza)."""
        nodo = self.nodos.get(padre)
        if nodo is None:
            return
        hijos = [h for h in self._materializar({padre: nodo})[padre].get('children', []) if h != hijo]
        errores = self.catalogo.errores_del_nodo(dict(nodo, children=[*hijos, hijo]))
        if errores:
            raise ErrorDeLinea(f'{hijo} va más adentro que {padre}, pero ' + '; '.join(errores[:2]).rstrip('.')
                               + ': sácalo de su sangría o ponlo dentro de un contenedor.', hijo)

    def _padre_que_admite(self, padre: str, hijo: str) -> tuple[str, str | None]:
        """De quién cuelga `hijo`, que por la sangría va dentro de `padre`, y la nota si cambia. Si `padre` no admite
        hijos (`filters Filters` o una Metric con algo sangrado debajo), el modelo quería ponerlo a su lado: cuelga del
        primer nodo de encima que lo admite, detrás de `padre`. Un contenedor que rechaza ese hijo sigue siendo un
        error, y también si ningún nodo de encima lo admite."""
        try:
            self._puede_colgar(padre, hijo)
            return padre, None
        except ErrorDeLinea:
            ficha = self.tabla.get(self.nodos[padre].get('component', ''))
            if ficha is None or ficha.hijos:
                raise
            idents = [i for _, i in self.pila]
            hasta = len(idents) - 1 - idents[::-1].index(padre) if padre in idents else 0
            for arriba in reversed(idents[:hasta]):
                if arriba is None or arriba not in self.nodos:
                    break
                try:
                    self._puede_colgar(arriba, hijo)
                except ErrorDeLinea:
                    continue
                return arriba, f'{hijo} iba dentro de {padre}, que no admite hijos: va detrás, en {arriba}.'
            raise

    def _titulo_encima(self, leida: Linea, padre: str | None, al_margen: bool) -> dict | None:
        """El Text del título de una tabla, lista o gráfica escrita con texto posicional (`ventas Table "Best
        sellers" …`), para ponerlo encima, en el mismo padre; quita el posicional de `leida`. None si no hace falta o
        no hay dónde ponerlo (sin padre, root, o un padre que la nombra en su lista `>`): entonces `nodo_de` lo
        quita."""
        ficha = self.tabla.get(leida.componente or '')
        texto = leida.posicional
        if ficha is None or ficha.componente not in TITULO_ENCIMA or ficha.posicional is not None or \
                not leida.hay_posicional or not isinstance(texto, str) or not texto.strip() or \
                'Text' not in self.tabla or padre is None or padre == leida.ident or leida.ident == 'root' or \
                any(leida.ident in n.get('children', []) for n in self.nodos.values()):
            return None
        ident = self.titulos.get(leida.ident)
        if ident is None:
            ident, n = f'{leida.ident}_titulo', 2
            while ident in self.nodos or ident in self.alias.formas:
                ident, n = f'{leida.ident}_titulo_{n}', n + 1
        props: dict[str, Any] = {'text': texto, 'style': 'subtitle'}
        if 'si' in leida.props:
            props['si'] = copy.deepcopy(leida.props['si'])     # se ve y se esconde con su tabla
        titulo = {'id': ident, 'component': 'Text', 'props': props}
        try:
            _validar(titulo, self.catalogo, ident)
            if not al_margen:
                self._puede_colgar(padre, ident)
        except ErrorDeLinea:
            return None
        leida.posicional, leida.hay_posicional = None, False
        return titulo

    def _materializar(self, nodos: dict[str, dict], extra: tuple[str, str] | None = None) -> dict[str, dict]:
        """Los nodos con los hijos que dice la sangría añadidos tras los de su lista `>`. Un id que nombra la lista
        de algún nodo no se añade por la sangría; los que van al margen, sólo si el bloque usa la sangría."""
        implicitos = {p: list(h) for p, h in self.implicitos.items()}
        if extra is not None:
            implicitos.setdefault(extra[0], []).append(extra[1])
        if not any(implicitos.values()):
            return nodos
        nombrados = {h for nodo in nodos.values() for h in nodo.get('children', [])}
        salida = {}
        for ident, nodo in nodos.items():
            propios = list(nodo.get('children', []))
            mas = [h for h in implicitos.get(ident, []) if h not in nombrados and h not in propios
                   and (h not in self.al_margen or self.con_sangria)]
            salida[ident] = dict(nodo, children=propios + mas) if mas else nodo
        return salida

    def alimentar(self, trozo: str) -> list[list[dict]]:
        """Las publicaciones que deja este trozo. Una línea entera se valida y se queda; la que todavía llega se lee
        cerrando su texto y sus corchetes y, si ya vale y su id no existe,
        se publica de forma provisional: cuando llegue entera la sustituye, o desaparece si no vale."""
        self.pendiente += trozo
        publicaciones = []
        while '\n' in self.pendiente:
            linea, self.pendiente = self.pendiente.split('\n', 1)
            self.provisional, self.provisional_padre = {}, None
            publicacion = self._linea(linea)
            if publicacion:
                publicaciones.append(publicacion)
        self.provisional = self._leer_pendiente()
        publicacion = self._publicar()
        if publicacion:
            publicaciones.append(publicacion)
        return publicaciones

    def _leer_pendiente(self) -> dict[str, dict]:
        texto = self.pendiente.strip()
        if self.cerrado or not texto:
            return {}
        try:
            leida = leer_linea(cerrar_cola(texto))
            if leida.tipo != 'alta' or leida.ident in self.nodos:
                return {}                          # nunca pisa una línea entera
            nodo = nodo_de(leida, self.catalogo, self.tabla, reparaciones=[])
            _, padre, al_margen = self._situar(sangria(self.pendiente), leida.ident)
            if al_margen and not self.con_sangria:
                padre = None
            if padre is not None:
                padre, _ = self._padre_que_admite(padre, leida.ident)
            self.provisional_padre = padre         # la sangría llega antes que el resto: ya se sabe dónde va
            return {leida.ident: nodo}
        except ErrorDeLinea:
            # A medias de una palabra (`style=capt`) no se lee: se queda la última lectura buena de esta línea, para
            # que la pantalla no retroceda. Se va si la línea entera no vale.
            return {i: n for i, n in self.provisional.items() if re.match(re.escape(i) + r'(\s|$)', texto)}

    def _linea(self, linea: str, solo_nuevos: bool = False) -> list[dict]:
        if not linea.strip():
            return []
        self.n += 1
        leida = None
        sangria_linea = sangria(linea)
        if self.base is None:
            self.base = sangria_linea
        relativa, padre, al_margen = self._situar(sangria_linea, None)
        try:
            leida = leer_linea(self._con_componente(self._con_id(linea, relativa)))
            relativa, padre, al_margen = self._situar(sangria_linea, leida.ident)
            if leida.tipo != 'alta':
                raise ErrorDeLinea('En una pantalla nueva sólo van líneas de nodo (para borrar, la vista tiene que '
                                   'existir).',
                                   leida.ident)
            for nota in self.alias.comprobar(leida):
                if f'{nota}: los ids van en a-z, 0-9 y _.' not in self.reparaciones:
                    self.reparaciones.append(f'{nota}: los ids van en a-z, 0-9 y _.')
            if leida.ident in self.nodos and leida.ident in {i for s, i in self.pila if s < relativa}:
                # Por la sangría va dentro de otro nodo con su mismo id, debajo o más adentro (`nota Form` y, debajo,
                # `nota Input`; o `mensaje Panel` > `formulario Form` > `mensaje Input`): un nodo no puede estar
                # dentro de sí mismo, así que es otro y se numera. Lo demás repetido sigue igual.
                viejo, n = leida.ident, 2
                while f'{viejo}_{n}' in self.nodos:
                    n += 1
                leida.ident = f'{viejo}_{n}'
                self.reparaciones.append(f'{viejo} va dentro de otro {viejo}: el de dentro se llama {leida.ident}.')
            if padre is not None and padre != leida.ident and not al_margen:
                padre, nota = self._padre_que_admite(padre, leida.ident)
                if nota and nota not in self.reparaciones:
                    self.reparaciones.append(nota)
            titulo = self._titulo_encima(leida, padre, al_margen)
            nodo = nodo_de(leida, self.catalogo, self.tabla, reparaciones=self.reparaciones)
            if leida.ident in self.nodos:
                if self.nodos[leida.ident] == nodo:
                    self._apilar(relativa, leida.ident)    # la misma línea otra vez: sólo cuenta su sitio
                    if titulo is not None:
                        self.nodos[titulo['id']] = titulo
                        self._colgar(padre, titulo['id'], al_margen)
                    self._colgar(padre, leida.ident, al_margen)
                    return self._publicar()
                # La última línea de un id gana (también en el reintento, donde el modelo reenvía el bloque).
                if not self.reintentado:
                    self.reparaciones.append(f'{leida.ident} va dos veces: vale la línea {self.n}.')
                del self.nodos[leida.ident]        # vuelve a entrar al final, en el orden de llegada
        except ErrorDeLinea as exc:
            self.diagnosticos.append(Diagnostico(self.n, exc.ident, exc.motivo))
            if self.primero is None:
                self.primero = ''
            if exc.ident == 'root' or re.match(r'root(\s|$)', linea.strip()):
                self.root_rechazado = True
            if leida is not None and leida.tipo == 'alta' and leida.ident not in self.nodos:
                self.hijos_rechazados.update(leida.hijos)
            # Lo que va más adentro que una línea rechazada cuelga de ella (y tampoco se ve), no de su abuelo.
            ident = leida.ident if leida is not None and leida.ident not in self.nodos else None
            self._apilar(relativa, ident)
            if ident is not None and padre is not None and padre != ident:
                self._colgar(padre, ident, al_margen)
            return []
        if titulo is not None:
            self.nodos[titulo['id']] = titulo
            self.titulos[nodo['id']] = titulo['id']
            self._colgar(padre, titulo['id'], al_margen)
            self.reparaciones.append(f"{nodo['id']}: {nodo['component']} no lleva título; "
                                     f"{json.dumps(titulo['props']['text'], ensure_ascii=False)} va encima, "
                                     f"como {titulo['id']}.")
        self.nodos[nodo['id']] = nodo
        if self.primero is None:
            self.primero = nodo['id']
        self._apilar(relativa, nodo['id'])
        self._colgar(padre if padre != nodo['id'] else None, nodo['id'], al_margen)
        return self._publicar()

    def _con_componente(self, linea: str) -> str:
        """Una línea con id y texto pero sin componente delante: `p_turno "En turno"` (un panel con su título, y sus
        hijos debajo) se lee como un Card con ese título; `comida "Comidas" Panel …` lleva el componente detrás del
        texto y se pone delante. Queda anotado. Con algo más detrás del texto que no es un componente, sigue siendo un
        error: no se adivina qué pieza era."""
        texto = linea.strip()
        m = _SIN_COMPONENTE.match(texto)
        if not m:
            return linea
        ident, cita, comp, resto = m.groups()
        if comp in self.tabla and (not resto or resto[0].isspace()):
            nuevo, nota = f'{ident} {comp} {cita}{resto}', f'{ident}: {comp} iba detrás del texto.'
        elif comp is None and not resto.strip() and 'Card' in self.tabla:
            nuevo, nota = f'{ident} Card {cita}', f'{ident}: sin componente; con su texto, se lee como Card.'
        else:
            return linea
        self.reparaciones.append(nota)
        return linea[:len(linea) - len(linea.lstrip())] + nuevo

    def _con_id(self, linea: str, relativa: int) -> str:
        """Una línea con sangría que empieza por un componente del catálogo, sin id (`    Grid columns=3`): la sangría
        ya dice de quién cuelga, así que se le pone uno (`grid_1`, el primero libre) y queda anotado. Sin sangría, o
        con una palabra que no es un componente, la línea sigue siendo un error."""
        texto = linea.strip()
        comp = _COMP.match(texto)
        if relativa <= 0 or not comp or comp.group(0) not in self.tabla or \
                comp.end() < len(texto) and texto[comp.end()] not in ' \t"':
            return linea
        base, k = comp.group(0).lower(), 1
        while f'{base}_{k}' in self.nodos or f'{base}_{k}' in self.alias.formas:
            k += 1
        ident = f'{base}_{k}'
        self.reparaciones.append(f'Una línea {comp.group(0)} sin id: se llama {ident}.')
        return linea[:len(linea) - len(linea.lstrip())] + ident + ' ' + texto

    def _visible(self) -> tuple[list[str], dict[str, list[str]], dict[str, dict]]:
        orden: list[str] = []
        hijos: dict[str, list[str]] = {}
        extra = None
        if self.provisional and self.provisional_padre is not None:
            extra = (self.provisional_padre, next(iter(self.provisional)))
        nodos = self._materializar({**self.provisional, **self.nodos}, extra)

        def recorrer(ident: str, profundidad: int) -> None:
            orden.append(ident)
            hijos[ident] = []
            for hijo in nodos[ident].get('children', []):
                if hijo not in nodos or hijo in hijos or profundidad >= self.catalogo.max_profundidad:
                    break
                hijos[ident].append(hijo)
                recorrer(hijo, profundidad + 1)

        if 'root' in nodos:
            recorrer('root', 0)
        return orden, hijos, nodos

    def _publicar(self) -> list[dict]:
        """Los nodos visibles que cambiaron desde la última publicación (sus hijos o su contenido)."""
        orden, hijos, nodos = self._visible()
        salida = []
        for ident in orden:
            nodo = nodos[ident]
            nodo = dict(nodo, children=list(hijos[ident])) if 'children' in nodo else nodo
            if self.publicado.get(ident) != nodo:
                salida.append(nodo)
                self.publicado[ident] = nodo
        return salida

    def cerrar(self) -> tuple[list[dict], list[Diagnostico]]:
        """El árbol final (hijos que no llegaron, fuera) y los diagnósticos que quedan."""
        self.provisional, self.provisional_padre = {}, None
        if self.pendiente.strip():
            self._linea(self.pendiente)
        self.pendiente = ''
        self.cerrado = True
        return self._final()

    def _final(self) -> tuple[list[dict], list[Diagnostico]]:
        diagnosticos = list(self.diagnosticos)
        nodos = self._materializar(dict(self.nodos))
        if self.catalogo.piezas:
            descartados = set()
            for ident, motivo in piezas.errores_del_arbol(nodos, self.catalogo.consultas):
                diagnosticos.append(Diagnostico(None, ident, motivo))
                descartados.add(ident)
            for ident in descartados:
                nodos.pop(ident, None)
        if 'root' not in nodos:
            intento_de_root = ('root' in self.nodos or self.root_rechazado
                               or any(d.ident == 'root' for d in diagnosticos))
            motivo = 'Falta root.' if intento_de_root else self._reparar_root(nodos)
            if motivo:
                diagnosticos.append(Diagnostico(None, 'root', motivo))
                return [], diagnosticos
        orden: list[str] = []
        salida: dict[str, dict] = {}

        def recorrer(ident: str, profundidad: int) -> None:
            orden.append(ident)
            nodo = nodos[ident]
            presentes = []
            for hijo in nodo.get('children', []):
                if hijo in orden:
                    diagnosticos.append(Diagnostico(None, hijo, f'{hijo} cuelga de más de un sitio.'))
                elif hijo not in nodos:
                    if not any(d.ident == hijo for d in diagnosticos):
                        diagnosticos.append(Diagnostico(None, hijo, f'Falta la línea de {hijo} (hijo de {ident}).'))
                elif profundidad + 1 >= self.catalogo.max_profundidad:
                    diagnosticos.append(Diagnostico(None, hijo, 'Demasiada profundidad.'))
                else:
                    presentes.append(hijo)
                    recorrer(hijo, profundidad + 1)
            salida[ident] = dict(nodo, children=presentes) if 'children' in nodo else nodo

        recorrer('root', 0)
        for ident in nodos:
            if ident not in salida:
                diagnosticos.append(Diagnostico(None, ident, f'{ident} no cuelga de root.'))
        notas = filtros_que_casan(salida) + ([] if self.catalogo.piezas else si_que_vale(salida))
        for nota in notas:
            if nota not in self.reparaciones:
                self.reparaciones.append(nota)
        return [salida[i] for i in orden], diagnosticos

    def _reparar_root(self, nodos: dict[str, dict]) -> str:
        """Un alta sin `root`: si la primera línea es un contenedor que no cuelga de nadie, es la raíz con otro nombre
        («raiz», «fila») y pasa a llamarse `root`; si no, un Stack vertical nuevo envuelve los nodos de primer nivel.
        Devuelve '' si lo hizo, o el diagnóstico si no se puede."""
        viejo = root_renombrado(nodos, self.catalogo, self.primero or '', self.hijos_rechazados)
        if viejo is None:
            return self._envolver_en_root(nodos)
        nodos['root'] = dict(nodos.pop(viejo), id='root')
        aviso = f'Faltaba root: {viejo} va primero, no cuelga de nadie y es un contenedor; pasa a llamarse root.'
        if aviso not in self.reparaciones:
            self.reparaciones.append(aviso)
        return ''

    def _envolver_en_root(self, nodos: dict[str, dict]) -> str:
        """Un alta sin `root` (como en OpenUI Lang, donde la primera sentencia es la raíz): un `root` Stack vertical
        nuevo envuelve los nodos que no son hijos de ningún otro, en el orden en que llegaron. Ningún id cambia, así
        los cambios posteriores siguen valiendo. Devuelve '' si lo hizo, o el diagnóstico si no se puede. Si el
        modelo sí escribió un `root` y se rechazó, no se llama: lo que quería es otra cosa y se le pide."""
        root, motivo = root_que_envuelve(nodos, self.catalogo, self.hijos_rechazados)
        if root is None:
            return motivo
        nodos['root'] = root
        aviso = 'Faltaba root: un Stack vertical envuelve ' + ', '.join(root['children']) + '.'
        if aviso not in self.reparaciones:
            self.reparaciones.append(aviso)
        return ''

    def peticion(self, diagnosticos: list[Diagnostico]) -> str:
        """Lo que se le pide al modelo, una vez: sólo esas líneas o, si el bloque usa la sangría, el bloque entero
        (una línea suelta con sangría no dice de quién cuelga)."""
        if self.con_sangria:
            return ('Reescribe el bloque entero de PACAI UI Lang, con su sangría, corrigiendo esto:\n'
                    + '\n'.join('- ' + d.texto() for d in diagnosticos))
        return ('Rehaz sólo estas líneas de PACAI UI Lang, sin repetir las que ya valen:\n'
                + '\n'.join('- ' + d.texto() for d in diagnosticos))

    def reintentar(self, texto: str) -> tuple[list[dict], list[Diagnostico]]:
        """Las líneas que manda el modelo tras `peticion`, una sola vez. Una línea idéntica a una que ya valía se
        ignora y la de un id que ya existe lo sustituye: el modelo suele reenviar el bloque entero. Con sangría se le
        pidió el bloque entero, así que se lee desde cero."""
        if self.reintentado:
            raise RuntimeError('Sólo se pide una vez.')
        self.reintentado = True
        if self.con_sangria:
            self.nodos, self.reparaciones, self.hijos_rechazados = {}, [], set()
            self.root_rechazado, self.primero, self.n = False, None, 0
        self._empezar_sangria()
        self.alias = Alias()                       # el reintento reenvía el bloque entero
        self.diagnosticos = []
        for linea in texto.splitlines():
            self._linea(linea)
        return self._final()


def sangria(linea: str) -> int:
    """Los espacios al principio de la línea; un tabulador cuenta como dos."""
    blancos = linea[:len(linea) - len(linea.lstrip(' \t'))]
    return len(blancos) + blancos.count('\t')


def lectura_de_cambio(lineas: Iterable[str]) -> str:
    """Cómo leer, según su sangría, un bloque escrito sobre una vista que ya existe:

    - `plano`: como siempre (sin sangría, o una sangría que sólo repite lo que dicen las listas `>`);
    - `pantalla`: empieza por root, lleva sangría y ninguna lista `>` ni baja: es la pantalla entera escrita de nuevo
      (leída como cambio, root se quedaría sin hijos y la pantalla, vacía);
    - `ambiguo`: la sangría mete una línea dentro de un padre cuya línea no la nombra tras `>`. Un cambio no lee la
      sangría y esa línea del padre le quitaría los demás hijos, así que se pide plano."""
    filas = []
    for linea in lineas:
        if not linea.strip():
            continue
        try:
            leida: Linea | None = leer_linea(linea)
        except ErrorDeLinea:
            leida = None
        filas.append((sangria(linea), leida))
    if not filas:
        return 'plano'
    base = filas[0][0]
    relativas = [(max(0, s - base), leida) for s, leida in filas]
    if not any(s for s, _ in relativas):
        return 'plano'
    primera = relativas[0][1]
    if primera is not None and primera.tipo == 'alta' and primera.ident == 'root' \
            and all(x is not None and x.tipo == 'alta' and not x.operador for _, x in relativas):
        return 'pantalla'
    pila: list[tuple[int, Linea | None]] = []
    for s, leida in relativas:
        while pila and pila[-1][0] >= s:
            pila.pop()
        if pila and s:
            padre = pila[-1][1]
            if padre is None or leida is None or leida.ident not in padre.hijos:
                return 'ambiguo'
        pila.append((s, leida))
    return 'plano'


def cerrar_cola(texto: str) -> str:
    """Cierre implícito de una línea a medias, para leerla mientras llega: cierra el texto
    entre comillas que siga abierto y después los corchetes y llaves, del último al primero."""
    pila: list[str] = []
    comillas, i = False, 0
    while i < len(texto):
        c = texto[i]
        if comillas:
            if c == '\\':
                i += 1
            elif c == '"':
                comillas = False
        elif c == '"':
            comillas = True
        elif c in '[{':
            pila.append(']' if c == '[' else '}')
        elif c in ']}' and pila and pila[-1] == c:
            pila.pop()
        i += 1
    if comillas:
        texto += ('\\' if texto.endswith('\\') and not texto.endswith('\\\\') else '') + '"'
    return texto + ''.join(reversed(pila))


def root_renombrado(nodos: dict[str, dict], catalogo: Catalogo, primero: str,
                    excluir: set[str] | frozenset[str] = frozenset()) -> str | None:
    """El id de la raíz con otro nombre en un alta sin `root`, o None. Lo es `primero` (el id de la primera línea, que
    tiene que haber valido) si es un contenedor (Stack, Card, Form o un componente propio con hijos) que no cuelga de
    nadie ni es hijo de una línea rechazada: el prompt dice que la raíz va primero, y Haiku la llama a veces «raiz» o
    «fila». Un nodo que no es contenedor no se renombra: lo envuelve un Stack (`root_que_envuelve`)."""
    if not primero or primero == 'root' or primero not in nodos or primero in excluir:
        return None
    if any(primero in n.get('children', []) for n in nodos.values()):
        return None
    componente = nodos[primero].get('component')
    contenedor = componente in CON_HIJOS or bool((catalogo.propios.get(componente) or {}).get('children'))
    return primero if contenedor else None


def root_que_envuelve(nodos: dict[str, dict], catalogo: Catalogo,
                      excluir: set[str] | frozenset[str] = frozenset()) -> tuple[dict | None, str]:
    """El `root` Stack vertical que envuelve los nodos de primer nivel de `nodos` (los que no son hijos de ningún
    otro), en su orden, y '' — o None y el diagnóstico para el modelo. `excluir`: los hijos de una línea rechazada
    (los campos de un Form que no valió), que no suben a la raíz: se quedan sin colgar, como con un root explícito."""
    hijos = {h for nodo in nodos.values() for h in nodo.get('children', [])}
    primeros = [i for i in nodos if i not in hijos and i not in excluir and i != 'root']
    if not primeros:
        return None, 'Falta root.'
    if len(nodos) >= catalogo.max_nodos:
        return None, (f'Falta root, y no cabe uno nuevo: la pantalla ya tiene {catalogo.max_nodos} nodos (el '
                      'máximo).')
    root = {'id': 'root', 'component': 'Stack', 'props': {'direction': 'vertical'}, 'children': primeros}
    return (None, 'Falta root.') if catalogo.errores_del_nodo(root) else (root, '')


def traducir(texto: str, catalogo: Catalogo) -> tuple[list[dict], list[Diagnostico]]:
    """Un alta completa de una vez: los nodos `pacai.ui/1` y los diagnósticos."""
    flujo = Flujo(catalogo)
    flujo.alimentar(texto if texto.endswith('\n') else texto + '\n')
    return flujo.cerrar()


# -- cambios atómicos ---------------------------------------------------------------------------------------------
@dataclass
class Cambio:
    nodos: dict[str, dict]                       # la pantalla resultante
    actualizados: list[dict]                     # los nodos que van en el `patch`
    borrados: list[str]
    avisos: list[str]


def _padres(nodos: dict[str, dict]) -> dict[str, list[str]]:
    padres: dict[str, list[str]] = {}
    for ident, nodo in nodos.items():
        for hijo in nodo.get('children', []):
            padres.setdefault(hijo, []).append(ident)
    return padres


def _alcanzables(nodos: dict[str, dict]) -> set[str]:
    """Los ids que se dibujan: los que cuelgan de `root`, y `root`."""
    vistos: set[str] = set()
    pila = ['root']
    while pila:
        ident = pila.pop()
        if ident in vistos or ident not in nodos:
            continue
        vistos.add(ident)
        pila.extend(nodos[ident].get('children', []))
    return vistos


def un_solo_padre(antes: dict[str, dict], nodos: dict[str, dict],
                  escritos: Iterable[str]) -> tuple[list[tuple[str, str, str]], list[tuple[str, str]]]:
    """Un cambio no deja un nodo en dos sitios. `antes` y `nodos`: la pantalla antes y después del cambio; `escritos`:
    los ids cuyas líneas trae el bloque. Un nodo que estrena padre deja a los que el bloque no escribe: se ha movido. Si
    además lo nombra otro padre escrito (o el mismo, dos veces), o si un nodo escrito acaba dentro de sí mismo, es un
    fallo: el motor no elige. Un nodo que ya estaba en dos sitios (una pantalla del JSON) y no estrena padre se queda
    como estaba, y los padres que no se dibujan no cuentan. Cambia `nodos` (sustituye los nodos, no los modifica) y
    devuelve lo movido, (hijo, padre viejo, padre nuevo), y los fallos, (id, motivo)."""
    escritos = set(escritos)
    dibujados = _alcanzables(nodos)
    movidos: list[tuple[str, str, str]] = []
    fallos: list[tuple[str, str]] = []
    for hijo, todos in _padres({i: n for i, n in nodos.items() if i in dibujados}).items():
        nuevos = [p for p in todos if p in escritos]
        if all(nuevos.count(p) <= antes.get(p, {}).get('children', []).count(hijo) for p in nuevos):
            continue                               # ninguno lo estrena
        if len(nuevos) > 1:
            fallos.append((hijo, f'{hijo} cuelga de más de un sitio ({", ".join(dict.fromkeys(nuevos))}): déjalo en '
                                 'uno solo.'))
        else:
            for viejo in dict.fromkeys(p for p in todos if p not in escritos):
                nodos[viejo] = dict(nodos[viejo], children=[h for h in nodos[viejo]['children'] if h != hijo])
                movidos.append((hijo, viejo, nuevos[0]))
    if not fallos:
        for ident in sorted(escritos & dibujados):
            vistos: set[str] = set()
            pila = list(nodos[ident].get('children', []))
            while pila and ident not in vistos:
                otro = pila.pop()
                if otro not in vistos and otro in nodos:
                    vistos.add(otro)
                    pila.extend(nodos[otro].get('children', []))
            if ident in vistos:
                fallos.append((ident, f'{ident} queda dentro de sí mismo: un nodo no puede colgar de uno de los que '
                                      'lleva dentro.'))
                break                              # los demás del mismo círculo dirían lo mismo
    return movidos, fallos


def aplicar_cambio(nodos: dict[str, dict], texto: str, catalogo: Catalogo,
                   tabla: dict[str, Ficha] | None = None) -> tuple[Cambio | None, list[Diagnostico]]:
    """Un bloque de cambios. Una línea con sólo un id (una baja a la que el modelo le quitó el guion) se tolera sólo si
    da igual leerla como nada o como `-id`: las dos lecturas tienen que dar la misma pantalla. Si no, o si hay más de
    una, o si ese id no estaba en la pantalla, el bloque se rechaza como siempre. El motor no adivina qué quería."""
    lineas = texto.splitlines()
    sueltos = [i for i, x in enumerate(lineas) if _ID.fullmatch(x.strip())]
    if len(sueltos) == 1 and lineas[sueltos[0]].strip() in nodos:
        i = sueltos[0]
        ident = lineas[i].strip()
        sin = _aplicar_cambio('\n'.join(lineas[:i] + lineas[i + 1:]), nodos, catalogo, tabla)
        como_baja = _aplicar_cambio('\n'.join(lineas[:i] + ['-' + ident] + lineas[i + 1:]), nodos, catalogo, tabla)
        if sin[0] is not None and como_baja[0] is not None and sin[0].nodos == como_baja[0].nodos:
            sin[0].avisos.insert(0, f'{ident}: una línea con sólo el id; da lo mismo ignorarla que borrarlo, y se '
                                    'ignora.')
            return sin
    return _aplicar_cambio(texto, nodos, catalogo, tabla)


def _aplicar_cambio(texto: str, nodos: dict[str, dict], catalogo: Catalogo,
                    tabla: dict[str, Ficha] | None = None) -> tuple[Cambio | None, list[Diagnostico]]:
    """Un bloque de cambios contra la pantalla `nodos` (versión 3, sin operadores). Entero o nada: con un solo
    diagnóstico, None y la pantalla se queda como estaba. La revisión la compara quien llama (`Vistas`).

    - Cada línea es el nodo entero: un id nuevo es un alta y uno que ya existe se sustituye (con su herencia).
    - `-id` borra el nodo y lo quita de los hijos de sus padres; lo que sólo colgaba de él también se va.
    - Un hijo que el padre reescrito deja fuera de su lista deja de dibujarse y se borra.
    - **La última línea de un id gana**: dos líneas distintas del mismo id se
      quedan con la segunda, y una baja y una línea del mismo id, con la que va después (borrar y reescribir un nodo
      lo reescribe; escribirlo y borrarlo lo borra). Cada vez queda anotado en `Cambio.avisos`.
    - Borrar un id que no está en la pantalla no hace nada: va a los avisos.
    - Si la línea nueva de un padre ya quita algún hijo, su lista es la final: borrar con `-id` uno de los que deja es
      una contradicción y rechaza el bloque (hacer caso a la baja podía vaciar la pantalla). Si no quita ninguno, `-id`
      es la forma de borrarlo y vale.
    - Cada nodo cuelga de un solo sitio (`un_solo_padre`): nombrarlo en un padre nuevo lo mueve, y nombrarlo en dos o
      meterlo dentro de sí mismo rechaza el bloque."""
    tabla = tabla if tabla is not None else fichas(catalogo)
    diagnosticos: list[Diagnostico] = []
    avisos: list[str] = []
    ultimo: dict[str, tuple[int, dict | None]] = {}     # id → (línea, nodo; None si la última fue una baja)
    alias = Alias(nodos)
    for n, texto_linea in enumerate((x for x in texto.splitlines() if x.strip()), 1):
        try:
            linea = leer_linea(texto_linea)
            for nota in alias.comprobar(linea):
                if f'{nota}: los ids van en a-z, 0-9 y _.' not in avisos:
                    avisos.append(f'{nota}: los ids van en a-z, 0-9 y _.')
            if linea.tipo == 'cambio':
                raise ErrorDeLinea('Un cambio es la línea entera del nodo («id Comp …», con todos sus hijos tras >), '
                                   'sin ~ ni +>.', linea.ident)
            nodo = None if linea.tipo == 'baja' else nodo_de(linea, catalogo, tabla, avisos=avisos)
        except ErrorDeLinea as exc:
            diagnosticos.append(Diagnostico(n, exc.ident, exc.motivo))
            continue
        if linea.ident in ultimo and ultimo[linea.ident][1] != nodo:
            antes = ultimo[linea.ident][1]
            avisos.append(f'{linea.ident}: ' + ('se borra y se vuelve a escribir; vale la línea {n}.' if antes is None
                                                 else 'se escribe y se borra; vale la baja de la línea {n}.'
                                                 if nodo is None else 'va dos veces; vale la línea {n}.')
                          .format(n=n))
        ultimo.pop(linea.ident, None)
        ultimo[linea.ident] = (n, nodo)
    escritos = {i: nodo for i, (_, nodo) in ultimo.items() if nodo is not None}
    bajas = [(n, i) for i, (n, nodo) in ultimo.items() if nodo is None]
    nuevos = copy.deepcopy(nodos)
    tocados: set[str] = set()
    borrados: list[str] = []
    for ident, nodo in escritos.items():
        if nodos.get(ident) != nodo:
            nuevos[ident] = copy.deepcopy(nodo)
            tocados.add(ident)
    colgados = {h for nodo in escritos.values() for h in nodo.get('children', [])}
    # Padres cuya línea nueva deja fuera un hijo que no se ha movido a otro nodo escrito en el bloque.
    finales = [p for p, nodo in escritos.items() if set(nodos.get(p, {}).get('children', [])) - colgados]
    for n, ident in bajas:
        if ident == 'root':
            diagnosticos.append(Diagnostico(n, 'root', 'root no se borra.'))
        elif ident not in nodos:
            # Borrar lo que no existe no hace nada (queda en los avisos).
            if ident not in escritos:
                avisos.append(f'{ident}: no está en la pantalla; la baja de la línea {n} no hace nada.')
        elif padre := next((p for p in finales if ident in escritos[p].get('children', [])), None):
            diagnosticos.append(Diagnostico(n, ident, f'{ident} se borra con -{ident}, pero {padre} lo deja en sus '
                                            f'hijos: si se queda, quita -{ident}; si se borra, quítalo de {padre}.'))
        else:
            nuevos.pop(ident, None)
            borrados.append(ident)
            for padre, nodo in nuevos.items():
                if ident in nodo.get('children', []):
                    nodo['children'] = [h for h in nodo['children'] if h != ident]
                    tocados.add(padre)
    movidos, fallos = un_solo_padre(nodos, nuevos, escritos)
    diagnosticos += [Diagnostico(None, ident, motivo) for ident, motivo in fallos]
    for hijo, viejo, padre in movidos:
        tocados.add(viejo)
        avisos.append(f'{hijo} pasa de {viejo} a {padre}: un nodo cuelga de un solo sitio.')
    for ident in sorted(tocados):
        for hijo in nuevos.get(ident, {}).get('children', []):
            if hijo not in nuevos:
                diagnosticos.append(Diagnostico(None, ident, f'{hijo} no existe (hijo de {ident}).'))
    alcanzables = _alcanzables(nuevos)
    for ident in list(nuevos):
        if ident in alcanzables:
            continue
        if ident in escritos and ident not in nodos:
            diagnosticos.append(Diagnostico(None, ident, f'{ident} no cuelga de ningún nodo: ponlo en los hijos de '
                                            'su padre (reescribe la línea del padre).'))
        else:
            del nuevos[ident]                      # dejó de colgar de la pantalla
            borrados.append(ident)
    if catalogo.piezas:
        for ident, motivo in piezas.errores_del_arbol(nuevos, catalogo.consultas):
            if ident in tocados:
                diagnosticos.append(Diagnostico(None, ident, motivo))
    if len(nuevos) > catalogo.max_nodos:
        diagnosticos.append(Diagnostico(None, None, f'La pantalla pasaría de {catalogo.max_nodos} nodos.'))
    if diagnosticos:
        return None, diagnosticos
    actualizados = [nuevos[i] for i in nuevos if i in tocados and i not in borrados]
    return Cambio(nuevos, actualizados, [i for i in borrados if i in nodos], avisos), []


def _alcanzable(nodos: dict[str, dict], objetivo: str) -> bool:
    pila, vistos = ['root'], set()
    while pila:
        ident = pila.pop()
        if ident == objetivo:
            return True
        if ident in vistos or ident not in nodos:
            continue
        vistos.add(ident)
        pila.extend(nodos[ident].get('children', []))
    return False


# -- de pantalla a texto ------------------------------------------------------------------------------------------
def _escribir(valor: Any) -> str:
    if isinstance(valor, dict) and set(valor) == {'$'} and isinstance(valor['$'], str):
        return '$' + valor['$']
    if isinstance(valor, str) and re.fullmatch(r'[A-Za-z_][A-Za-z0-9_-]*', valor) \
            and valor not in ('true', 'false', 'null'):
        return valor
    return json.dumps(valor, ensure_ascii=False, separators=(',', ':'))


def a_lang(nodos: list[dict], catalogo: Catalogo | None, tabla: dict[str, Ficha] | None = None) -> str:
    """Los nodos escritos en PACAI UI Lang (en el orden dado), quitando lo que el motor hereda. Para medir y para
    las pruebas de ida y vuelta: `traducir(a_lang(n)) == n`."""
    tabla = tabla if tabla is not None else fichas(catalogo)
    lineas = []
    for nodo in nodos:
        ficha = tabla[nodo['component']]
        props = dict(nodo.get('props') or {})
        for prop, clave in ficha.hereda.items():
            if props.get(prop) == {'$': clave}:
                del props[prop]
        partes = [nodo['id'], nodo['component']]
        if ficha.posicional and isinstance(props.get(ficha.posicional), str):
            partes.append(json.dumps(props.pop(ficha.posicional), ensure_ascii=False))
        partes += [k + '=' + _escribir(v) for k, v in props.items()]
        partes += ['@' + k + '=' + json.dumps(v, ensure_ascii=False, separators=(',', ':'))
                   for k, v in (nodo.get('events') or {}).items()]
        if nodo.get('children'):
            partes.append('> ' + ','.join(nodo['children']))
        lineas.append(' '.join(partes))
    return '\n'.join(lineas)


def resumen(nodos: dict[str, dict], tabla: dict[str, Ficha]) -> str:
    """Lo que el modelo necesita para escribir un cambio: la línea entera de cada nodo, en PACAI UI Lang (sin lo que
    el motor hereda). En la versión 3 no lleva revisión: la pone el motor."""
    return a_lang(list(nodos.values()), None, tabla)


# -- prompt --------------------------------------------------------------------------------------------------------
def prompt(catalogo: Catalogo, tabla: dict[str, Ficha] | None = None, ancho: int = 150) -> str:
    """Las instrucciones del formato, generadas del catálogo: como mucho `MAX_LINEAS_PROMPT` líneas."""
    tabla = tabla if tabla is not None else fichas(catalogo)
    cabeza = [
        f'Pantalla: bloque ```{VALLA_LANG} view=nombre con una línea por nodo, id Comp ["pos"] clave=valor … '
        '> hijo,hijo. La raíz se llama root y va primero; el resto en DFS.',
        'Valores: "texto", números, true/false, enums sin comillas, $clave lee el estado; objetos y listas en JSON '
        'compacto; @evento={"send":"x","with":["k"]}.',
        'IDs literales [a-z][a-z0-9_]*, cada uno una vez; nada de prosa ni comentarios dentro del bloque.',
    ]
    herencia: dict[tuple[str, str], list[str]] = {}
    for ficha in tabla.values():
        for prop, clave in ficha.hereda.items():
            herencia.setdefault((prop, clave), []).append(ficha.componente)
    if herencia:
        props = sorted({p for p, _ in herencia})
        cabeza.append('Omite ' + ' y '.join(props) + ': el motor pone ' + ', '.join(
            f'{p}=${c}' for p, c in sorted(herencia)) + ' en ' + ', '.join(
            sorted({c for v in herencia.values() for c in v})) + '.')
    cola = [
        f'Cambio de una pantalla que ya existe: el mismo bloque ```{VALLA_LANG} view=nombre (sin rev: la pone el '
        'motor). Escribe entera la línea de cada nodo que cambia y las de los nuevos. Cada id nuevo va en el > de su '
        'padre, en la posición pedida: reescribe la línea del padre con sus demás hijos, salvo los que se borran.',
        'Para borrar un nodo escribe su id con un guion delante, sola en su línea: -c_bajaron. Un hijo que dejas '
        'fuera de la lista de su padre también se va.',
        'Ejemplo: panel Card "Nuevo título" > nota,extra  /  extra Text "Hecho" style=caption  /  -vieja. Si se te '
        'piden líneas, devuelve sólo esas.',
    ]
    # Los componentes se agrupan en líneas de `ancho` caracteres; si no caben en el máximo, las líneas se alargan.
    hueco = MAX_LINEAS_PROMPT - len(cabeza) - len(cola)
    while True:
        componentes = _firmas(tabla, ' > hijos', ancho)
        if len(componentes) <= hueco:
            return '\n'.join(cabeza + componentes + cola)
        ancho += 50


def _firmas(tabla: dict[str, Ficha], hijos: str, ancho: int) -> list[str]:
    """La firma de cada componente (`Comp "pos" props @evento={…}` y `hijos` si los admite), agrupadas en líneas de
    `ancho` caracteres."""
    lineas: list[str] = []
    for ficha in tabla.values():
        texto = ficha.componente + (f' "{ficha.posicional}"' if ficha.posicional else '') + (
            ' ' + ficha.resumen if ficha.resumen else '') + ''.join(
            ' @' + e + '={…}' for e in ficha.eventos) + (hijos if ficha.hijos else '')
        if lineas and len(lineas[-1]) + 2 + len(texto) <= ancho:
            lineas[-1] += '; ' + texto
        else:
            lineas.append(texto)
    return lineas


# El prompt con sangría. Medido en local con 30 pantallas pedidas en español, dos veces por modelo, válidas a la
# primera: GPT-5.6 Luna y GPT-6 Luna, 115 de 120 frente a 102 con el anterior; Claude Haiku 5.5, 55 de 60 frente a 44
# (con el ejemplo de la regla aún sin id). Todas con los textos en español. Va en inglés: con las instrucciones en
# español, unas 3 de cada 4 pantallas pedidas en inglés salían en español. La regla de idioma va primero y con un
# ejemplo que lleva id: al final, Haiku escribía una de cada tres pantallas en inglés, y sin id los Luna copiaban líneas
# sin id.
# Los dos idiomas, el español primero y cada uno con su contraste. Con el ejemplo sólo en español, los Luna respondían
# en español a mensajes en inglés; con el inglés primero, Haiku volvía a responder en inglés a los mensajes en español.
IDIOMA = ('Language: every text people see on the screen (titles, labels, values, notes, options) goes in the language '
          "of the user's message, even though these instructions are in English. If the user writes in Spanish, the "
          'screen is in Spanish: proxima Card "Próxima donación", not proxima Card "Next donation". If the user writes '
          'in English, it is in English: proxima Card "Next donation", not proxima Card "Próxima donación". Ids, view, '
          'action names and keys stay in ASCII.')
# Va como mensaje aparte justo después del del usuario (`TransportePacai.linea_de_idioma`): sólo con la regla, Haiku
# seguía respondiendo en inglés a una de cada seis pantallas pedidas en español.
LINEA_IDIOMA = '(Write the texts of the screen in the language of the message above.)'


def prompt_sangria(catalogo: Catalogo, tabla: dict[str, Ficha] | None = None, ancho: int = 150) -> str:
    """Las instrucciones para crear una pantalla con sangría, generadas del catálogo. Cambiarla no se enseña aquí: va en
    el mensaje, con la pantalla (`pantalla_para_el_modelo`)."""
    tabla = tabla if tabla is not None else fichas(catalogo)
    lineas = [
        IDIOMA,
        f'New screen: a ```{VALLA_LANG} view=name block with one line per node, id Comp ["pos"] key=value …. The root '
        'is called root and goes first: it is the only line without indentation. Each child goes below its parent, two '
        'spaces further in; the children of root take two. Do not write lists of children.',
        'Values: "text", numbers, true/false, enums without quotes, $key reads the state; objects and lists in compact '
        'JSON; @event={"send":"x","with":["k"]}.',
        'IDs are literal [a-z][a-z0-9_]*, each one once; no prose or comments inside the block.',
        'Tree: a line further in is a child of the closest less indented line above it, and only the components marked '
        '(takes children) accept them. Everything goes inside root, including the fields of a Form. The id of a field '
        'does not repeat the id of a section or of another field: f_email Input "Email" name=email.',
    ]
    herencia: dict[tuple[str, str], list[str]] = {}
    for ficha in tabla.values():
        for prop, clave in ficha.hereda.items():
            herencia.setdefault((prop, clave), []).append(ficha.componente)
    if herencia:
        props = sorted({p for p, _ in herencia})
        lineas.append('Omit ' + ' and '.join(props) + ': the engine sets ' + ', '.join(
            f'{p}=${c}' for p, c in sorted(herencia)) + ' in ' + ', '.join(
            sorted({c for v in herencia.values() for c in v})) + '.')
    return '\n'.join(lineas + _firmas(tabla, ' (takes children)', ancho))


def a_lang_sangria(nodos: list[dict], catalogo: Catalogo | None, tabla: dict[str, Ficha] | None = None) -> str:
    """Los nodos escritos con sangría desde `root`, sin listas de hijos. Sin `root`, un Stack vertical los envuelve
    (los que no cuelgan de nadie, en su orden): así son los ejemplos del prompt. `Flujo` lo lee como los mismos
    nodos."""
    tabla = tabla if tabla is not None else fichas(catalogo)
    por_id = {n['id']: n for n in nodos}
    if 'root' in por_id:
        raiz = por_id['root']
    else:
        con_padre = {h for n in nodos for h in n.get('children') or []}
        raiz = {'id': 'root', 'component': 'Stack', 'props': {'direction': 'vertical', 'gap': 'medium'},
                'children': [n['id'] for n in nodos if n['id'] not in con_padre]}
    salida: list[str] = []

    def poner(nodo: dict, nivel: int) -> None:
        salida.append('  ' * nivel + a_lang([{k: v for k, v in nodo.items() if k != 'children'}], None, tabla))
        for hijo in nodo.get('children') or []:
            if hijo in por_id:
                poner(por_id[hijo], nivel + 1)
    poner(raiz, 0)
    return '\n'.join(salida)


def cabecera_de_pantalla(nombre: str, rev: int | None) -> str:
    """La primera línea de la pantalla que va en el mensaje: el motor la busca en el historial para no repetirla."""
    return f'Current screen (view={nombre}, rev {rev}), what you sent:'


def pantalla_para_el_modelo(nombre: str, rev: int | None, lineas: str) -> str:
    """Lo que lee el modelo antes del mensaje del usuario cuando la pantalla cambió desde la última vez que la vio: la
    pantalla entera, plana (con `> hijos`), y cómo se cambia. Medido en local frente a dejar las reglas en el prompt:
    237 cambios exactos a la primera de 240 frente a 214."""
    return (cabecera_de_pantalla(nombre, rev) + '\n' + lineas + '\n\n'
            f'How to write a change to it: the same ```{VALLA_LANG} view={nombre} block. In a change the lines are '
            'flat, with no indentation, and the children go after > as in the screen above: id Comp … > child,child\n'
            '- Write only the lines of the nodes that change and of the new ones, each one whole. Everything you do '
            'not write stays as it is.\n'
            '- To add, remove, move or reorder children, write the whole line of their parent with its complete list '
            'of children in the final order. A child you leave out of that list is deleted with everything under it, '
            'unless another list in the block has it.\n'
            '- A new node needs its own line and its id in the list of its parent.\n'
            'Example: panel Card "New title" > note,extra  /  extra Text "Done" style=caption\n'
            'Use it only if the next message asks to change this screen.')


def prompt_piezas(catalogo: Catalogo) -> str:
    """Las líneas de las piezas declarativas (sólo si el cliente las declara): 6 como mucho."""
    if not catalogo.piezas:
        return ''
    consultas = '; '.join(f'{t} da ' + '/'.join(sorted((c.get('out') or {}))) for t, c in catalogo.consultas.items())
    return '\n'.join([
        'Piezas: name crea estado y $name lo lee; Data publica slots tipados que sólo se leen en su subárbol.',
        'Calc preset=margen name=m compra=$c venta=$v cantidad=$n publica m.pct (fracción), m.u y m.total (dinero) '
        'y m.perdida.',
        'Text "Margen:" value=$m.pct escribe la etiqueta y el slot con su formato; rojo=$m.perdida lo pinta en rojo; '
        'nulo es «—».',
        'Alterna con si={"$":"vista","es":"valor"}: valor repite una option; Select sin required empieza en la '
        'primera.',
        'Valida con required, kind, min, max y step (fecha min=$q.hoy); Form bloquea su @submit hasta que todo '
        'vale.',
        'Data name=q query={"tipo":…} > hijos espera sus argumentos y gana la última respuesta' + (
            ': ' + consultas + '.' if consultas else '.'),
    ])
