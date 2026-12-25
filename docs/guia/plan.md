# Plan del agente y recorrido

Como en Codex y Claude Code, el agente lleva una lista de tareas con `update_plan`
(pasos `pending`, `in_progress` o `completed`, y una `explanation` opcional). En una
sesión de Claude Code, sus propias tareas son el plan.

Con más de un paso, la app de Mac enseña el recorrido: los pasos en el orden en que
pasaron de verdad, no en el que estaban previstos. Vale también para las sesiones
guardadas. Con uno solo, enseña el plan bajo la conversación mientras trabaja o le
queda algo; si escribes mientras tanto, se queda como «Plan de antes de tu último
mensaje» hasta que el agente mande otro.

## La miga de pan

Encima de la conversación van los pasos que ha dado y, al final, dónde está. El punto
dice cómo quedó cada uno: verde, hecho; ámbar, a medias; un aro, en curso. Los que no
caben se juntan en «3 pasos más», y «quedan 2» son los que aún no ha empezado.

Al pulsar un paso, la conversación va a donde empieza y su título se ilumina un
momento. Debajo de cada título está lo que hizo y, si lo contó, a qué llegó.

## El canvas

El botón de la derecha de la miga de pan, o ⌥⌘R, cambia la conversación por un canvas
con una tarjeta por paso: a qué llegó, cuánto tardó, sus acciones, sus fallos y las
líneas que cambió en el proyecto.

- **Volvió atrás**: una flecha ámbar va del paso en el que estaba al que retomó. También
  sale si vuelve a cambiar un archivo que había dejado en un paso anterior: «volvió a
  carrito.py». Un paso que se reabre es la misma tarjeta.
- **Paso añadido** (⊕): no estaba en el plan.
- **Plan nuevo**: empieza otra fila y dice por qué, si fue por tu mensaje o porque se
  compactó el contexto. Lo que quedó sin acabar del anterior está a medias.
- Los pasos por hacer van con el borde a trazos.

Se mueve con dos dedos y se acerca pellizcando. «Ajustar» lo enseña entero, y así sigue
aunque abras el panel o el agente añada pasos; el porcentaje vuelve al tamaño normal. Si
el agente pide permiso con el canvas abierto, un aviso lleva a su tarjeta.

## Un paso por dentro

Al pulsar una tarjeta, el panel de la derecha enseña su detalle; sin ninguna elegida,
el de toda la sesión.

- **Conclusión** y notas: lo que contó el agente, con su hora, y por qué añadió el
  paso o cambió de plan.
- **Cambios**: las líneas de cada archivo, comparando cómo estaba al empezar el paso y
  cómo quedó al acabarlo. Dice también si al final de la sesión volvió a estar igual.
  Los guiones que el agente escribe para él van aparte, en «Temporales».
- **Fallos**: qué intentaba, el motivo y si después salió bien.
- **Órdenes y pruebas**, con su salida; **Imágenes** que miró o creó, y **Subagentes**.
- **Tiempo**: pensando, con órdenes, esperando… Lo que esperó tu permiso no cuenta.

«Ir a ese momento» vuelve a la conversación, donde empieza ese paso.

Que `grep` no encuentre nada o que `diff` vea diferencias no es un fallo, ni aquí ni en
la conversación. Tampoco una orden que detuvo el propio agente.

## Para otros clientes

- `--stdio` manda el plan en el evento `plan`
  (`{"pasos":[{"paso":"…","estado":"in_progress"}],"explicacion":"…"}`), también al
  reanudar una sesión.
- El fin de `update_plan` lleva en `herramienta.totales` lo gastado en la sesión hasta
  ahí (`tokens` y `coste`, en dólares). La diferencia entre dos es lo que costó el paso.
- Cuando un paso termina, un evento con `hito` trae el `paso`, la `explicacion` y el
  `pendiente` que sigue.
- El motor guarda cada versión de lo que edita en `native/<id>/before-<sha256>`, la de
  antes y la de después. Las sesiones anteriores sólo tienen la de antes, y algún
  archivo sale «sin guardar qué líneas».
