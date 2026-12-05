# Perfil `ui` de PACAI (borrador 1)

> Estado: **borrador**, con las preguntas del primer borrador resueltas (sección 9). El motor de AlfalfaCode
> ya lo habla, y la app de Mac, la extensión de VS Code y una demo web dibujan las pantallas (sección 8).
> Esquema: [`pacai-ui-1.schema.json`](../../alfalfa/pacai/pacai-ui-1.schema.json). Ejemplo completo:
> [`ejemplos/ui-tickets.jsonl`](ejemplos/ui-tickets.jsonl).

El perfil `ui` deja que el agente dibuje pantallas dentro del chat mientras conversa: tarjetas, tablas,
formularios, botones, gráficos. El cliente las va mostrando a medida que llegan, y lo que el usuario hace en
ellas (pulsar un botón, enviar un formulario) vuelve al agente como un mensaje más de la conversación.

Funciona con PACAI 0.3 tal como está: no añade tipos de mensaje. Usa tres piezas que el núcleo ya tiene:

| Pieza del núcleo | Para qué la usa `ui` |
| --- | --- |
| `hello.payload.render` | El cliente declara qué sabe dibujar (su catálogo de componentes). |
| bloque `structured` en `message_start`, `message_delta` y `message_end` | El agente manda las pantallas, por partes. |
| bloque `structured` en `input` | El cliente devuelve las acciones del usuario. |

**AlfalfaUI** es el nombre del kit de AlfalfaCode que implementa este perfil: los renderizadores de la app
de Mac (SwiftUI) y de la extensión de VS Code (web), y el traductor del motor. El formato es de PACAI y vale
para cualquier agente.

## 1. Ideas de partida

- **El cliente manda en lo que se dibuja.** El agente solo puede usar los componentes que el cliente declaró.
  Nada de HTML, scripts ni estilos libres.
- **Se dibuja mientras llega.** Una pantalla es una lista plana de nodos. Cada nodo llega solo y se muestra en
  cuanto llega; los hijos pueden llegar después que el padre.
- **Cambiar es mandar lo que cambia.** Un nodo con un `id` que ya existe reemplaza al anterior. En el turno
  siguiente el agente manda solo los nodos nuevos o distintos.
- **Una pantalla siempre puede reconstruirse.** Al cerrar el mensaje, el agente manda la pantalla completa.
  Un cliente que reanuda o llega tarde no tiene que reconstruir la historia.
- **Todo se valida con JSON Schema.** Lo que ya usa PACAI. No hay un lenguaje propio que analizar.

## 2. Negociación

El cliente pide el perfil en `profiles` y describe lo que sabe dibujar en `render.ui`:

```json
{"type": "hello", "sender": "client", "payload": {
  "versions": ["0.3"], "profiles": ["work", "ui"], "extensions": ["alfalfa"],
  "render": {"ui": {
    "version": "1",
    "catalog": "base",
    "components": {
      "Ticket": {"description": "Un ticket con su estado", "props": {"type": "object",
        "properties": {"title": {"type": "string"}, "status": {"enum": ["open", "closed"]}},
        "required": ["title"]}, "children": false, "events": ["press"]}
    },
    "actions": ["send", "set", "open_url"],
    "limits": {"max_nodes": 300, "max_depth": 12}
  }}
}}
```

| Campo | Significado |
| --- | --- |
| `version` | Versión del perfil. Este borrador es la `"1"`. |
| `catalog` | `"base"` (los 12 componentes de la sección 4) o `"none"` (solo los de `components`). Por defecto, `"base"`. |
| `components` | Componentes propios del cliente. Cada uno: `description` (para el modelo), `props` (JSON Schema), `children` (si admite hijos), `events` y, opcional, `example`: de 1 a 4 nodos `pacai.ui/1` que enseñan al modelo a usarlo (enlaces `{"$": …}`, la forma de su `query`…). Un nombre propio no puede pisar uno del catálogo base. |
| `actions` | Acciones que el cliente sabe ejecutar. Por defecto, las tres. |
| `limits` | Nodos por pantalla y profundidad máxima. Por defecto, 300 y 12. |

Si el agente admite el perfil, lo incluye en los `profiles` de `session_started`. Si el cliente pide `ui`
sin `render.ui`, vale el catálogo base con todas las acciones y los límites por defecto. Un agente que no
negoció `ui` no manda pantallas; un cliente que recibe un bloque `pacai.ui/1` sin haberlo negociado lo ignora.

## 3. Pantallas: lo que manda el agente

Una **vista** es una pantalla con nombre (`view`). Vive toda la sesión: el agente puede actualizarla en
mensajes posteriores. Dónde se muestra lo sugiere el agente con `placement` (`inline`: en el mensaje donde
apareció por primera vez; `latest`: en el último mensaje que la tocó). Sin esa pista, decide el cliente.

El agente la manda en bloques `structured` con `schema: "pacai.ui/1"`, dentro de los mensajes de siempre:

```json
{"type": "message_delta", "payload": {"message_id": "m_00000011", "blocks": [
  {"type": "structured", "schema": "pacai.ui/1", "data": {
    "view": "tickets", "op": "patch", "rev": 1,
    "nodes": [
      {"id": "root", "component": "Stack", "children": ["titulo", "tabla", "nuevo"]},
      {"id": "titulo", "component": "Text", "props": {"text": "3 tickets abiertos", "style": "title"}}
    ]
  }}
]}}
```

| Campo | Significado |
| --- | --- |
| `view` | Nombre de la vista, único en la sesión. `[a-z][a-z0-9_]*`. |
| `op` | `patch`: mezcla los nodos con los que ya hay. `replace`: la vista completa; lo que no venga se borra. |
| `rev` | Revisión de la vista. Sube en cada bloque que la toca. El cliente descarta un bloque con `rev` menor o igual que el que ya tiene. |
| `nodes` | Nodos nuevos o que cambian. |
| `remove` | Ids de nodos que se borran (solo en `patch`). |
| `state` | Valores iniciales o nuevos del estado de la vista (sección 5). En `patch` se mezclan por clave. |
| `alt` | Resumen en texto de la vista, para accesibilidad, registros y clientes que no dibujan. Obligatorio en `replace`. |
| `placement` | Opcional. `inline` o `latest` (ver arriba). Vale la última pista recibida para esa vista. |

### Nodos

```json
{"id": "enviar", "component": "Button", "props": {"label": "Crear", "variant": "primary"},
 "events": {"press": {"send": "crear_ticket", "with": ["title", "priority"]}}}
```

| Campo | Significado |
| --- | --- |
| `id` | Único dentro de la vista. La raíz se llama `root`. |
| `component` | Componente: uno del catálogo negociado. |
| `props` | Propiedades, según el esquema del componente. Un valor `{"$": "nombre"}` se lee del estado de la vista. |
| `children` | Ids de los hijos, en orden. Solo en componentes que admiten hijos. |
| `events` | Qué hacer en cada evento del componente (sección 5). |

Reglas para dibujar mientras llega:

1. El cliente dibuja desde `root`. Un hijo que todavía no llegó no ocupa sitio (o muestra un hueco de
   carga); cuando llega, aparece en su lugar.
2. Un nodo con un `id` conocido reemplaza al anterior **entero** (no se mezclan sus `props`).
3. Un nodo que nadie referencia no se dibuja. Un ciclo en `children` se corta en el primer nodo repetido.
4. Al terminar el mensaje (`message_end`), el agente manda un `replace` de cada vista que el mensaje tocó.
   Es la foto de referencia: si difiere de lo que el cliente fue montando, gana la foto.

### Validación

- **El agente valida antes de mandar.** Un nodo con un componente fuera del catálogo, propiedades que no
  cumplen su esquema o más nodos que `max_nodes` no sale. AlfalfaCode se lo dice al modelo para que lo corrija.
- **El cliente es tolerante.** Si aun así le llega un nodo que no entiende, no lo dibuja y sigue. Nunca
  rompe la sesión por una pantalla.

## 4. Catálogo base

Doce componentes que cualquier cliente con `catalog: "base"` sabe dibujar. El esquema exacto de sus
propiedades está en `pacai-ui-1.schema.json` (`$defs/base_props`).

| Componente | Propiedades principales | Hijos | Eventos |
| --- | --- | --- | --- |
| `Stack` | `direction` (`vertical`/`horizontal`/`grid`: tarjetas en columnas según el ancho), `gap` (`none`/`small`/`medium`/`large`) | sí | — |
| `Card` | `title`, `subtitle`, `image` (`https:` o `data:image/…`), `meta` (línea pequeña: «19 nov · Salud»), `tags` (etiquetas), `detail` (texto largo que el usuario despliega con «Ver más», sin llamar al agente) | sí | `press` |
| `Text` | `text` (texto plano, sin markdown), `style` (`body`/`title`/`subtitle`/`caption`/`muted`) | no | — |
| `Table` | `columns` (`[{key, label}]`), `rows` (lista de objetos), `filter` (`{"$": clave, "key": columna}`: sólo las filas cuya columna vale lo que guarda esa clave), `search` (`{"$": clave}`: sólo las filas que contienen ese texto) | no | `row_press` |
| `List` | `items` (`[{id, title, subtitle?}]`), `search` (`{"$": clave}`: sólo los que contienen ese texto en `title` o `subtitle`) | no | `item_press` |
| `Button` | `label`, `variant` (`primary`/`secondary`/`danger`), `disabled` | no | `press` |
| `Form` | `submit_label` | sí | `submit` |
| `Input` | `name`, `label`, `kind` (`text`/`number`/`multiline`/`email`/`date`), `placeholder`, `required` | no | `change` |
| `Select` | `name`, `label`, `options` (`[{value, label}]`), `multiple`, `required` (empieza sin opción elegida y el `Form` no se envía hasta elegir una) | no | `change` |

Cualquier componente admite además `si` (`{"$": clave, "es": valor}`): se ve, con sus hijos, sólo mientras el `Select` de esa clave guarda ese valor (§10.20).
| `Chart` | `kind` (`bar`/`line`/`pie`), `labels`, `series` (`[{name, values}]`) | no | — |
| `Image` | `src` (`https:` o `data:image/…`), `alt` (obligatorio) | no | — |
| `Code` | `code`, `language` | no | — |

El aspecto (colores, tipografía, márgenes) es del cliente: la app de Mac dibuja con SwiftUI y VS Code con su
tema. El agente describe **qué** hay, no **cómo** se ve.

## 5. Estado y acciones

### Estado de la vista

Cada vista tiene un estado: un objeto plano de valores. Los campos de un formulario (`Input`, `Select`) leen
y escriben en él la clave de su `name`. Cualquier propiedad puede leerlo con `{"$": "clave"}`. El agente da
valores iniciales con `state`; el usuario los cambia al escribir. El estado vive en el cliente: el agente solo
lo ve cuando una acción `send` se lo manda. (La ruta `/client/ui/` de `shared_state` queda reservada para una
versión futura; un cliente de la versión 1 no escribe en ella.)

### Acciones

En `events`, cada evento lleva una acción o una lista de acciones, que se ejecutan en orden:

| Acción | Forma | Qué hace |
| --- | --- | --- |
| `send` | `{"send": "nombre", "with": ["clave", …]}` | Devuelve la acción al agente con los valores pedidos del estado. Sin `with`, manda todo el estado. |
| `set` | `{"set": {"clave": valor}}` | Cambia el estado de la vista. No llama al agente. |
| `open_url` | `{"open_url": "https://…"}` | Abre un enlace. Solo `https:`. El cliente puede pedir confirmación. |

Como mucho un `send` por evento. Las acciones solo se disparan por un gesto del usuario: el cliente nunca
manda un `send` por su cuenta. El evento `change` solo admite `set`: llamar al modelo en cada tecla gastaría un
turno por pulsación. No hay acción que ejecute una herramienta sin pasar por el modelo.

### Lo que manda el cliente

Un `send` se convierte en un `input` con un bloque `structured` de `schema: "pacai.ui.action/1"` y, delante,
un bloque `text` con un resumen legible:

```json
{"type": "input", "sender": "client", "payload": {"blocks": [
  {"type": "text", "text": "Crear ticket: «Error al iniciar sesión», prioridad alta"},
  {"type": "structured", "schema": "pacai.ui.action/1", "data": {
    "view": "tickets", "rev": 3, "node": "enviar", "event": "press", "name": "crear_ticket",
    "values": {"title": "Error al iniciar sesión", "priority": "high"}
  }}
]}}
```

- Sin una ejecución en marcha, el `input` abre una nueva (`new_run`, el modo por defecto). Con una en
  marcha, va como `steer` con su `run_id`.
- `item` dice sobre qué elemento fue el evento: en `row_press`, la fila pulsada (el objeto de `rows`); en
  `item_press`, el `id` del elemento de la lista. Los demás eventos no lo llevan.
- `rev` es la revisión de la vista que el usuario tenía delante. Si el agente ya la cambió, la acción puede
  estar desfasada; el agente se lo dice al modelo y el modelo decide.
- Tras un `send`, el cliente desactiva el control que lo disparó hasta que llegue una revisión nueva de la
  vista o termine la ejecución. Evita el doble envío.
- El bloque `text` es lo que el usuario «dijo». Un cliente que no conozca el perfil, o un registro, lo
  entiende sin dibujar nada.

## 6. Reanudar y llegar tarde

El `replace` de cada `message_end` es la foto de la vista. Un `snapshot` lleva los últimos mensajes en
`last_messages`; con el último `message_end` de cada vista, el cliente la dibuja como estaba. El estado que el
usuario había escrito y no envió se pierde: vive solo en el cliente que lo tenía.

## 7. Seguridad

- **Sin código.** Ni HTML, ni scripts, ni CSS, ni markdown que se interprete. `Text` es texto plano.
- **Enlaces e imágenes.** `open_url` solo con `https:` y siempre por un gesto del usuario. `Image` solo con
  `https:` o `data:image/png|jpeg|gif|webp`. El cliente puede no cargar imágenes remotas (revelan que la
  pantalla se abrió) o pedir permiso.
