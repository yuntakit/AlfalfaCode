"""La lista de tareas de Claude Code como el plan de AlfalfaCode (`update_plan`).

Así la app enseña sus pasos y su recorrido igual que los de los demás motores. Claude Code la lleva de dos maneras:
`TodoWrite` manda la lista entera cada vez; `TaskCreate` y `TaskUpdate`, una tarea cada vez y con su número.
"""
from __future__ import annotations

import re

DE_TAREAS = ('TodoWrite', 'TaskCreate', 'TaskUpdate')
_ESTADOS = ('pending', 'in_progress', 'completed')
_CREADA = re.compile(r'Task #(\S+) created')
_MAXIMO = 100


class Tareas:
    """Las tareas que lleva la conversación. `lista` se guarda con la sesión: al reanudarla, Claude Code sólo manda
    lo que cambia."""

    def __init__(self, lista=None):
        self.lista = [t for t in lista or [] if isinstance(t, dict) and t.get('step')]

    def apuntar(self, nombre, entrada, salida=''):
        """La llamada `nombre` salió bien. Devuelve el plan que queda, o None si no hay tareas."""
        e = entrada if isinstance(entrada, dict) else {}
        if nombre == 'TodoWrite':
            self.lista = [self._tarea(t.get('content'), t.get('status')) for t in e.get('todos') or []
                          if isinstance(t, dict) and str(t.get('content') or '').strip()]
        elif nombre == 'TaskCreate':
            creada = _CREADA.search(str(salida or ''))
            if creada and str(e.get('subject') or '').strip():
                self.lista.append(self._tarea(e['subject'], 'pending', creada[1]))
        elif nombre == 'TaskUpdate':
            self._cambiar(str(e.get('taskId') or ''), e)
        self.lista = self.lista[-_MAXIMO:]
        return self.pasos()

    def pasos(self):
        """Como mucho un paso en curso, que es lo que admite el plan: con varias tareas abiertas, la última."""
        abiertas = [t for t in self.lista if t['status'] == 'in_progress']
        ultima = max(abiertas, key=lambda t: t.get('orden', 0), default=None)
        return [{'step': t['step'], 'status': 'pending' if t in abiertas and t is not ultima else t['status']}
                for t in self.lista] or None

    def _cambiar(self, ident, e):
        tarea = next((t for t in self.lista if t.get('id') == ident), None)
        if tarea is None:
            return
        if e.get('status') == 'deleted':
            self.lista.remove(tarea)
            return
        if str(e.get('subject') or '').strip():
            tarea['step'] = str(e['subject']).strip()[:300]
        if e.get('status') in _ESTADOS:
            tarea.update(status=e['status'], orden=max((t.get('orden', 0) for t in self.lista), default=0) + 1)

    @staticmethod
    def _tarea(texto, estado, ident=None):
        return {'step': str(texto).strip()[:300], 'status': estado if estado in _ESTADOS else 'pending',
                **({'id': ident} if ident else {})}
