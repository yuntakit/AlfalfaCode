"""Aprobaciones «para esta sesión», como `ReviewDecision::ApprovedForSession` de Codex.

Codex (codex-rs/core/src/tools/sandboxing.rs, `with_cached_approval`) guarda la
decisión por una clave serializada con la orden exacta, la carpeta y los permisos
de sandbox que concede; si todas las claves de una petición ya están aprobadas
para la sesión, no vuelve a preguntar. Aquí igual:

- Una orden: argv exacto, carpeta y si sale del sandbox o pide red. Aprobar el
  reintento sin sandbox de una orden guarda la clave «sin sandbox»: la próxima vez
  esa misma orden sale del sandbox directamente, sin el intento que iba a fallar.
- Una edición (modo Manual): una clave por archivo; aprobar una edición para la
  sesión deja editar esos archivos sin preguntar otra vez.
- No se guarda nunca lo peligroso (rm -rf, sudo…) ni lo que una regla del
  usuario manda preguntar siempre.

La lista vive en la tarea (`aprobadas_en_sesion`), así que dura lo que la sesión,
también si se cierra la app y se retoma; una bifurcación empieza sin ella. Guarda
la huella sha256 de cada clave, no la clave: una orden aprobada con la contraseña
dentro (`PGPASSWORD=… psql`) no queda escrita en task.json. Las sesiones de
antes guardaban la clave entera: se siguen reconociendo y pasan a huella en
cuanto se aprueba otra cosa.
"""
from __future__ import annotations

import hashlib
import json
import os
import time

CAMPO = 'aprobadas_en_sesion'
MAXIMO = 200
# Lo que devuelve la aprobación cuando el usuario eligió «en esta sesión».
SESION = 'sesion'


def _normal(ruta):
    """`server`, `server/` y `./server` son la misma carpeta; `./src/mod.py` y `src/mod.py`, el
    mismo archivo. Antes la clave guardaba el texto tal cual y lo aprobado no volvía a valer."""
    return os.path.normpath(ruta) if isinstance(ruta, str) and ruta else ruta


def clave_de_orden(argv, cwd=None, sin_sandbox=False, red=False, guion=None):
    """Sin sandbox ya hay red: la clave no la distingue. `guion`: la SHA-256 del script que ejecuta, si ejecuta
    uno: con otro contenido es otra clave y se vuelve a preguntar (permisos/guiones.py)."""
    carpeta = _normal(cwd) if isinstance(cwd, str) and cwd not in ('', '.') else '.'
    return json.dumps(['orden', [str(a) for a in argv], carpeta, bool(sin_sandbox), bool(red) and not sin_sandbox]
                      + ([['guion', guion]] if guion else []), ensure_ascii=False, separators=(',', ':'))


def claves_de_edicion(rutas):
    return [json.dumps(['edicion', _normal(str(r))], ensure_ascii=False, separators=(',', ':')) for r in rutas]


PREFIJO = 'sha256:'


def huella(clave):
    return PREFIJO + hashlib.sha256(clave.encode('utf-8', 'surrogatepass')).hexdigest()


def aprobadas(task, claves, *, registrar=True):
    """Todas las claves están aprobadas para la sesión (ninguna clave: no)."""
    guardadas = task.get(CAMPO) if isinstance(task, dict) else None
    aprobada = (bool(claves) and isinstance(guardadas, list)
                and all(huella(c) in guardadas or c in guardadas for c in claves))
    if aprobada and registrar:
        from ..auditoria_equipo import permiso_sesion
        permiso_sesion('permiso_reutilizado', task, claves)
    return aprobada


# Lo concedido en este encargo, para enseñarlo y poder quitarlo: sin la orden entera (puede llevar una clave).
VISIBLES = 'permisos_encargo'


def anotar(task, tipo, texto, **datos):
    """Una fila visible de lo concedido: `id` para quitarla, `tipo` (orden, guion o prefijo) y `texto`."""
    filas = task.get(VISIBLES)
    if not isinstance(filas, list):
        filas = task[VISIBLES] = []
    ident = hashlib.sha256((tipo + json.dumps([texto, datos], sort_keys=True)).encode()).hexdigest()[:12]
    filas[:] = [f for f in filas if f.get('id') != ident] + [
        dict(datos, id=ident, tipo=tipo, texto=texto[:300], desde=time.time())]
    del filas[:-MAXIMO]
    return ident


def tarea_visible(runtime):
    """La de la sesión: lo que se concede a un subagente se ve y se quita en el mismo sitio."""
    return getattr(getattr(runtime.manager, '_padre', None), 'task', None) or runtime.task


def visibles(task):
    filas = task.get(VISIBLES)
    return [{k: v for k, v in f.items() if k != 'huella'} for f in filas if isinstance(f, dict)] \
        if isinstance(filas, list) else []


def quitar(task, ident, otras=()):
    """Quita lo concedido con ese id y devuelve su fila; ValueError si no está. Desde ahí se vuelve a preguntar.
    `otras`: las tareas de los subagentes, que guardan sus propias aprobaciones."""
    filas = task.get(VISIBLES)
    fila = next((f for f in filas if isinstance(f, dict) and f.get('id') == ident), None) \
        if isinstance(filas, list) else None
    if fila is None:
        raise ValueError('No hay ningún permiso ' + str(ident)[:40] + ' en este encargo.')
    filas.remove(fila)
    for una in (task, *otras):
        guardadas = una.get(CAMPO)
        if fila.get('huella') and isinstance(guardadas, list):
            guardadas[:] = [g for g in guardadas if g != fila['huella']]
    return fila


def recordar(task, claves):
    guardadas = task.get(CAMPO)
    if not isinstance(guardadas, list):
        guardadas = task[CAMPO] = []
    # Las de una sesión de antes, con la clave entera, pasan a huella.
    guardadas[:] = list(dict.fromkeys(g if not isinstance(g, str) or g.startswith(PREFIJO) else huella(g)
                                      for g in guardadas))
    for c in claves:
        if huella(c) not in guardadas:
            guardadas.append(huella(c))
    del guardadas[:-MAXIMO]
    from ..auditoria_equipo import permiso_sesion
    permiso_sesion('permiso_guardado', task, claves)