- **Nada de credenciales.** El agente no debe pedir contraseñas ni tarjetas en un formulario, y el cliente
  puede negarse a dibujar un `Input` cuyo `name` o `label` lo sugiera. Un formulario del agente nunca debe
  parecer una pantalla del sistema o de otra aplicación.
- **Límites.** El cliente aplica `max_nodes`, `max_depth` y `limits.max_message_bytes` del núcleo aunque el
  agente no lo haga.
- **Lo que vuelve es entrada del usuario.** Una acción `send` llega al agente con la misma confianza que un
  mensaje escrito. Los permisos de las herramientas no cambian por venir de un botón.

## 8. Cómo lo hace AlfalfaCode (informativo)

Esto no forma parte del perfil; es cómo encaja en el motor. El código está en `alfalfa/pacai/ui.py`, y las
pruebas en `tests/test_pacai_ui.py`.

1. **Negociación.** `alfalfa --pacai` ofrece `ui` en su `hello`. Si el cliente lo pide, el transporte valida su
   `render.ui` contra `$defs/declaration`. Una declaración inválida recibe `error` `invalid_message` y la
   sesión sigue sin el perfil.
2. **Prompt.** Con `ui` negociado, el motor añade al prompt de sistema, en cada petición, una sección generada
   desde el catálogo (`Catalogo.manual()`): los componentes, sus propiedades y eventos, las acciones que el
   cliente ejecuta y cuándo conviene dibujar en vez de escribir.
3. **Salida del modelo.** El modelo escribe la pantalla en un bloque cercado, con un nodo JSON por línea:

   ````text
   ```pacai-ui view=tickets placement=latest
   {"id":"root","component":"Stack","children":["titulo","tabla"]}
   {"id":"titulo","component":"Text","props":{"text":"3 tickets abiertos","style":"title"}}
   {"state":{"priority":"medium"}}
   ```
   ````

   Además de los nodos, el bloque admite tres líneas especiales: `{"remove":[ids]}`, `{"state":{…}}` y
   `{"alt":"…"}`. El traductor separa el texto de los bloques (`partir`) y valida cada nodo contra el catálogo.
   Cada bloque sale como un `patch` en su propio `message_delta`, y al final el `message_end` lleva la foto
   (`replace`) de cada vista que el mensaje tocó. El bloque no sale como texto; lo que el modelo escriba antes
   y después, sí. Una valla sin cerrar (respuesta cortada) se procesa igual.
4. **Lo rechazado.** Los nodos que no pasan la validación no salen. El cliente recibe
   `alfalfa.ui_rejected` (`view`, `errors`) si negoció la extensión `alfalfa`.
5. **Historia.** El modelo conserva en su historia el bloque tal como lo escribió, así puede mandar solo los
   nodos que cambian en el turno siguiente.
6. **Acciones.** Un `input` con `pacai.ui.action/1` se valida contra `$defs/action` y llega al modelo como un
   mensaje del usuario: el texto del cliente, `[Acción en la pantalla]` y los datos en JSON. Si la `rev` es
   anterior a la actual, se añade un aviso de que la acción puede estar desfasada. Sin el perfil, la acción
   recibe `not_negotiated`.
7. **Granularidad.** El motor entrega el texto del modelo mensaje a mensaje, no token a token. Por eso hoy las
   pantallas llegan cuando el modelo termina cada mensaje, no mientras lo escribe. El formato ya admite que
   llegue nodo a nodo; queda pendiente pasar el texto en vivo desde el proveedor.
8. **Demo web.** [`docs/demos/pacai-ui/`](../demos/pacai-ui/README.md) tiene un renderizador web del catálogo
   base (`ui.js`, sin dependencias) y un chat que lo usa, con AlfalfaCode o con un agente simulado.
9. **App de Mac.** Pide `ui` en su `hello` con el catálogo base (`PacaiScreens.swift`). El modelo puro está en
   `AlfalfaKit/Screens/` (`Screen`, `ScreenUpdate`, `ScreenNode`, `ScreenValue`): aplica los bloques y resuelve los
   eventos sin SwiftUI, y lo prueban `ScreenTests` y `ScreenFlowTests`. Las pantallas llegan con el texto de su
   mensaje (`AgentEvent.screens`) y entran en la conversación como elementos `.screen`, que `ScreenTimeline`
   coloca según `placement`. Las vistas (`AlfalfaCode/Session/Screens/`) sólo dibujan: tabla, lista, formulario,
   campos, desplegable, gráfico con Swift Charts, imagen y código. Con `--stdio` v2, una acción sale como un
   mensaje con su texto legible.
10. **Extensión de VS Code.** Pide `ui` en su `hello` (`lib/pacai.js`) y dibuja con una copia idéntica del `ui.js`
    de la demo (`media/ui.js`; una prueba falla si se separan), cargado como módulo por `media/ui-global.js`. Las
    acciones van del panel a la extensión (`accionPantalla`) y de ahí al agente; los enlaces los abre la
    extensión tras preguntar, y las imágenes remotas no se cargan (se ve su `alt`).
11. **Pendiente.** Que el modelo se entere de los nodos rechazados para corregirlos, y cómo se ven las pantallas
    al reanudar una sesión guardada (sin comprobar). En la app de Mac y en VS Code las pantallas de un mensaje
    salen debajo de todo su texto, no entre los párrafos donde las escribió el modelo.

12. **Un ejemplo por componente en el prompt.** `Catalogo.manual()` añade, tras la lista de componentes, un nodo de
    ejemplo por componente base (`EJEMPLOS_BASE` en `alfalfa/pacai/ui.py`) y el `example` de cada componente propio.
    Un ejemplo de la app que no pasa su propio esquema no entra. Son unos 600 tokens más de entrada; en el piloto
    con GPT-6 Luna y Claude Haiku 5.5 (52 tareas, 624 peticiones), las pantallas válidas a la primera pasaron del
    86–89 % al 97 %. `scripts/muestra_ejemplos_ui.py` repite la medida.
