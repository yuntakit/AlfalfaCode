# La primera vez, sin claves

Escribe el encargo y envíalo. Si aún no hay con qué hacerlo, la app pregunta **quién lo
hace** y lo manda en cuanto eliges: lo escrito no se pierde. Si falta la carpeta, la
pide antes. Primero sale lo que ya está listo en el Mac:

| Opción | Qué hace falta |
|---|---|
| Claude Code | Nada, si ya usas su CLI con tu cuenta. Si no has iniciado sesión, te lleva a hacerlo ([guía](claude-code.md)) |
| Ollama | Un modelo descargado, o tu cuenta para los de su nube. Si está cerrado, lo abre |
| Plan de ChatGPT | Autorizarlo en el navegador. Gasta de tu plan |
| Gratis con OpenRouter | Autorizarlo en el navegador. Puede usar tus datos para entrenar |
| La clave de un proveedor | Guardarla. La primera que guardas queda por defecto |

Lo que elijas queda para los encargos siguientes, y en cada uno puedes usar otro modelo.
La misma lista está en **Nuevo encargo** y en **Ayuda → Primeros pasos**, una guía que
también prueba un encargo de solo lectura en la carpeta que elijas y configura la
generación de imágenes.

En la terminal, `alfalfa "encargo"` pregunta lo mismo y sigue con el encargo: primero, si
quieres empezar con Claude Code cuando ya está listo; después, si conectas OpenRouter. Hay
que contestar «s»: Enter es que no. `alfalfa --first-run [--json]` enseña con qué puedes
empezar.

## Gratis, con OpenRouter

OpenRouter se conecta con un clic, sin pegar ninguna clave:

```bash
alfalfa --connect openrouter
```

En la app, el botón está en esa lista y en la hoja que pide la clave de OpenRouter. Esto
es lo que pasa:

1. Se abre OpenRouter en el navegador, donde entras o creas tu cuenta gratis y
   autorizas AlfalfaCode (OAuth con PKCE).
2. La vuelta llega a un servidor efímero en `localhost`. Sólo acepta la que trae
   el `state` correcto, y cualquier otra no corta la espera.
3. La clave se guarda cifrada sin que la veas.
4. Si no había ningún proveedor, queda como modelo por defecto un gratis probado
   con herramientas: Nemotron 3.5 Super VL. Lo eliges tú, después de ver el aviso
   de datos.

Si ya tenías un proveedor, `--connect` sólo guarda la clave; con `--make-default` pasa
además a ser el de las sesiones nuevas. `--key-only`, que es lo que usa la hoja de la
clave de la app, nunca cambia ni el proveedor ni el modelo por defecto. Un modelo gratis
nunca se elige por su cuenta: con OpenRouter por defecto y sin modelo elegido,
`alfalfa "encargo"` pide `--model`.

Los demás proveedores con modelos gratis (ver [Catálogo, coste y presupuesto](catalogo.md))
dicen dónde se saca su clave gratis (`alfalfa --save-key nvidia`).

## Si el encargo falla

Cuando el proveedor no responde o falta iniciar sesión, la tarjeta del fallo ofrece el paso
que lo arregla, como **Abrir Ollama y reintentar** o **Iniciar sesión en Claude Code…**. Con
**Usar otro modelo**, otro sigue en la misma sesión.

Si el fallo llegó antes de que el modelo leyera tu mensaje, lo recibe junto con el siguiente,
también si cambias de modelo. No vuelve lo que tú detuviste ni lo que bloqueó un hook.

Para ver la primera vez en un Mac que ya tiene claves, usa `ALFALFA_FORZAR_PRIMERA_VEZ=1`.

Las sesiones, reglas, complementos y hooks del usuario viven en `$ALFALFA_HOME`
(por defecto `~/.alfalfa`).