13. **La valla vale aunque no empiece la línea.** Algunos modelos (GPT-6 Luna) escriben una frase o su razonamiento
    y abren el bloque sin saltar de línea: `Aquí está:```pacai-ui view=x`. `partir` lo reconoce y deja el texto de
    delante como texto normal; el contenido del bloque no cambia. No cuenta si tras la valla sigue la frase, si el
    texto de delante lleva comillas invertidas (una valla citada en `código`) o si está dentro de otro bloque de
    código.
14. **Las pantallas se guardan con la sesión.** El transporte guarda cada vista (revisión, nodos, estado inicial y
    resumen) en `pacai-vistas.json`, en la carpeta de la sesión, cada vez que cambia una revisión. Con
    `--pacai --resume` las recupera: la vista sigue por la revisión siguiente y no vuelve a la 1, y una acción
    sobre una pantalla de antes de reanudar llega al modelo como cualquier otra. Al recuperarlas se descartan los
    nodos que el catálogo del cliente nuevo no admite.
15. **Una vista nueva sin `root` se repara.** Si el primer bloque de una vista no trae nodo `root` (el modelo empieza
    por `{"id":"formulario","component":"Form",…}` y no escribe la raíz), el motor añade un `root` `Stack` con
    `direction: vertical` cuyos hijos son los nodos que no cuelgan de ningún otro, en el orden en que llegaron, y lo
    anota en `Vistas.reparaciones`; no cuenta como error. Ningún id cambia, así que los cambios siguientes valen igual,
    y un nodo existente nunca se convierte en `root`. Cuenta como vista nueva también una que aún no tiene nodos (un
    primer bloque sin ninguno válido). No se repara un bloque sobre una vista con nodos ni uno cuyo `root` se rechazó,
    aunque no se pueda leer (una línea con `"id":"root"` que no es JSON): ahí el modelo quiso otra raíz y se le pide.
    Los hijos de un nodo rechazado (los campos de un `Form` que no valió) no suben a la raíz nueva. Si la pantalla ya
    tiene el máximo de nodos, no cabe el `root` y el error lo dice.
16. **Prototipo: el manual bajo demanda (`ALFALFA_PACAI_UI_MANUAL=1`, apagado por defecto).** El manual de este
    apartado va entero en el prompt de sistema de cada petición, aunque no se dibuje nada: unos 1.620 tokens con
    buscador. Con el flag, el prompt lleva sólo `AVISO_MANUAL` (cuándo conviene una pantalla y que primero cargue el
    manual) y, si hay buscador, `BUSCAR_ANTES`. El modelo pide el manual con la herramienta `ui_manual`, sin
    argumentos, que sólo existe con el perfil `ui` negociado.
    - Devuelve el manual de la sesión: catálogo del cliente y formato (JSON o PACAI UI Lang). Si se repite y el manual
      sigue en el historial, contesta un aviso corto; tras compactar ya no está y lo devuelve entero.
    - `BUSCAR_ANTES` se queda en el prompt porque, en la prueba corta, GPT-6 Luna dijo «no puedo consultar noticias
      en tiempo real» antes de cargar el manual: decide si busca antes de saber que va a dibujar.
    - Con el prompt real del motor (capturado de `TerminalManager`, catálogo base), el sistema pasa de 6.589 a 5.123 (−1.466)
      tokens por petición; la herramienta añade 80 y el manual que devuelve pesa 1.580.

    **Medición (26-11-2026, `scripts/piloto_manual_ui.py`).** GPT-6 Luna por el plan de ChatGPT, esfuerzo medium, el
    prompt y las herramientas de verdad, 20 preguntas × 2 brazos × 2 repeticiones = 80 turnos y 140 peticiones. 12
    preguntas donde conviene una pantalla sin pedirla (3 con búsqueda, con resultados fijos) y 8 de código. Claude
    Haiku 5.5 no se midió: no está en el plan de ChatGPT. Datos brutos fuera del repositorio
    (`piloto-manual-ui-luna.jsonl`).

    | GPT-6 Luna | Manual completo | `ui_manual` |
    |---|---:|---:|
    | Dibuja sin que se pida, donde conviene | 11/24 (46 %, IC95 % 28–65 %) | 8/24 (33 %, 18–53 %) |
    | … sin las 3 preguntas de búsqueda | 10/18 (56 %) | 6/18 (33 %) |
    | Pantallas válidas a la primera | 11/11 | 8/8 |
    | Pantallas fuera de lugar en preguntas de código | 0/16 | 0/16 |
    | Carga el manual (donde conviene · código) | — | 11/24 · 0/16 |
    | Entrada media por turno de código (sin pantalla) | 13.805 tokens | 12.385 (−10 %) |
    | Entrada media por turno con pantalla | 22.690 tokens | 37.925 (+67 %) |
    | Coste medio por turno, todas las preguntas | 2,48 $/1000 | 2,55 $/1000 (+3 %) |
    | Tiempo hasta la primera pantalla (mediana) | 13,6 s | 14,8 s |

    - La línea corta **dibuja menos**: el formulario de vacaciones (2/2 → 0/2) y las opciones de alojamiento (2/2 →
      0/2) pasan a texto o a una tabla en markdown (3 → 5 turnos con tabla markdown). Con n = 24 las diferencias no
      son significativas, pero ninguna pregunta mejora salvo la de elegir curso (1/2 → 2/2) y la del precio de la papa.
    - Tres turnos cargaron el manual y no dibujaron: dos desconfiaron de los resultados fijos (dominios de ejemplo,
      igual que en el brazo completo) y uno agotó los 6 pasos buscando. Es un límite del montaje, igual en los dos
      brazos.
    - Ahorra en los turnos sin pantalla y cuesta una petición más en los que sí la llevan, que además arrastran el
      manual en el historial. En una sesión de agente con muchas herramientas por turno, el ahorro de ~1.450 tokens
      se cobra en cada petición, así que pesaría más que en este piloto de turnos cortos.

    **Con PACAI UI Lang (`--ui-lang`, los dos brazos con `ALFALFA_PACAI_UI_LANG=1`).** Mismas preguntas, modelo y
    plan: 80 turnos, 127 peticiones. El manual compacto es más corto (el sistema pasa de 6.031 a 5.123 tokens, −908) y
    el que devuelve `ui_manual` pesa 1.022. Datos brutos: `piloto-manual-ui-luna-lang.jsonl`.

    | GPT-6 Luna | JSON completo | UI Lang completo | UI Lang con `ui_manual` |
    |---|---:|---:|---:|
    | Dibuja sin que se pida, donde conviene | 11/24 (46 %) | 11/24 (46 %) | 6/24 (25 %, IC95 % 12–45 %) |
    | … sin las 3 preguntas de búsqueda | 10/18 | 10/18 | 5/18 |
    | Pantallas válidas a la primera | 11/11 | 10/11 | 6/6 |
    | Pantallas fuera de lugar en preguntas de código | 0/16 | 0/16 | 0/16 |
    | Entrada por turno de código (mediana) | 13.805 | 13.252 | 12.397 |
    | Coste medio por turno, todas las preguntas | 2,48 $/1000 | 2,07 $/1000 | 2,34 $/1000 |
    | Tiempo hasta la primera pantalla (mediana) | 13,6 s | 8,4 s | 11,1 s |

    - Con UI Lang, `ui_manual` pierde todavía más pantallas (46 % → 25 %): organizar la semana pasa de 2/2 a 0/2 y la
      mudanza y el alojamiento de 1/2 a 0/2. Cuesta un 13 % más de media por turno y tarda 2,7 s más en la primera
      pantalla, porque ahorra 908 tokens por petición y paga una petición entera más cuando dibuja.
    - UI Lang solo, con su manual siempre en el prompt, dibuja lo mismo que el JSON (46 %), cuesta un 17 % menos por
      turno y saca la primera pantalla 5 s antes. La pantalla no válida fue un formulario sin `root`.

    **Recomendación: no encender `ui_manual` por defecto, ni con JSON ni con UI Lang.** Ahorra un 6–10 % de entrada
    cuando no se dibuja, pero baja las pantallas que el modelo decide dibujar solo (46 % → 33 % con JSON, 46 % → 25 %
    con UI Lang), que es justo lo que el perfil busca. Para gastar menos prompt sin perder pantallas, encender UI Lang
    3 da más: ahorra más que diferir el manual y no pierde ninguna. Si se quiere seguir con la carga bajo demanda, lo
    siguiente sería dejar en el prompt la parte de *cuándo* dibujar (unos 250 tokens) y diferir sólo el formato, el
    catálogo y los ejemplos, y medirlo también con Haiku.
17. **Vista enriquecida.** El cliente puede apagar las pantallas sin renegociar la sesión con
    `alfalfa.set_rich_view` (`active`). Apagada, el modelo no recibe el manual de pantallas y contesta en texto; las
    que ya dibujó se siguen viendo y sus acciones siguen valiendo. Con `ui` negociado, `alfalfa.session` lleva
    `rich_view` con el estado actual, así el cliente sabe que el motor admite el interruptor. La app de Mac lo enseña
    en el panel derecho (Entorno), con su valor por defecto en Ajustes ▸ General, y la extensión de VS Code en el
    ajuste `alfalfa.vistaEnriquecida`. Desde 0.99.57 viene apagada en lo nuevo: en la app, una sesión nueva fija la
    suya con la de Ajustes al recibir su id (`Preferences.adoptRichView`); en VS Code, una instalación nueva. Lo de
    antes no pierde las pantallas al actualizar: una sesión de la app sin valor propio sigue la de Ajustes si se tocó
    y, si no, encendida, y en VS Code una instalación que ya se usaba sigue encendida mientras no se toque el ajuste
    (`lib/vista.js`). El motor la deja encendida para el cliente que no dice nada.

## 9. Decisiones (24 de noviembre de 2026)

Las preguntas abiertas del primer borrador, ya resueltas:

1. **Dónde se muestra una vista que se actualiza: pista del agente.** El campo opcional `placement` de una
   actualización dice `inline` (la vista se queda en el mensaje donde nació) o `latest` (se mueve al último
   mensaje que la tocó, y en su sitio anterior queda una foto estática). Sin `placement`, decide el cliente.
   Vale la última pista recibida.
2. **`change` no puede llevar `send`.** Solo admite `set`. Un filtro en vivo se hace con estado local; para
   llamar al agente hace falta un gesto explícito (`press`, `submit`, `row_press`, `item_press`). Así no se
   gasta un turno del modelo por tecla. El esquema lo comprueba.
3. **No hay acción `call` en la versión 1.** Todo lo que vuelve al agente pasa por el modelo con `send`. Una
   acción que ejecute una herramienta sin el modelo abre más superficie de seguridad; se reevaluará con casos
   reales.
4. **El estado de la vista es local.** Vive en el cliente y solo viaja con `send`. La ruta `/client/ui/<vista>`
   de `shared_state` queda reservada para una versión 2 que refleje el estado en vivo; un cliente de la
   versión 1 no debe escribir en ella.
5. **Coste en tokens.** En la vista de ejemplo (tabla de 3 tickets y formulario de 2 campos),
   con `o200k_base`, los nodos de una vista completa en PACAI JSON ocupan 276 tokens. Un `patch`
   de dos nodos en el turno siguiente ocupa 158. La [comparación con PACAI UI Lang](ui-lang.md#6-mediciones-frente-a-pacai-json)
   mide la validez, la exactitud y el coste en 52 tareas.
6. **Claves legibles.** El primer borrador usaba claves de una letra (`c`, `p`, `kids`, `on`) para ahorrar
   tokens, pero no ahorran nada: `c` y `component` son un token cada una. El coste está en la puntuación de
   JSON y en los datos. Los nodos usan `component`, `props`, `children` y `events`, que el modelo y las
   personas entienden mejor, y la declaración de un componente propio dice `children` en vez de `kids`.

## 10. PACAI UI Lang (con todos los modelos) y piezas declarativas (detrás de un flag)

> **En pocas palabras.** PACAI es el idioma fijo con el que el motor y las apps (app de Mac, VS Code, la web)
> se entienden, y las pantallas viajan siempre en su formato oficial, `pacai.ui/1`. PACAI UI Lang es una
> forma abreviada de escribir esas mismas pantallas que usa sólo el modelo, porque escribir menos tokens
> cuesta menos. El motor la traduce a `pacai.ui/1`, la valida y le pone la revisión antes de mandarla, así
> que las apps nunca la ven y no cambian.
>
> La misma tarjeta, en los dos formatos que puede escribir el modelo (49 y 86 tokens, `o200k_base`):
>
> ```text
> root Card "Palta Hass" meta="hoy · fruta" > nota,ver
> nota Text "Sube un 3 % esta semana."
> ver Button "Ver historial" variant=primary @press={"send":"ver_historial"}
> ```
>
> ```text
> {"id":"root","component":"Card","props":{"title":"Palta Hass","meta":"hoy · fruta"},"children":["nota","ver"]}
> {"id":"nota","component":"Text","props":{"text":"Sube un 3 % esta semana."}}
> {"id":"ver","component":"Button","props":{"label":"Ver historial","variant":"primary"},"events":{"press":{"send":"ver_historial"}}}
> ```
>
> En los dos casos, el `message_end` lleva al cliente los mismos tres nodos `pacai.ui/1`. Una analogía: el mozo
> apunta «2 lomo s/ceb» en su libreta, y a la cocina le llega la comanda impresa con todo escrito. Deja de valer
> en un punto: el motor no adivina. Una línea que no cumple el catálogo se rechaza y se le pide al modelo que la
> corrija; sólo se hacen unos pocos arreglos que no cambian lo pedido (§10, «Reparaciones seguras»).
> Explicación larga, con diagrama: https://docs.pacai.dev/ui-lang.html.

Sale de la 3.ª y la 4.ª lluvia de ideas. **PACAI UI Lang va encendido con todos los modelos.** `ui_lang.MODELOS_MEDIDOS`
sólo dice con cuáles se midió y cumple el criterio de adopción (hoy GPT-6 Luna y Claude Haiku 5.5; §10.1); con el
resto el formato se usa igual, sin esa medida. `ALFALFA_PACAI_UI_LANG=0` lo apaga con todos y vuelve el JSON con
ejemplos de arriba, y así se revierte; `ALFALFA_PACAI_UI_LANG=1` enciende además las piezas declarativas.
La app de Mac no lo conoce y no hace falta: el motor sigue mandando `pacai.ui/1`.

- **Dónde se decide:** `Catalogo.de(declaracion, entorno, modelo)` y, antes de cada inferencia,
  `Catalogo.con_modelo(modelo)` desde `manual_ui(modelo=…)`, con el modelo sin el prefijo del proveedor (vale
  `chatgpt/gpt-6-luna`, `alfalfa/claude-haiku-5-5`, `openrouter/anthropic/claude-haiku-5.5` o una instantánea con
  fecha). El motor lee los bloques de la respuesta con el formato del último prompt que vio el modelo.
- **Si el usuario cambia de modelo a mitad de sesión,** el prompt siguiente cambia de formato. Las pantallas ya
  dibujadas no cambian (el motor guarda nodos `pacai.ui/1`), pero el historial conserva los bloques que escribió el
  modelo anterior. No se ha medido cómo le sienta a un modelo ver en el historial el otro formato.

**PACAI UI Lang** (`alfalfa/pacai/ui_lang.py`) es una forma compacta, sólo datos, de escribir los mismos nodos. El
motor la traduce exacta a `pacai.ui/1` y los clientes no cambian:

```text
root Stack direction=vertical gap=medium > filtros,cifras,p_bajo,fuente
p_bajo Panel "Lo que más bajó" > bajo_top
bajo_top PriceBars query={"tipo":"productos","orden":"baja","limite":6}
```

- Una línea por nodo, `id Comp ["posicional"] clave=valor … > hijo,hijo` (o, en un alta, con el árbol en la sangría:
  §10.10), en DFS desde `root`, en una valla
  ```` ```pacai-ui-lang view=nombre ````. El posicional es la prop que declara el catálogo (`positional` en un
  componente propio; en los base, `Text.text`, `Card.title`, `Button.label`…), un solo valor: un texto o un enlace
  `$clave`. `query`, objetos y listas van en JSON compacto; una palabra suelta es un enum; `$clave` es
  `{"$": "clave"}`; `@evento={…}` lleva sus acciones.
- **Herencia:** un componente propio declara `inherit` (`{"period": "periodo"}`) y el motor pone el enlace si la prop
  falta. Un valor explícito gana. Un default sólo se rellena si el esquema de la prop lo declara.
- **Cambios (versión 3):** el mismo bloque `view=…`. Si la vista ya existe es un cambio contra la última revisión
  que el motor le enseñó al modelo; si no, un alta. **El modelo nunca escribe `rev`**: si lo pone, se ignora y queda
  en `Vistas.reparaciones`. Cada línea es el nodo entero: un id nuevo es un alta y uno que ya existe se sustituye
  (con todos sus hijos tras `>`). `-id` borra el nodo, lo quita de su padre y se lleva lo que sólo colgaba de él; un
  hijo que la línea del padre deja fuera también se va. **La última línea de un id gana** (§10.3): borrar y reescribir un nodo lo reescribe, escribirlo y borrarlo lo borra, y dos líneas
  distintas del mismo id se quedan con la segunda; borrar un id que no está no hace nada, y `- id` vale como `-id`.
  Si la línea nueva de un padre ya quita algún hijo, borrar con `-id` uno de los que deja rechaza el bloque (§10.8).
  Una línea con sólo un id (una baja sin el guion) se ignora sólo si da la misma pantalla ignorarla que borrar ese
  nodo; si no, se rechaza. Todo queda en `Vistas.reparaciones`. Todo el bloque se aplica o nada.
  El modelo ve la pantalla con sus líneas enteras (`Vistas.resumen_lang`). La versión 1 (`~id`, `+>`) y el `rev`
  escrito por el modelo (versión 2) se quitaron: eran donde más fallaba.
- **Reparaciones seguras:** una línea idéntica a una que ya vale se ignora; en un alta, como en un cambio, la última
  línea de un id gana (también en el reintento, donde el modelo reenvía el bloque); y un `rev` del modelo se ignora.
  Nunca cambian lo que se pidió.
  - **Sin valla:** si la respuesta entera son líneas del formato (nodos del catálogo o bajas, sin ninguna otra valla
    ni frase), se lee como un bloque (`Vistas.sin_valla`). Es un cambio de la última vista si alguna línea nombra o
    cuelga uno de sus nodos (aparte de root); si no, y trae root sin bajas, es un alta en una vista nueva `pantalla`
    (`pantalla_2`…). Si no, es texto.

  Además, sólo en un alta (y anotadas en `Vistas.reparaciones`, sin contar como error):
  - **Sin `root`, con la raíz con otro nombre:** si la primera línea valió, es un contenedor (Stack, Card, Form o un
    componente propio con hijos) y no cuelga de nadie, es la raíz con otro nombre (`raiz`, `fila`: lo hace Haiku,
    §10.1) y pasa a llamarse `root`, sin un nodo de más. El modelo ve después la pantalla con `root`.
  - **Sin `root`, en cualquier otro caso**: un `root`
    `Stack direction=vertical` nuevo envuelve los nodos que no son hijos de ningún otro, en el orden en que llegaron.
    Los ids no cambian, así que un cambio posterior a `formulario` funciona. Para las dos reglas: si el modelo
    escribió un `root` y se rechazó (aunque la línea no se pueda leer), o no hay nodos de primer nivel, sigue siendo
    «Falta root.»; si no cabe por el máximo de nodos, el diagnóstico lo dice. Los hijos de una línea rechazada no
    suben al `root` nuevo: quedan sin colgar, como con un `root` explícito.
  - **Posicional y nombrada a la vez** (`f Form "Mandar" submit_label="Enviar"`): se queda la nombrada.

  Un cambio sobre una vista que ya existe no se repara. Sobre las respuestas guardadas de las muestras
  (`scripts/muestra_ejemplos_ui.py`, sin pedir nada nuevo) pasan de no válidas a válidas: GPT-6 Luna 0 de 208 (valla)
  y 0 de 104 (grande); Claude Haiku 5.5 1 de 104 (grande) y 8 de 208 (valla). Ninguna válida deja de serlo y el
  JSON no cambia (sus fallos de raíz eran `root` rechazados). Con las dos reglas juntas las cifras son las mismas:
  en las 11 altas de Haiku sin `root` de §10.1 la primera línea era un contenedor suelto y se renombró.
- **Streaming:** `Flujo` valida cada línea completa al llegar y publica un nodo en cuanto él y sus ancestros
  existen, con el prefijo contiguo de hijos llegados: cada publicación es un árbol válido que sólo crece. La línea
  que todavía llega se lee cerrando su texto y sus corchetes (`cerrar_cola`) y, si ya vale y su id no existe, se publica de forma provisional: cuando llega entera la sustituye, a medias
  de una palabra se queda la última lectura buena, y si la línea entera no vale desaparece. Una línea
  mala se descarta sin corregirla y, al cerrar, se piden todas de una vez con un solo reintento. Hoy el motor
  entrega el texto del modelo por mensajes enteros (y el servicio Alfalfa tampoco lo trocea), así que en la práctica
  las publicaciones salen juntas al cerrar el mensaje.
- **Prompt:** `ui_lang.prompt` lo genera del catálogo, con 15 líneas como mucho, y detrás van los ejemplos de cada
  componente (`Catalogo.ejemplos()`, los mismos que el prompt JSON) escritos en la sintaxis compacta.

**Piezas declarativas** (`alfalfa/pacai/piezas.py`, y en la web la opción `piezas` de `Vista`). Sólo con el flag y si
el cliente declara `"pieces": true` en `render.ui`:

| Pieza | Props | Qué hace |
| --- | --- | --- |
| `Calc` | `name`, `preset: "margen"`, `compra`, `venta`, `cantidad` | Publica `name.pct` (fracción), `name.u` y `name.total` (dinero) y `name.perdida` (bool). Margen = (venta − compra) / venta. |
| `si` | `{"$": clave, "es": valor}` en cualquier nodo | Se ve sólo si el estado vale `valor` (comparado en NFC). El motor exige que `valor` sea una `option` del Select de esa clave. |
| `rojo`, `value` | en `Text` | `value` escribe un slot tipado con el formateador común (tras `text`, si lo hay); `rojo` lo pinta en rojo si vale `true`. |
| `required`, `kind`, `min`, `max`, `step` | en `Input` (`required` también en `Select`) | Semántica de PACAI: `1.5` con `step=1` falla en todos los clientes. Un Select sin `required` empieza en su primera opción; con él, vacío. |
| `Form` | — | Bloquea su propio `submit` mientras un campo visible de su subárbol no vale. Otros botones con `send` no se bloquean. |
| `Data` | `name`, `query: {"tipo": …}`, hijos | Pide una consulta que declara la app en `queries` (`{"tipo": {"args": …, "out": {slot: tipo}}}`), espera a tener sus argumentos y vale la última respuesta. Sus salidas sólo se leen en su subárbol (`{"$": "q.hoy"}`). |

El formateador escribe sin locale: dinero con 2 decimales, fracción como porcentaje con 1 decimal, miles con punto y
decimales con coma, nulo «—». Los números van en coma fija (×10⁶, half-even). No hay AST, ni evaluador de
expresiones, ni perfil `pacai.ui-logica/1`. Web y Python pasan los mismos vectores
(`tests/conformidad/pacai-ui-piezas.json`; en la web, `node docs/demos/pacai-ui/conformidad.mjs`). Swift no los
implementa todavía.

### 10.1 Encendido por modelo: la medida (26 de noviembre de 2026)

**Criterio de adopción** (el de la medición de UI Lang): ≥95 % de pantallas válidas a la primera, límite inferior
de Wilson (IC 95 %) ≥90 % y al menos un 20 % menos de coste por pantalla exacta que el JSON con ejemplos, en la misma
tanda.

**Condiciones,** las de la última tanda de Luna: `scripts/muestra_ejemplos_ui.py`, las mismas 52 tareas (32 altas y
20 cambios sobre el tablero de CuyMercado), esfuerzo bajo, temperatura 0, sin herramientas, una corrección, 4
repeticiones, brazos «PACAI JSON con ejemplos» (`json_ej`) y UI Lang (`lang`) en la misma tanda, los dos con
`required` en Select y la valla a media línea. Por el servicio Alfalfa (suscripción CUY; Haiku no está en el plan de
ChatGPT). 416 peticiones por tanda, 0 errores del servicio.

| Modelo | Brazo | n | Válidas 1.er intento | IC95 % Wilson | ¿Umbral? | Exactas 1.º | Válidas tras corr. | Entrada (med.) | Salida (med.) | Coste por exacta (1.º) |
|---|---|---:|---|---|---|---|---|---:|---:|---:|
| Luna (tanda anterior) | PACAI JSON con ejemplos | 208 | 205 (98,6 %) | 95,8–99,5 % | sí | 199 (95,7 %) | 208 | 2088 | 105 | 0,30 $/1000 |
| Luna (tanda anterior) | **PACAI UI Lang** | 208 | **205 (98,6 %)** | **95,8–99,5 %** | **sí** | 197 (94,7 %) | 208 | 1300 | 84 | **0,20 $/1000 (−33 %)** |
| Haiku 5.5, tanda 1 | PACAI JSON con ejemplos | 208 | 203 (97,6 %) | 94,5–99,0 % | sí | 188 (90,4 %) | 208 | 3391 | 159 | 0,50 $/1000 |
| Haiku 5.5, tanda 1 | PACAI UI Lang | 208 | 191 (91,8 %) | 87,3–94,8 % | **no** | 177 (85,1 %) | 208 | 2110 | 117 | 0,34 $/1000 (−32 %) |
| Haiku 5.5, tanda 1 repuntuada con la reparación de `root` | PACAI UI Lang | 208 | 199 (95,7 %) | 92,0–97,7 % | sí | 184 (88,5 %) | — | 2110 | 117 | 0,33 $/1000 (−34 %) |
| Haiku 5.5, tanda 2 (con la reparación) | PACAI JSON con ejemplos | 208 | 205 (98,6 %) | 95,8–99,5 % | sí | 189 (90,9 %) | 208 | 3391 | 161 | 0,50 $/1000 |
| Haiku 5.5, tanda 2 (con la reparación) | **PACAI UI Lang** | 208 | **198 (95,2 %)** | **91,4–97,4 %** | **sí** | 183 (88,0 %) | 208 | 2110 | 118 | **0,33 $/1000 (−34 %)** |

**Qué pasó con Haiku**

- **Tanda 1 (0,16 US$), sin cambios en el motor: no cumple.** Haiku había cumplido en la medida anterior (97,1 %,
  n = 104), pero con más muestra baja al 91,8 %. 8 de sus 17 fallos son altas en las que la raíz se llama `raiz` o
  `fila` en vez de `root`, aunque el prompt dice «La raíz se llama root y va primero». Luna no lo hace. Los otros:
  borrar y reescribir el mismo nodo en un cambio (`c_bajaron … / -c_bajaron`, 4, siempre en `p_iguales`), `root` dos
  veces con contenido distinto (4) y un nodo suelto (1).
- **El arreglo:** la reparación de un alta sin `root` (§10, «Reparaciones seguras»), combinada con la del PR #220. Si
  la primera línea es un contenedor que valió y no cuelga de nadie, pasa a llamarse `root`; si no, un Stack vertical
  nuevo envuelve los nodos de primer nivel. No cambia el árbol que pidió el modelo. La tanda 2 se midió con la primera
  versión (renombrar la primera línea si no cuelga de nadie, fuera o no un contenedor). Todas las respuestas guardadas
  se han vuelto a validar, sin gastar, con la regla combinada, y salen las mismas cifras: en la tanda 2 la reparación
  entra 3 veces, siempre renombrando, y la tanda 1 repuntuada queda en 199/208 (95,7 %).
- **Tanda 2 (0,16 US$), con el arreglo: cumple.** 95,2 % de válidas a la primera, con el límite inferior de Wilson en
  91,4 %, y un 34 % menos de coste por pantalla exacta. La reparación entró 3 veces (`fila` 2, `raiz` 1). Como
  referencia, las dos tandas de Haiku con el arreglo (la 1 repuntuada) suman 397/416 (95,4 %, Wilson ≥ 93,0 %). Luna y
  los brazos JSON no cambian al repuntuar.
- **Lo que queda en Haiku** (10 fallos): borrar y reescribir el mismo nodo (4, `p_iguales`), los de
  `m_sin_filtros` (root dos veces, un panel nuevo que no cuelga de nadie, borrar y reescribir: 4), un nodo suelto (1)
  y los hijos escritos en medio de la línea (1). Todos se arreglan con la corrección (208/208).
- **Ojo: Haiku cumple justo** (198 de 208; con 197 serían 94,7 %). En validez el JSON con ejemplos sigue por encima
  (98,6 %) y en exactas también (90,9 % frente a 88,0 %), dentro del ruido en las exactas. La ventaja de UI Lang es
  de coste.
- **Luna no se ha vuelto a medir con la reparación,** pero sus respuestas guardadas (§14 de la medición) dan lo mismo
  con la regla combinada: 205/208 en los dos brazos.

**Complemento, otra medida (PR #218, §8.16):** con Luna por el plan de ChatGPT y el prompt real del motor (20
preguntas × 2), UI Lang dibuja sin que se lo pidan tanto como el JSON (11/24), con 10/11 pantallas válidas a la
primera, un 17 % menos de coste medio por turno y la primera pantalla en 8,4 s frente a 13,6 s, sin pantallas fuera de
lugar en las 16 preguntas de código.

**Decisión:** UI Lang encendido por defecto con GPT-6 Luna y Claude Haiku 5.5; el JSON con ejemplos con el resto
de modelos. `ALFALFA_PACAI_UI_LANG=1` o `0` lo fuerza en un sentido u otro.

**Decisión posterior (dueño, 0.99.57):** UI Lang con todos los modelos, no sólo con los medidos: es el formato de
las pantallas y el JSON queda como reserva con `ALFALFA_PACAI_UI_LANG=0`. A la vez, las apps (Mac y VS Code) traen
la «Vista enriquecida» apagada por defecto en lo nuevo (sesiones nuevas de la app, instalaciones nuevas de VS Code),
así que nadie empieza a recibir pantallas sin encenderla; lo que ya tenía pantallas las conserva (§8). El
motor sigue con la vista encendida para el cliente que negocia `ui` sin decir nada (la web de CuyMercado, por
ejemplo). Con los modelos que no se han medido, la validez puede ser algo menor (GLM 5.3 Flash: 94,2 % en §10.3).

**Lo que no se ha probado**

- Ningún otro modelo con este rigor (Sonnet, Opus, GPT-6 sin Luna, DeepSeek, Gemma…): usan UI Lang sin esa
  garantía. Las [mediciones de UI Lang](ui-lang.md#6-mediciones-frente-a-pacai-json) detallan los dos modelos evaluados.
- Una sesión de verdad en la app de Mac con Luna o Haiku: la medida es por tarea, sin herramientas ni historial.
- Cambiar de modelo a mitad de sesión con pantallas en el historial.
- El streaming por trozos sigue sin servirse (el servicio no trocea). *(Ya no: desde la 10.5 sale a trozos, con el cambio de Alfalfa Cloud.)*
- Datos: `muestra-haiku-lang3-valla.jsonl` y `muestra-haiku-lang3-raiz.jsonl`, en las notas de la sesión.

### 10.2 Mediciones frente a PACAI JSON

La [referencia de PACAI UI Lang](ui-lang.md#6-mediciones-frente-a-pacai-json) compara los dos formatos
con las mismas 52 tareas, los mismos modelos y el mismo catálogo. Incluye los resultados y los pasos
para revalidar las respuestas guardadas.

### 10.3 Reglas para perder menos pantallas (26 de noviembre de 2026)

Las pruebas de UI Lang mostraron dónde perdía pantallas:

- en los cambios que borran y reescriben el mismo nodo, o que borran un id que no existe;
- en las respuestas sin valla;
- en el streaming, que sólo publicaba líneas enteras.

Estas reglas lo resuelven sin cambiar el resto del formato ni el prompt:

1. **La última línea de un id gana** (`aplicar_cambio` y `Flujo`), en vez de rechazar el bloque.
2. **Borrar un id que no está en la pantalla no hace nada**: queda en los avisos.
   Además, `- id` con un espacio vale como `-id`.
3. **Sin valla** (`Vistas.sin_valla`, en el traductor y en `scripts/muestra_ejemplos_ui.py`): una respuesta que son
   sólo líneas del formato se lee como un bloque.
4. **La línea pendiente se publica cerrada** (`Flujo`, `cerrar_cola`).

**Medida, sin gastar:** las mismas respuestas guardadas de la comparación (`docs/pacai/datos/formatos-ui-*.jsonl`
de §10.2), vueltas a validar con el motor nuevo.

- Sólo cambia UI Lang.
- Las reglas 1 a 3 cambian la validez. La 4 no, porque las respuestas ya están enteras y el servicio no trocea. *(Ya no: desde la 10.5 sale a trozos, con el cambio de Alfalfa Cloud.)*

| Modelo | Válidas 1.er intento antes | Ahora | IC95 % Wilson ahora | Exactas antes → ahora | Coste por exacta |
|---|---|---|---|---|---:|
| GPT-6 Luna | 203/208 (97,6 %) | **207/208 (99,5 %)** | 97,3–99,9 % | 197 → 201 | 0,193 $/1000 |
| Claude Haiku 5.5 | 201/208 (96,6 %) | **205/208 (98,6 %)** | 95,8–99,5 % | 186 → 190 | 0,318 $/1000 |
| GLM 5.3 Flash | 45/52 (86,5 %) | **49/52 (94,2 %)** | 84,4–98,0 % | 43 → 47 | 0,272 $/1000 |
| DeepSeek v4.1 Flash, GPT-6.2 Sol | 52/52 | 52/52 | — | sin cambios | — |

- **Luna y Haiku juntos:** UI Lang pasa de 404/416 (97,1 %) a **412/416 (99,0 %)** de válidas, y de 383 a **391**
  exactas.
- **Lo que queda** en las 52 tareas con Luna y Haiku (4 de 416):
  - **3 de Haiku**, en la misma tarea: crea un panel nuevo y no lo cuelga de `root`. El motor no puede deducir dónde va.
  - **1 de Luna:** escribe `***` y un carácter suelto en vez de la valla.

  Para llegar al 100 % habría que tocar el prompt o la gramática, y medirlo con una tanda nueva.

**Lo que no se ha probado:**

- El streaming de verdad: el servicio entrega cada respuesta de una vez. *(Ya no: desde la 10.5 sale a trozos, con el cambio de Alfalfa Cloud.)*
- Una sesión real en la app.
- Una tanda nueva con los modelos: la validez es la de las respuestas ya guardadas, que se escribieron con el prompt
  de siempre.

**Dos cambios de prompt, de una lluvia de ideas** (GPT-6.2 Sol, Claude Opus 5.5, GLM 5.3 y Kimi K3.1 Pro; 0,19 US$).
Se midieron por separado, con el acuerdo de quedarse sólo con el primero si bastaba:

1. **Regla de cambios** (`ui_lang.prompt`):
   - **Antes:** «Escribe entera la línea de cada nodo que cambia, con todos sus hijos tras >, y las de los nuevos».
   - **Ahora:** «Escribe entera la línea de cada nodo que cambia y las de los nuevos. Cada id nuevo va en el > de su
     padre, en la posición pedida: reescribe la línea del padre con sus demás hijos, salvo los que se borran».
   - Ocupa 7 tokens más.
2. **El ejemplo de `Stack` enseña tarjetas en rejilla:** `tarjetas Stack direction=grid gap=small > palta`, en lugar
   de una fila horizontal de botones.
   - Sólo cambia el prompt compacto (`Catalogo._manual_lang`). El JSON ya lo dice en su línea «un Stack
     direction=grid de Card», así que los modelos sin UI Lang no cambian.
   - Con los dos cambios, el prompt queda en 1255 tokens, frente a los 1249 de antes.

**Medida:**

- `scripts/muestra_ejemplos_ui.py`, brazo `lang`, Luna y Haiku, las 52 tareas y 4 repeticiones, por el servicio
  Alfalfa. Fueron 416 peticiones por tanda: 0,098 US$ la del cambio 1 y 0,100 US$ la de los dos juntos.
- La base son las respuestas de la comparación, validadas con las reglas de arriba; es otra tanda, del mismo día.
- Datos: `docs/pacai/datos/ui-lang-prompt-cambio1.jsonl` y `ui-lang-prompt-cambio1y2.jsonl`.

| Luna y Haiku juntos | Base | Cambio 1 | Cambios 1 y 2 |
|---|---|---|---|
| Válidas a la primera | 412/416 (99,0 %) | 412/416 (99,0 %) | **413/416 (99,3 %)** |
| Exactas | 391 | 386 | 389 |
| Exactas en altas | 237 | 234 | **242** |
| «Tres tarjetas en rejilla», exactas | 1/8 | 4/8 | **8/8** |
| Historial de palta y limón, Haiku: válidas · exactas | 1/4 · 1/4 | 4/4 · 0/4 | 4/4 · 0/4 |
| Coste por petición | 0,239 m$ | 0,234 m$ | 0,240 m$ |

- **El cambio 1 quita los huérfanos de Haiku, pero no basta.** Haiku ya cuelga el panel nuevo de `root`, pero lo pone
  delante de la nota de la fuente (`cifras,p_bajo,p_hist,fuente`), y la tarea pide «al final». Lo mismo le pasa a
  veces en «añade al final un panel con el historial de papa».
- **El cambio 2 cumple:** la tarea de las tarjetas pasa a 8/8 y las exactas de las altas suben de 237 a 242.
- **Con los dos cambios:**
  - las válidas suben de 412 a 413 y las exactas se quedan en lo mismo (391 → 389, dentro del ruido);
  - el coste por petición no cambia.
- **Los cambios de Haiku que no salen exactos** son sobre todo:
  - el panel nuevo delante de la fuente;
  - renombrar un id que la comprobación espera (`bajo_top` → `sube_top`).

  Aparecieron 2 nodos que desaparecen sin pedirlo, siempre ese renombrado.
- **Se quedan los dos cambios.** Lo siguiente, si se quiere, sería decir en la regla que «al final» va detrás de todos
  los hijos, también de la nota de la fuente, y medirlo igual.

**Un tercer cambio, probado y descartado.** Se añadió a la regla «(«al final» es detrás del último hijo que ya tiene,
aunque sea una nota)», para que Haiku no pusiera el panel nuevo delante de la nota de la fuente. Se midió con los
cambios 1 y 2: la misma tanda, 0,101 US$ y `docs/pacai/datos/ui-lang-prompt-cambio3-descartado.jsonl`.

- **Lo que mejora:**
  - las exactas suben a 394, las más altas de las tres tandas;
  - «añade al final un panel con el historial de papa» pasa a 8/8.
- **Lo que empeora:**
  - Haiku vuelve a dejar el panel huérfano en la tarea del historial de palta y limón (3 de 4), lo que el cambio 1
    había arreglado en sus dos tandas;
  - las válidas a la primera bajan de 413 a 407/415. Una petición la rechazó el filtro de OpenAI.
  - De esas válidas que se pierden, 5 son de Luna y tienen la valla mal escrita (`~~~`, `/`, `*** Begin Patch`).

Entre tandas, las cifras se mueven unas 4 pantallas, así que la mejora en exactas no compensa volver a perder lo que
arregló el cambio 1. La regla se queda como estaba con los cambios 1 y 2.

**Vallas `~~~` y `:::`.** Luna, con esfuerzo bajo, a veces abre el bloque con `~~~pacai-ui-lang` (la otra valla de
CommonMark) o `:::pacai-ui-lang` (la de las directivas).

- **Qué hace ahora `partir`:** acepta las tres marcas y cierra cada bloque con la suya. Un bloque ``` se sigue
  cerrando sólo con ``` sola en su línea. Uno ~~~ o ::: se cierra con una línea que empieza por su marca, aunque el
  modelo escriba algo detrás.
- **Dónde más se aplica:** el traductor (`tiene_valla`) y la regla sin valla, que no salta si hay cualquiera de las
  tres marcas. El script de la muestra lee igual.
- **Efecto sobre las respuestas guardadas,** sin gastar: sólo 3 de las 1663 de UI Lang de este apartado usan estas
  vallas.
  - Una pasa a válida: en la tanda descartada, de 407 a 408.
  - Las otras dos ya valían por un bloque ``` que venía detrás.
  - Las vallas rotas de verdad (`***` con un carácter suelto, `/ pacai-ui-lang`) siguen siendo texto.

**Comprobaciones de «exacta», revisadas** (`scripts/muestra_ejemplos_ui.py`). Algunas comprobaban una forma concreta
y no lo pedido. Ahora aceptan otra forma de dibujar exactamente lo mismo:

- **«En rejilla»:** un `Stack direction=grid` o un `Grid`.
- **«Lado a lado»:** un `Stack` horizontal o un `Grid` de 2 columnas o más que contenga los dos paneles.
- **«Añade al final»** (historial de papa, historial de palta y limón, botón Actualizar):
  - vale el nodo nuevo detrás de todos los hijos;
  - también vale justo antes de la nota final en caption (la fuente). Las dos pantallas ponen lo nuevo al final de lo
    que se ve.
  - Cuando la tarea dice «debajo de la fuente» (`m_formulario`), sigue exigiendo que vaya detrás.
- **«Una tarjeta "Resumen de hoy"»:** un `Card` o un `Panel` con ese título y la cifra dentro, aunque no sea su hijo
  directo.
- **«Un título "Mercado de hoy"»:** un `Text` en estilo title o un `Panel`/`Card` con ese título.
- **«Envía alerta»:** un evento cuyo nombre contenga `alerta` (los modelos escriben `suscribir_alerta`).
- **«Cambia las barras de p_bajo»:** las barras dentro de `p_bajo`, aunque el modelo les cambie el id.

**Siguen siendo estrictas:**

- las cifras que no leen `$periodo`/`$familia`, porque no seguirían los filtros;
- un título suelto donde se pidió un panel;
- «una rejilla de 3 columnas» hecha con un `Stack` sin columnas;
- un `Stack direction=grid` para «lado a lado», que en una pantalla estrecha pone los paneles uno debajo de otro.

**Las mismas respuestas guardadas, sin gastar** (las 52 tareas, Luna y Haiku juntos):

| | Válidas | Exactas antes | Exactas con las comprobaciones revisadas | Coste por exacta |
|---|---|---|---|---|
| PACAI JSON con ejemplos (comparación) | 407/416 | 380 | 400 | 0,383 m$ |
| UI Lang con las reglas, prompt anterior (comparación) | 412/416 | 391 | 410 | 0,242 m$ |
| **UI Lang con los cambios 1 y 2 de prompt** (su tanda) | **413/416** | 389 | **409** | **0,244 m$** |

- En esta revalidación, UI Lang cuesta alrededor de un 37 % menos por pantalla exacta que PACAI JSON.
- **Con los cambios 1 y 2**, Haiku hace bien la tarea del historial de palta y limón en 4 de 4: ya no la deja huérfana,
  y ponerla antes de la nota vale. Sólo quedan 4 no exactas:
  - Luna, en «rejilla de 3 columnas» con un `Stack` (2);
  - Haiku, en «lado a lado» con un `Stack direction=grid` (2). Esto puede ser un efecto del ejemplo de rejilla del
    cambio 2.

**Una línea con sólo el id** (`c_bajaron` en vez de `-c_bajaron`). Una segunda lluvia de ideas (los mismos cuatro
modelos, 0,90 US$) descartó dos alternativas:

- borrar sólo reescribiendo el padre, por el riesgo de perder hermanos y por los tokens de salida;
- otra sintaxis de baja, que también se puede escribir a medias.

Se quedó con una tolerancia que no adivina (`aplicar_cambio`):

- La línea se ignora sólo si **las dos lecturas dan la misma pantalla**: ignorarla y tratarla como `-id`. Pasa
  cuando el modelo también reescribió el padre sin ese nodo.
- **Se rechaza el bloque, como antes:**
  - si las dos lecturas dan pantallas distintas, por ejemplo si el padre no lo suelta o si otra línea lo cuelga de
    otro sitio;
  - si el id no estaba en la pantalla, porque puede ser una línea cortada;
  - si es `root`;
  - si hay más de un id suelto en el bloque.
- Hay pruebas para cada caso.
- El prompt no cambia.

**Sobre las respuestas guardadas, sin gastar:** se compararon, una por una, las 1819 respuestas de UI Lang de este
apartado con el motor anterior y con el nuevo.

- Sólo cambian 2, y las dos pasan de no válida a válida y exacta: Haiku en «quita la cifra Bajaron» y Luna en «quita
  los filtros».
- Ninguna que ya valía cambia de resultado.
- De las 167 bajas `-id` de los cambios válidos, 152 sobran: quitarlas da la misma pantalla, porque el padre ya se
  reescribió sin ese nodo.

| UI Lang con los cambios 1 y 2 (Luna y Haiku, 52 tareas) | Válidas a la primera | Exactas | Coste por exacta |
|---|---|---|---|
| Antes de esta regla | 413/416 (99,3 %) | 409 | 0,244 m$ |
| **Con esta regla** | **415/416 (99,8 %)** | **411** | **0,242 m$** |

La única que falla es la valla pegada de Luna (`-cifra?```pacai-ui-lang …`): es otro problema y se deja aparte.

**Un bloque que se vuelve a abrir sin cerrarse.** A veces Luna empieza un bloque, se equivoca a mitad de una línea y
abre otro igual sin haber cerrado el primero:

~~~
```pacai-ui-lang view=tablero
root Stack direction=vertical gap=medium > cifras,p_bajo,fuente,p_historial
-cifra?```pacai-ui-lang view=tablero
root Stack direction=vertical gap=medium > cifras,p_bajo,fuente,p_historial
-filtros
…
~~~

Hasta ahora `partir` juntaba los dos en uno y el bloque se rechazaba. Ahora, una valla del perfil que aparece dentro
de un bloque todavía abierto, al principio de la línea o detrás de lo que sea, funciona así:

- **Misma vista** (o el primer bloque no la decía): **gana el bloque nuevo**, porque el modelo empezó de nuevo. Es la
  misma idea que «gana la última línea de un id». Queda en `Vistas.reparaciones`.
- **Otra vista:** el primer bloque se cierra y cada uno vale por separado.

El script de la muestra lee igual, y hay una prueba.

**Sobre las respuestas guardadas, sin gastar:** se compararon, una por una, las 2391 respuestas de UI Lang y del JSON
de este apartado.

- Sólo cambian 2, las dos de Luna, de no válida a válida y exacta: «quita los filtros», en la tanda que se queda, y
  «borra el panel», en la del cambio 1.
- Ninguna que ya valía cambia de resultado.

| UI Lang con los cambios 1 y 2 (Luna y Haiku, 52 tareas) | Válidas a la primera | IC95 % Wilson | Exactas | Coste por exacta |
|---|---|---|---|---|
| Antes de las dos últimas reglas | 413/416 (99,3 %) | 97,9–99,8 % | 409 | 0,244 m$ |
| Con la baja sin guion | 415/416 (99,8 %) | 98,7–100 % | 411 | 0,242 m$ |
| **Con el bloque reabierto** | **416/416 (100 %)** | **99,1–100 %** | **412** | **0,242 m$** |

Con Luna y Haiku, UI Lang queda con todas las pantallas válidas a la primera en esa tanda y hace lo pedido en 412 de 416.

Las 4 que no son exactas son modelos que eligen otra forma de lo pedido:

- Luna, en «una rejilla de 3 columnas», usa un `Stack` sin columnas (2);
- Haiku, en «lado a lado», usa un `Stack direction=grid`, que en una pantalla estrecha los apila (2).

Es una sola tanda, así que no demuestra que el fallo sea imposible.

**Confirmación con una tanda nueva (27 de noviembre de 2026).** Las cifras de arriba salían de volver a validar
respuestas ya guardadas. Para confirmarlas se pidieron respuestas nuevas:

- Motor y prompt de `main` 0.99.55, sólo el brazo `lang`.
- Luna y Haiku, las 52 tareas y 4 repeticiones: 416 peticiones por el servicio Alfalfa.
- Coste: 0,098 US$, con un tope de 0,30.
- 0 errores del servicio.
- Datos: `docs/pacai/datos/ui-lang-confirmacion.jsonl`.

| | n | Válidas 1.er intento | IC95 % Wilson | Exactas | Entrada (med.) | Salida (med.) | Total (med. · p90) | Coste por exacta |
|---|---:|---|---|---:|---:|---:|---|---:|
| GPT-6 Luna | 208 | **208 (100 %)** | 98,2–100 % | 205 | 1328 | 81 | 1,51 s · 2,18 s | 0,186 m$ |
| Claude Haiku 5.5 | 208 | **208 (100 %)** | 98,2–100 % | 207 | 2145 | 117 | 1,15 s · 1,51 s | 0,291 m$ |
| **Luna y Haiku** | 416 | **416 (100 %)** | **99,1–100 %** | **412** | 1792 | 95 | 1,32 s · 1,89 s | **0,239 m$** |
| Revalidación anterior, como referencia | 416 | 416 (100 %) | 99,1–100 % | 412 | — | — | — | 0,242 m$ |

- **Se confirma con respuestas nuevas:** ninguna pantalla no válida, en altas ni en cambios (256/256 y 160/160).
  Ninguna necesitó la corrección.
- **Las 4 que no hacen lo pedido** son las mismas formas de antes:
  - «una rejilla de 3 columnas» con un `Stack direction=grid` sin columnas (Luna, 2);
  - «lado a lado» con un `Stack direction=grid` (Haiku 1, Luna 1).

  Todos los cambios salen exactos (160/160).
- **El intervalo de Wilson** dice que, con esta muestra, la tasa real de pantallas válidas a la primera está por
  encima del 99,1 % con un 95 % de confianza. No demuestra que un fallo sea imposible.

### 10.4 Dos tolerancias más que dejan el mismo árbol (27 de noviembre de 2026)

Dos ajustes de sintaxis conservan el árbol que describe el modelo:

5. **Un `>` sin nada detrás** (`current Card "Ahora" detail="…" >`) vale como si no estuviera: el nodo no tiene
   hijos. Una lista empezada (`> a,`) sigue siendo un error.
6. **Ids con tildes, eñes o mayúsculas** (`previsión_panel`, `serviceTable`) se leen en ASCII y minúsculas
   (`prevision_panel`, `servicetable`), en la línea del nodo, en los hijos y en las bajas.
   - Queda en las reparaciones (`previsión → prevision: los ids van en a-z, 0-9 y _.`).
   - **No se juntan nunca dos ids distintos.** Si un bloque escribe `prevision` y `previsión`, es un error. En
     un cambio, los ids de la pantalla que ya existe cuentan, así que `fuénte` no es `fuente`.
   - La primera letra sigue teniendo que ser una minúscula: `T Text "a"` es un error.

Lo que **no** se repara, porque obligaría a adivinar:

- un panel que el modelo define pero no pone en el `>` de ningún padre;
- un hijo que se nombra en el padre y no se define.


**Desde el 2 de diciembre de 2026, dos más.** Algún modelo olvida `view=` en la valla y la pantalla se perdía entera:

- **Sin `view=`.** Si la primera línea del bloque es sólo `view=nombre`, es ésa. Si no, el motor la pone cuando hay una
  sola lectura: no hay pantallas (`pantalla`), o hay una y el bloque la cambia o es claramente otra. Un bloque completo
  que repite ids de la que hay (`titulo`) podría ser otra pantalla o la misma reescrita, y con varias pantallas no se
  sabe cuál es: se rechaza y el error dice cuáles hay. Un bloque sin `view=` en la valla no se pinta a trozos (§10.5).
- **`kind=text` en un `Select`** se ignora: es el valor por defecto de `Input` y no pide nada. Con otro valor se rechaza.

Las dos quedan en las reparaciones. El JSON no cambia.

### 10.5 La pantalla a trozos, mientras el modelo escribe (29 de noviembre de 2026)

Hasta aquí el modelo escribía la pantalla entera y AlfalfaCode la mandaba al final: con una pantalla de un listado,
unos 5–6 s sin nada. Ahora, con el perfil `ui`, la respuesta del turno se pide a trozos y se pinta según llega:

- **Pedirla a trozos.** Sólo en la petición principal del turno y con un cliente que pinta pantallas
  (`TerminalManager.respuesta_parcial`), el runtime manda `stream: true`. Si llega NDJSON (Ollama, o Alfalfa Cloud
  desde su versión con `/api/chat` a trozos), `NativeRuntime._leer_trozos` la junta como si hubiera llegado entera y,
  con cada trozo, pasa el texto que lleva. Si el proveedor no trocea, llega entera, como antes.
- **Sin secretos a medias.** Antes de salir, el texto pasa por `clean` y `mcp.limpiar`, y se guarda el final que
  podría ser el principio de un secreto (`corte_seguro`, y siempre 48 caracteres): un secreto partido entre dos
  trozos no sale, aunque mida miles de caracteres.
- **Al cliente.** `Traductor.parcial` abre el mensaje y manda el texto de antes de la pantalla como `message_delta` de
  texto y la primera valla de PACAI UI Lang nodo a nodo (`Flujo.alimentar`), como `patch` de su vista con la revisión
  siempre creciendo. Lo demás espera a la respuesta final: otras vallas, el JSON, una respuesta entera en UI Lang sin
  valla, el cambio de una vista que ya existe (sale de una vez; hasta el 2 de diciembre de 2026 un cambio que escribía
  `root` vaciaba la pantalla mientras llegaba) y el texto de después. La respuesta final cierra **el mismo mensaje**, sin repetir el texto que ya salió, con
  la foto (`replace`) de cada vista en una revisión mayor: lo que queda es siempre la pantalla exacta.
- **Si se descarta** (reintento, corte por longitud, «Redirigir», un error, una respuesta vacía o repetida, una síntesis
  anticipada de la lluvia de ideas o el cierre del turno), `cerrar_parcial` cierra el mensaje y deja cada vista como
  estaba (una nueva, vacía), con una revisión mayor, y avisa con `alfalfa.partial_discarded`.
- **Clientes.** La web de `docs/demos/pacai-ui` pinta cada `patch` al llegar. La app de Mac también, desde el
  30 de noviembre de 2026: `PacaiClient` pasa cada `message_delta` de la ejecución principal como
  `partialMessage` (el texto hasta ahora y los `patch` de ese trozo) y la conversación (`Timeline`) los pinta en
  su sitio. El evento del `message_end` lleva el id del mensaje (`id_mensaje`) y sustituye lo pintado en vez de
  añadir otra respuesta; una pantalla con `placement=latest` baja una sola vez por mensaje. Con
  `alfalfa.partial_discarded`, la app quita el texto y las pantallas nuevas de ese mensaje (antes la respuesta
  descartada se quedaba en el chat). Un subagente no sale a trozos.

Medido con un modelo falso que escribe unos 12 caracteres cada 60 ms (una pantalla de tres restaurantes de ~1 KB): la
frase sale a los ~1,8 s y las tarjetas van apareciendo una a una hasta los ~8 s, en vez de todo a la vez al final.

### 10.6 La valla con asteriscos, y todas las vallas a trozos (30 de noviembre de 2026)

El modelo a veces abre el bloque con una valla de asteriscos:

````text
***pacai-ui-lang view=b5_plant
root Stack direction=vertical gap=medium > …
…
```
````

7. **`***` vale como valla** junto a ```` ``` ````, `~~~` y `:::`, sólo pegada al nombre del perfil (`***pacai-ui`,
   `***pacai-ui-lang`). El bloque se cierra con `***` o con ```` ``` ```` solos en su línea.
   - Un `***` suelto (línea horizontal) o en una frase (negrita con cursiva) sigue siendo texto, y una respuesta en
     UI Lang sin valla que lo lleve dentro de un texto se sigue leyendo como bloque.
8. **A trozos (§10.5), cualquier valla del perfil se pinta mientras llega**, con las mismas reglas que `partir`:
   ```` ``` ````, `~~~`, `:::` o `***`, al principio de la línea o detrás de una frase (`ui.primera_valla` y
   `ui.fin_del_bloque`). Antes sólo ```` ``` ```` al principio de la línea: con otra marca, o a media línea, el bloque
   salía línea a línea como texto, y el final, que no repite lo que ya salió, dejaba la pantalla escrita en el chat
   además de dibujada.
   - El texto sale sólo hasta la valla. Una línea a medias que lleva o acaba en una marca (`` ` ``, `~`, `:`, `*`)
     espera a llegar entera, y la última línea a medias de un bloque que puede ser su cierre no se le da al `Flujo`.
   - En las 2624 respuestas guardadas de UI Lang y del JSON, `primera_valla` encuentra la misma valla que `partir`.
     Pasadas a trozos de 7 caracteres, las 1449 altas de UI Lang dan el mismo final que sin trozos, 1300 se pintan a
     trozos y ninguna deja la valla en el texto (las 5 que la nombran son prosa del modelo, igual sin trozos).
   - Lo que usan los modelos en esas respuestas: ```` ``` ```` al principio de la línea en el 98,3 %, a media línea
     en el 0,8 % (20), sin valla en el 0,9 % (23) y `***` una vez. `~~~` y `:::` no han salido nunca.


### 10.7 Nombres de acción y de campo con tildes, también en PACAI UI Lang (30 de noviembre de 2026)

En JSON el motor ya pasaba a ASCII los nombres de las acciones (`send`, las claves de `with` y de `set`) y el `name`
de los campos (`ui._normalizar_nodo`). En PACAI UI Lang la línea se validaba antes, así que un botón con
`@press={"send":"añadir_gasto"}` se perdía entero (`is not valid under any of the given schemas`).

- Ahora `nodo_de` hace lo mismo que el JSON (`ui.eventos_en_ascii` y `ui.ascii_de`): `añadir_gasto` → `anadir_gasto`,
  `name=descripción` → `descripcion`, y el `with` que lo lee igual. Los textos que se ven no se tocan.
- En un alta queda en las reparaciones (`añadir_gasto → anadir_gasto: los nombres van en a-z, 0-9 y _.`). En un
  cambio se pasa sin aviso, como en JSON.
- El mismo nodo escrito en JSON y en UI Lang da el mismo `pacai.ui/1`
  (`test_nombres_de_accion_y_de_campo_con_tildes_se_leen_en_ascii_como_en_json`).

### 10.8 Dejar un nodo y borrarlo en el mismo cambio se rechaza (2 de diciembre de 2026)

Al pedir que se quitara un panel, un modelo contestó con la lista de hijos que debía quedar y, debajo, la baja de esos
mismos hijos:

```text
root Stack direction=vertical gap=medium > filtros,cifras,fuente
-filtros
-cifras
-fuente
```

El motor hacía caso a las bajas sin avisar y la pantalla se quedaba en `root`.

- `root` ya quitaba `p_bajo` al dejarlo fuera de la lista: esa lista era la final. Ahora, si la línea nueva de un padre
  **deja fuera algún hijo** (y no lo mueve a otro nodo escrito en el bloque), borrar con `-id` uno de los que conserva
  rechaza el cambio entero y la pantalla se queda como estaba. El error nombra el nodo y el padre, para que el modelo
  elija. El motor no adivina cuál de las dos cosas quería.
- Sigue valiendo reescribir al padre con todos sus hijos y borrar uno con `-id` (`root … > fuente,cifras,filtros,p_bajo`
  y `-p_bajo`), borrar sin escribir al padre, borrar un hijo que su línea ya deja fuera, y borrar y reescribir un nodo
  (gana la última línea, §10.3).
- Pruebas: `test_dejar_un_nodo_y_borrarlo_en_el_mismo_cambio_se_rechaza` y
  `test_borrar_un_nodo_que_el_padre_no_deja_sigue_valiendo`.

### 10.9 Un cambio no deja un nodo en dos sitios ni dentro de sí mismo (2 de diciembre de 2026)

Con `x` dentro de `a`, el cambio `b Card "B" > x` se aceptaba y dejaba `x` en los dos, aunque en una pantalla nueva eso es
un error. También se aceptaba meter un nodo dentro de uno de los que lleva dentro. Pasaba igual en el JSON.

- **Se mueve** si un padre escrito lo estrena y los que lo tenían no están en el bloque: sale de ellos, van también en el
  `patch` y queda en las reparaciones. El modelo ha escrito un solo sitio y un árbol no admite más.
- **Se rechaza el bloque** si lo nombran dos padres escritos y alguno lo estrena (o uno lo repite), y si un nodo escrito
  acaba dentro de sí mismo. La pantalla se queda como estaba. En el JSON también: es la única vez que un cambio suyo se
  rechaza entero, porque aplicar una parte sería elegir por el modelo.
- **No cuenta** un padre que no se dibuja. Un nodo que ya estaba en dos sitios en una pantalla creada con JSON se queda
  así mientras nadie lo estrene: la validez de las pantallas nuevas no cambia.
- Pruebas: `test_un_cambio_que_nombra_un_nodo_en_otro_padre_lo_mueve`,
  `test_un_cambio_que_deja_un_nodo_en_dos_sitios_o_dentro_de_si_mismo_se_rechaza` y
  `test_en_el_json_un_cambio_tampoco_deja_un_nodo_en_dos_sitios`.

### 10.10 Pantallas nuevas con sangría (3 de diciembre de 2026)

El lector entiende una pantalla nueva con el árbol en la sangría, sin listas `>`. **El prompt no cambia**: sigue
enseñando `>`. Es el primer paso para enseñarla después, si las medidas lo confirman.

- **Cómo se lee.** Una línea cuelga de la última con menos sangría que tiene encima. La primera línea marca el margen (el
  bloque entero puede ir sangrado), un tabulador cuenta como dos espacios y un nivel saltado cuenta como uno. Los hijos
  de la sangría van detrás de los de la lista `>`, y un id que nombra la lista de algún nodo va donde dice la lista. Sin
  sangría, todo es como antes.
- **La sangría llega al lector.** `partir` y la pantalla sin valla guardaban cada línea con `strip()`; ahora sólo se
  quita el final.
- **Errores.** Un hijo debajo de un nodo que no admite hijos es un error de esa línea, y lo que va debajo de una línea
  rechazada cuelga de ella (no se ve ni sube a su abuelo ni a un `root` nuevo).
- **Tolerancias**, anotadas en las reparaciones: una línea al margen después de `root` cuelga de `root` si el bloque usa
  la sangría, y un hijo con el mismo id que el nodo que lo contiene (`nota Form` y debajo `nota Input`) se llama
  `nota_2`. Los demás ids repetidos siguen la regla de la última línea (§10.3), que también decide dónde va el nodo.
- **Streaming.** Cada línea se publica al llegar, colgada de su padre, y la que aún llega también. Partida en cualquier
  punto acaba igual que leída de una vez.
- **Correcciones.** Con sangría, `Flujo.peticion` pide el bloque entero y `reintentar` lo lee desde cero.
- **En un cambio la sangría no cuenta** (`lectura_de_cambio`). Si diría otra cosa que la lectura plana, el bloque se
  rechaza y la pantalla queda igual: leído plano, la línea del padre sin `>` le quitaría los demás hijos. Si sólo repite
  las listas, se lee plano como siempre. Un bloque que empieza por `root` con sangría y sin ninguna lista `>` ni baja es
  la pantalla entera: la sustituye (antes la dejaba con `root` vacío).
- **Medido sin gastar**, sobre 276 respuestas con sangría ya guardadas (46 encargos en inglés, tres modelos, dos veces):
  253 válidas con el lector del motor. Las que faltan para igualar el lector de pruebas son las de `Metric` con un número
  sin comillas, que no está en el catálogo base, y un `kind` distinto de `text` en un `Select`, que sigue siendo error.
- **Pendiente:** enseñar la sangría en el prompt, `Metric` en los clientes, qué hacer con el resto de ids repetidos (hoy
  gana la última línea) y si mezclar sangría y `>` en un cambio debe rechazarse siempre.
- Pruebas: `tests/test_pacai_ui_sangria.py`.

### 10.11 `Metric`, una cifra cualquiera, en los clientes de AlfalfaCode (3 de diciembre de 2026)

El catálogo base no tiene un componente para una cifra suelta («128 tickets», «S/ 248 600»), y los modelos acababan
usando un `Card` con el valor en `detail` o un componente de la app que no venía a cuento. `Metric` (`label`, `value` y
`detail`, todos texto) cubre ese hueco.

- **No entra en el catálogo base.** Este perfil promete doce componentes a quien declara `catalog: "base"`, y la app de
  Mac publicada pinta un hueco con uno que no conoce. Cada cliente lo declara en `components` cuando sabe dibujarlo: la
  app de Mac, la extensión de VS Code y la demo web. Un cliente que no lo declara nunca lo recibe y el modelo no lo ve.
- **Una sola declaración**, `docs/pacai/ejemplos/componente-metric.json`. La demo web la lee; la app de Mac
  (`PacaiClient.metric`) y VS Code (`lib/pacai.js`) llevan una copia, y una prueba de cada uno comprueba que es igual.
  Meterlo después en el catálogo base exigiría otra versión del perfil, porque un componente propio no puede llamarse
  como uno base.
- **Dibujo.** La etiqueta pequeña, la cifra grande y la nota debajo, en un recuadro. En la web y en VS Code lo dibuja
  `ui.js` (el mismo archivo en los dos); en la app, `ScreenNodeView`. Copiado como texto sale en una línea:
  `**Tickets abiertos:** 128 · 12 más que ayer`, igual en `ui.js` y en `ScreenText`.
- **Un número sin comillas donde un componente propio pide texto** (`Metric "Vencidos" value=7`) se lee como el mismo
  texto y queda en las reparaciones, en un alta y en un cambio. Un booleano, una lista o un objeto siguen siendo un
  error. Vale para cualquier componente propio, no sólo `Metric`.
- **El prompt no cambia de forma:** el modelo ve la firma de `Metric` y su ejemplo, como con cualquier componente propio.
- Pruebas: `tests/test_pacai_ui_metric.py`, `ScreenTextTests` y `PacaiClientTests` en la app, y `ui.test.js` y
  `pacai.test.js` en VS Code.

### 10.12 El prompt enseña la sangría, en inglés, y la pantalla va con el mensaje (3 de diciembre de 2026)

El prompt de PACAI UI Lang cambia para todos los modelos. Ahora enseña sólo a crear, con el árbol en la sangría, y va en
inglés. Cómo se cambia una pantalla ya no está en el prompt: va en el mensaje, junto a la pantalla actual.

- **Prompt** (`ui_lang.prompt_sangria`, `Catalogo._manual_lang`). Lleva:
  - cuándo dibujar;
  - la regla de idioma, primero y con un ejemplo con id («proxima Card "Próxima donación", not proxima Card "Next
    donation"»);
  - crear con sangría, sin listas `>`, y las firmas, con «(takes children)» en vez de `> hijos`;
  - un ejemplo de pantalla con sangría (`a_lang_sangria`), con los textos en inglés (`EJEMPLOS_EN`);
  - las acciones y, si el cliente declara `Metric`, una línea sobre cifras.

  Las piezas declarativas y «busca antes de dibujar» siguen como estaban, en español.
- **La pantalla en el mensaje** (`TransportePacai.pantalla_para_el_modelo`). Antes del mensaje del usuario, el motor
  añade otro mensaje con:
  - la última pantalla que cambió, entera y plana (`> hijos`), con una cabecera `Current screen (view=…, rev N)`;
  - las reglas para cambiarla (`ui_lang.pantalla_para_el_modelo`).

  Se añade sólo si esa cabecera no está ya en el historial. Así no se repite mientras la pantalla no cambie, y tras
  compactar vuelve a ir.

  En una acción de pantalla (un botón, un formulario) va la vista de la acción, no la última. La acción va sola en su
  mensaje, sin la pantalla dentro.

  El usuario no ve ese mensaje: el eco y la transcripción llevan sólo lo que escribió. Un subagente no lo recibe.
- **Por qué**, medido en local con GPT-5.6 Luna, GPT-6 Luna y Claude Haiku 5.5 (válidas a la primera, con el motor tal
  cual):
  - **30 encargos en español, dos veces por modelo.** Los dos Luna, 115 de 120 frente a 102 con el prompt anterior.
    Haiku, 55 de 60 frente a 44, medido con el ejemplo de la regla aún sin id. Todas con los textos en español (el
    anterior, 177 de 180).
  - **En inglés.** Con las instrucciones en español, unas 3 de cada 4 pantallas pedidas en inglés salían en español.
  - **La regla de idioma.** Al final del prompt, Haiku escribía una de cada tres pantallas en inglés. Con un ejemplo
    sin id, los Luna copiaban líneas sin id (32 en 120 respuestas, 0 con el id).
  - **20 cambios pedidos por chat, cuatro veces por modelo.** Con la pantalla y las reglas en el mensaje, 237 exactos de
    240. Con las reglas en el prompt y la pantalla sólo en el historial, 214. Cuesta unos 400 tokens más de entrada
    por mensaje en que se adjunta.
- **Vuelta atrás:** `ALFALFA_PACAI_UI_LANG=plano` deja el formato encendido con el prompt anterior (en español, crear y
  cambiar con `> hijos`) y sin la pantalla en el mensaje. `0` y `1` siguen como estaban, y con `1` el prompt es el
  nuevo.
- **No cambia:** el lector (§10.10), los clientes y el protocolo. Las sesiones abiertas pueden tener en el historial
  bloques con `>`, y se siguen leyendo.
- **No medido:** pantallas grandes, donde adjuntar la pantalla cuesta más, y sesiones largas con muchos cambios
  seguidos.
- Pruebas: `tests/test_pacai_ui_prompt_sangria.py`, incluida una sesión `--pacai` de verdad con un modelo falso.

### 10.13 Los fallos más comunes del prompt con sangría (3 de diciembre de 2026)

Con el prompt de §10.12 quedaban cinco fallos repetidos. Salen de las respuestas guardadas de ese prompt y de sus
variantes (tres modelos, encargos en español y cambios por chat).

- **Una línea con sangría sin id** (`    Grid columns=3`), sobre todo con GPT-6 Luna: 4 de 60 respuestas con el prompt
  final, y 32 líneas en 120 respuestas cuando el ejemplo de la regla de idioma no llevaba id. La sangría ya dice de
  quién cuelga, así que el motor (`Flujo._con_id`) le pone uno (`grid_1`, el primero libre) y queda anotado. Sus hijos
  cuelgan de ella. Sin sangría, o si la palabra no es un componente del catálogo, sigue siendo un error.

- **El nombre del componente traducido delante del de verdad** (`riesgo Tabla Table …`, `revisiones Lista List …`), 2
  veces. Lo arregla el motor (`leer_linea` y `nodo_de`): la palabra sobra si no es un componente del catálogo y la
  siguiente sí, y queda anotado. Si la de delante es un componente o la de detrás no lo es (`t Text Hola`), sigue
  siendo «Esperaba clave=valor». Vale en un alta y en un cambio.
- **Un tipo de campo que no existe** (`kind=time`), 2 veces. Lo arregla el motor: `time`, `tel` y `url` se piden como
  `text`, con `HH:MM` o `https://…` de ejemplo si el campo no lo trae, y queda anotado (`KIND_COMO_TEXTO`). Cambia el
  teclado del campo, no lo que se pide. Otro tipo (`password`) sigue siendo un error.
- **`open_url` con `tel:`**, 16 veces, casi todas en un encargo que pide llamar. El protocolo y la app de Mac
  publicada sólo aceptan `https://`, así que no se abre. El prompt lo dice: un teléfono o un correo van como texto.
- **`with` con valores** (`{"send":"ver_trabajo","with":["T-104"]}`), 3 veces. `with` lleva nombres de campos. El
  prompt lo dice, y explica cómo indicar el elemento: una acción propia por botón (`ver_t104`), o una `List` o una
  `Table`, que mandan el elemento.
- **Medido.** Con los tres arreglos del motor, 690 respuestas guardadas pasan de 639 válidas a 655. Con las dos frases
  del prompt, 30 encargos en español, dos veces por modelo, válidas a la primera con el motor nuevo:
  - GPT-5.6 Luna, 59 de 60;
  - GPT-6 Luna, 59 de 60;
  - Claude Haiku 5.5, 56 de 60.

  Sin las frases, los dos Luna sacaban 116 de 120. Los `tel:` bajan de 4 a 2.
- Pruebas: `tests/test_pacai_ui_fallos_comunes.py`.

### 10.14 Piezas que se quedaban fuera de la pantalla (3 de diciembre de 2026)

Con el prompt de §10.12 y el motor de §10.13, en 46 encargos de pantallas de negocio en inglés (dos veces cada uno con
los tres modelos, 276 respuestas), 264 salen válidas a la primera. De los 12 fallos, 6 son piezas que no cuelgan de
`root` o una prop de más en un componente propio. El motor arregla dos causas:

- **El mismo id más adentro de sí mismo** (`mensaje Card`, debajo `formulario Form` y dentro `mensaje Input`), en 4 respuestas,
  sobre todo con los dos Luna. La línea de dentro sustituía a la de fuera, y el `Form` y sus campos se quedaban sin
  padre. Ya se numeraba un hijo con el id de su padre directo (`nota_2`). Ahora vale lo mismo con cualquier nodo que lo
  contiene: el de dentro se llama `mensaje_2` y queda anotado. El campo no cambia de `name`, así que `with` sigue
  valiendo. Un id repetido fuera de su rama sigue la regla de la última línea.
- **`gap` en un componente propio que no lo tiene** (`resumen Grid columns=3 gap=small`), en 2 respuestas. La prop es de
  `Stack` y sólo cambia cómo se ve, pero perdía la pieza con todo lo que lleva dentro. Si el esquema del componente no
  admite más props y no declara `gap`, se ignora y queda anotado. Otra prop de más sigue siendo un error.
- **Medido.** Las mismas 276 respuestas pasan de 264 válidas a 269: GPT-5.6 Luna 92 de 92, GPT-6 Luna 91 de 92 y Claude
  Haiku 5.5 86 de 92. Las 690 respuestas guardadas de §10.13 pasan de 655 a 657, sin perder ninguna.
- Quedan sobre todo fallos de Haiku: `with` como lista de valores, `$` como valor de una cifra y un `mailto:`.
- Pruebas: `tests/test_pacai_ui_piezas_sueltas.py`.

### 10.15 Un panel sin componente (3 de diciembre de 2026)

Claude Haiku 5.5 escribe a veces un panel con su título y sin componente: `p_turno "On shift today"`, con los hijos
debajo. En las respuestas guardadas hay 40 líneas así, todas de Haiku. La línea fallaba («Falta el componente después del
id») y sus hijos se quedaban sin padre. También escribe, 2 veces, el componente detrás del texto: `comida "Comidas" Panel`.

- **El motor lo arregla en un alta** (`Flujo._con_componente`). Una línea que es sólo `id "texto"` se lee como un `Card`
  con ese título, que es el contenedor con título del catálogo base, y sus hijos cuelgan de él. Si detrás del texto va
  un componente del catálogo, se pone delante. Las dos quedan anotadas. Con algo más detrás del texto que no es un
  componente (`boton "Unirse" variant=primary`), sigue siendo un error: no se adivina qué pieza era.
- **Medido**, con las respuestas ya guardadas:
  - con el prompt de hoy, Haiku pasa de 55 a 56 válidas de 60 en 30 encargos en inglés;
  - 690 respuestas de mediciones anteriores pasan de 657 a 659, sin perder ninguna.
- Pruebas: `tests/test_pacai_ui_sin_componente.py`.

### 10.16 Dos frases para Claude Haiku: cifras escritas y nada de `tel:` (4 de diciembre de 2026)

Con el motor de §10.15, los fallos de Haiku que quedaban eran sobre todo dos:
- una cifra de `Metric` escrita como `value=$uvas_hoy`, sin datos detrás: copiaba `$clave` del ejemplo `text=$moneda`;
- un botón con `open_url` a `tel:` o `mailto:`, pese a la frase de §10.13.

El prompt suma dos frases:
- en «Figures», que la cifra va escrita en `value` como texto (`value="1,284"`) y que `$key` sólo lee lo que guarda un
  `Input` o un `Select`;
- en «Actions», que `open_url` nunca lleva `tel:` ni `mailto:`, y que un teléfono o un correo van como texto, no como
  botón.

**Medido**, con el motor de `main` y las instrucciones en inglés:
- **Haiku.** Con las frases ya no escribe ningún `tel:`, `mailto:` ni `$` en una cifra; antes eran 6. En 46 encargos de
  pantallas de negocio (dos veces cada uno) pasa de 86 a 87 válidas de 92. En 30 encargos propios, de 56 a 60 de 60.
- **Los dos Luna**, en los 46 encargos con tres repeticiones: 267 de 276 frente a 271 sin las frases (p 0,38). En la
  repetición medida con los dos prompts a la vez, 89 frente a 88. Sus fallos con las frases no tienen que ver con ellas.

Pruebas: `test_el_prompt_dice_que_with_lleva_campos_y_open_url_solo_https` y `tests/test_pacai_ui_metric.py`.

### 10.17 Las pantallas salen en el idioma del usuario, también en inglés (4 de diciembre de 2026)

La regla de idioma de §10.12 sólo tenía un ejemplo, en español. Con mensajes en inglés, los Luna respondían con la
pantalla en español: en 46 encargos en inglés, GPT-5.6 Luna sólo dibujó 11 en inglés y GPT-6 Luna, 25. Sin esa regla
eran 89 de 92 y 91 de 92. Quien escribiera en inglés podía recibir la pantalla en español.

- **La regla pone los dos idiomas, el español primero y cada uno con su contraste**: «If the user writes in Spanish… not
  "Next donation". If the user writes in English… not "Próxima donación"».
  - Con el ejemplo inglés delante, Haiku volvía a responder en inglés a los mensajes en español: 16 de 30.
  - Sólo con la regla, 25 de 30.
- **El motor añade una línea tras cada mensaje del usuario** (`ui_lang.LINEA_IDIOMA`, `TransportePacai.linea_de_idioma`):
  «(Write the texts of the screen in the language of the message above.)». Va como mensaje aparte, como la pantalla, y
  el usuario no la ve. Sólo con el prompt de sangría y en la sesión principal; con `ALFALFA_PACAI_UI_LANG=plano` no va.
- **`@change` con `send` en un campo se quita** (`nodo_de`), porque `change` sólo admite `set`. Con mensajes en inglés,
  Haiku ponía en un `Select` para filtrar `@change={"send":"filtrar_estado","with":["estado"]}`, y la línea fallaba
  entera: 6 de 46 veces.
- **Medido**, con una repetición y la línea al final del mensaje, que en lo medido decía «of this message»:

  | Pantallas en el idioma del mensaje | GPT-5.6 Luna | GPT-6 Luna | Haiku |
  |---|---|---|---|
  | Inglés, antes | 11/46 | 25/46 | 39/46 |
  | Inglés, ahora | 46/46 | 45/46 | 45/46 |
  | Español, antes | 30/30 | 30/30 | 29/30 |
  | Español, ahora | 30/30 | 30/30 | 29/30 |

  Válidas con el motor de este cambio:
  - en inglés, 44, 46 y 46 de 46;
  - en español, 28, 28 y 29 de 30.

  Las 690 respuestas guardadas pasan de 659 válidas a 660.
- **Sin medir**: la línea tal como va en el producto, como mensaje aparte («the message above»), y su efecto en una
  conversación sin pantallas.
- Pruebas: `tests/test_pacai_ui_prompt_sangria.py` y `tests/test_pacai_ui_fallos_comunes.py`.

### 10.18 Filtrar una `Table` o una `List` por el estado (4 de diciembre de 2026)

Un filtro o un buscador sin efecto era el fallo de calidad más común. El juez lo anotaba en unas 37 de cada 136
pantallas, con una nota media de 3,5 sobre 5. El modelo ponía un `Select` de prioridad, pero no tenía forma de decirle a
la tabla que enseñara sólo esas filas.

- **Dos props, sólo datos**:
  - `filter={"$":"prio","key":"priority"}` en `Table`: se ven las filas cuya columna `priority` vale lo que guarda
    `prio`, o la etiqueta de esa opción en el `Select` de `name` `prio`. Sin nada elegido (vacío, `null` o lista vacía)
    se ven todas; con un `Select` múltiple, las que valen cualquiera de las elegidas.
  - `search={"$":"q"}` en `Table` y `List`: se ven las filas que contienen el texto de `q` en alguna columna (en una
    `List`, en `title` o `subtitle`).
- **Se compara** en NFC, sin mayúsculas y sin espacios en los bordes: con `high` en el `Select` se ven las filas
  `High`. Los enteros, sin decimales.
- **Un `Select` sin elegir enseña su primera opción.** El prompt pide que el `Select` del filtro empiece por
  `{"value":"","label":"All"}`, que deja ver todas las filas.
- **El motor** (`ui_lang._filtro_que_vale`) quita y anota lo que no se puede leer, sin perder la tabla:
  - un `filter` cuya `key` no es una columna;
  - un `filter` mal escrito;
  - un `filter` en una `List`;
  - un `search` que no lee el estado.

  Las claves pasan a ASCII, como `name`.
- **Los valores del filtro casan con las filas** (`ui_lang.filtros_que_casan`, con la pantalla nueva ya entera):
  - Una opción «todas» (`All…`, `Any`, `Todas`) cuyo valor no está en la columna pasa a valor vacío, que deja ver todas
    las filas. Los modelos escribían `{"value":"all","label":"All regions"}`, y al elegirla no se veía ninguna fila.
  - Si el `Select` del filtro comparte `name` con un campo de un `Form`, el del filtro pasa a `<name>_filtro`, también
    en `filter` y `search`.
  - Sólo mira filas escritas en la pantalla, no las que vienen del estado, y no actúa en los cambios.
  - Sobre las respuestas guardadas de 46 encargos en inglés cambia 24 pantallas de 182, 16 de ellas de GPT-5.6 Luna. En
    esas pantallas, la nota del juez sube 0,31 con GPT-5.6 Luna, 0,5 con Haiku y se queda igual con GPT-6 Luna.
- **La referencia** es `ui.filas_visibles`. La web y VS Code (`filasVisibles` en `ui.js`) y la app de Mac
  (`ScreenNode.visibleRows`) pasan los mismos vectores: `tests/conformidad/pacai-ui-filtro.json`. En la web, un `Input`
  o un `Select` del que filtra una tabla vuelve a dibujar la pantalla al cambiar. La copia en texto enseña sólo las
  filas que se ven.
- **Sin resultados.** Si la tabla o la lista tiene filas y el filtro o el buscador no deja ver ninguna, el cliente
  dice «Sin resultados»: debajo de la cabecera en una `Table` y en lugar de los elementos en una `List`. La copia en
  texto también lo dice (`*Sin resultados*`). Una tabla que ya venía sin filas no lo dice.
- **Medido** con los 46 encargos en inglés, una repetición y los tres modelos, con la línea del prompt sin la frase de
  «All»:
  - Las pantallas válidas se mantienen: 45, 45 y 46 de 46.
  - Usan `filter` en 6 a 10 pantallas por modelo y `search` en 3 a 5.
  - El juez de calidad sólo entiende el filtro si se le explica. Con esa frase, la nota media sube de 3,88 a 3,98 y bajan
    las pantallas con un filtro sin efecto, de 73 a 67 de 136.
- Pruebas: `tests/test_pacai_ui_filtro.py` y, en la app, `ScreenFilterTests`.

### 10.19 Datos que no se repiten, cifras que cuadran y opciones como en las filas (4 de diciembre de 2026)

Con un juez más exigente (GPT-6.2 Sol, en esfuerzo medio), lo que más restaba a las pantallas era:
- un dato repetido (el estado en una `Card` y otra vez en un `Text`);
- cifras que no cuadran entre sí (un total que no suma, un porcentaje mal calculado);
- enlaces a `example.com`;
- opciones de un filtro escritas distinto que las filas.

- **Una línea más en el prompt** (`ui.contenido`), detrás de la del filtro: cada dato una vez, que las cifras cuadren
  («5 of 128 shown» si se enseñan menos filas de las que dice el total), los valores del filtro como los de la columna y
  ningún enlace inventado. Sólo nombra `Metric` si el catálogo lo tiene.
- **El motor escribe las opciones del filtro como en las filas** (`ui_lang.filtros_que_casan`). Una opción que ya casa
  sin mayúsculas o por su etiqueta (`{"value":"high","label":"High priority"}` con filas `High`) pasa a llevar el texto
  exacto de la fila. El filtro ya la encontraba, pero quien lee la pantalla veía dos textos distintos.
- **Medido** con GPT-5.6 Luna, los 46 encargos en inglés y dos repeticiones, juzgado por GPT-6.2 Sol a ciegas frente a
  las mismas pantallas de otro formato:
  - con la línea del prompt, la nota media sube de 3,98 a 4,08, y las pantallas con nota 4 o 5 pasan de 62 a 66 de 92;
  - con la reparación de las opciones, sube a 4,12. Las 13 pantallas que cambia suben 0,62 de media (8 suben, ninguna
    baja); las demás se quedan igual.
  - Válidas: 90 de 92, antes 91.
- Pruebas: `tests/test_pacai_ui_filtro.py`.

### 10.20 `si` en el protocolo base: un selector que cambia lo que se ve (4 de diciembre de 2026)

Con el juez exigente, el fallo más común que quedaba era un selector de mes, trimestre, periodo o región que no cambia
nada: lo que hay que cambiar son cifras y gráficos, no las filas de una tabla. `si`, que vivía en el prototipo de
piezas, pasa al protocolo base.

- **`si={"$":"k","es":"v"}`** en cualquier nodo: el nodo, con sus hijos, sólo se ve mientras el `Select` de `name` k
  guarda v. Se compara en NFC. El modelo hace un `Stack` por opción, cada uno con sus cifras.
- **El motor** (`ui_lang.si_que_vale`, con la pantalla nueva ya entera; con piezas sigue la comprobación estricta de
  antes):
  - un `es` que casa sin mayúsculas o por la etiqueta pasa a llevar el valor exacto de la opción;
  - un `si` que no lee ningún `Select`, o cuyo valor no es una opción, se quita y el nodo se ve siempre, para no
    esconderlo para siempre.
- **El estado inicial** (`ui_lang.estado_de_si`): un `Select` del que depende un `si` empieza en su primera opción (o
  vacío si es `required`), en el `state` del alta o del cambio. Sin eso, la app y la web empezaban sin valor y no se
  veía ningún panel. Un valor que ya está en el estado no se toca.
- **Los clientes:**
  - la web y VS Code (`esVisible` en `ui.js`) lo aplican ya sin el flag de piezas, y un `Select` del que depende un
    `si` vuelve a dibujar la pantalla al cambiar;
  - la app de Mac (`ScreenNode.isVisible`) no dibuja el nodo ni lo copia en texto, y un campo obligatorio escondido no
    bloquea el formulario.
- **En el prompt**, una línea detrás de la del filtro: «Views: si=… For a month, quarter, period or region selector,
  give each option its own Stack with si and that option's figures».
- **El piloto posicional** (`scripts/openui_lang.py`) pone `si` el último en las firmas, para no mover los
  argumentos de antes.
- **Medido** con GPT-5.6 Luna, 46 encargos en inglés y dos repeticiones, con GPT-6.2 Sol de juez (sabiendo qué hace
  `si`):
  - la nota media pasa de 4,07 a 4,13, frente a 4,07 de la otra referencia;
  - el modelo usa `si` en 8 de 92 pantallas. En las que lo usa, la nota sube unos 0,7 (de 4 a 5 y de 3 a 5 en el
    presupuesto, de 2 a 4 en las finanzas);
  - válidas: 89 de 92, antes 90. Los fallos no tienen que ver con `si`.
  - Todavía quedan muchos selectores de periodo sin conectar: el modelo no usa `si` siempre que podría.
- Pruebas: `tests/test_pacai_ui_si.py` y, en la app, `ScreenVisibilityTests`.

### 10.21 El título de una tabla y lo sangrado bajo una pieza sin hijos (4 de diciembre de 2026)

Las 3 pantallas de GPT-5.6 Luna que no valían en §10.20 fallaban por dos formas de escribir que el motor rechazaba:

- **Un título en una tabla o una lista** (`best_sellers Table "Best-selling items" columns=…`). `Table`, `List` y
  `Chart` no tienen título, así que la línea fallaba («Table no tiene texto posicional») y la pieza se perdía. En los
  datos guardados hay 18 tablas y 1 lista así.
  - **El motor lo arregla en un alta** (`Flujo._titulo_encima`): el texto va encima, como un `Text` con
    `style=subtitle` llamado `<id>_titulo`, dentro del mismo padre. Si la tabla lleva `si`, el título también, para
    que se vea y se esconda con ella.
  - **Si no hay dónde ponerlo** (sin padre por la sangría, en `root` o en un padre que nombra la tabla en su lista
    `>`), el texto se quita. Las dos quedan anotadas. Otro componente sin texto posicional (`Stack "Resumen"`) sigue
    siendo un error.
- **Una línea sangrada debajo de una pieza que no admite hijos**, como un `Select` debajo de `filters Filters` o
  algo debajo de una `Metric` o un `Text`. La línea fallaba («va más adentro que filters, pero Filters no admite
  hijos»).
  - **El motor la cuelga del primer nodo de encima que la admite**, detrás de esa pieza (`Flujo._padre_que_admite`),
    y lo anota. Lo que va sangrado debajo de ella sigue colgando de ella.
  - Un contenedor que rechaza a ese hijo sigue siendo un error.
- **Medido** con las respuestas ya guardadas, sin pedir nada nuevo:
  - GPT-5.6 Luna en §10.20: 92 de 92 válidas, antes 89;
  - 4364 respuestas de mediciones anteriores pasan de 4158 a 4166 válidas, sin perder ninguna.
- Pruebas: `tests/test_pacai_ui_titulo_encima.py`.
