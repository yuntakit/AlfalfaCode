"""Claude Code como motor de una sesión: la CLI oficial que el usuario tiene instalada, con su cuenta.

No es un proveedor de inferencia como los demás: no hay una API que traducir. Una sesión con un modelo
`claude-code/…` la lleva `alfalfa.claude_code.ClaudeCodeRuntime`, que lanza la CLI. AlfalfaCode no
modifica el programa ni lee, guarda o reenvía sus credenciales: el inicio de sesión es de Claude Code.
"""
from __future__ import annotations

import json
import os
import shutil
import subprocess
from pathlib import Path

from . import ErrorDeProveedor, Proveedor

ID = 'claude-code'
PREFIJO = ID + '/'
NOMBRE = 'Claude Code'
ESPERA_ESTADO = 5
# Los alias de la CLI: siguen al modelo más nuevo de cada familia. `default` deja elegir a Claude Code.
MODELOS = {'default': 'Predeterminado', 'fable': 'Fable', 'opus': 'Opus', 'sonnet': 'Sonnet', 'haiku': 'Haiku'}
ESFUERZOS = ('low', 'medium', 'high', 'xhigh', 'max')
INSTALAR = 'https://code.claude.com/docs/en/setup'
SIN_SESION = ('Claude Code no tiene una sesión iniciada o ha caducado. Ejecuta `claude auth login` en una terminal '
              '(en la app de Mac: Claude Code ▸ Iniciar sesión o renovar…) y repite el mensaje.')


def es_de_claude_code(modelo):
    return isinstance(modelo, str) and modelo.startswith(PREFIJO)


def ejecutable():
    """La CLI `claude`, o None. `ALFALFA_CLAUDE_CODE` fija su ruta; `0` la apaga."""
    fijada = os.environ.get('ALFALFA_CLAUDE_CODE', '').strip()
    if fijada == '0':
        return None
    if fijada:
        ruta = Path(fijada).expanduser()
        return ruta if ruta.is_absolute() and ruta.is_file() and os.access(ruta, os.X_OK) else None
    # Una app abierta desde el Finder no hereda el PATH de la terminal. Sólo rutas absolutas: nunca un
    # `claude` de la carpeta del proyecto.
    carpetas = [str(Path.home() / '.local/bin'), *(p for p in os.get_exec_path() if os.path.isabs(p)),
                '/opt/homebrew/bin', '/usr/local/bin', '/usr/bin']
    encontrada = shutil.which('claude', path=os.pathsep.join(carpetas))
    return Path(encontrada) if encontrada else None


class SoloSesiones(ErrorDeProveedor, ValueError):
    """Se pidió a Claude Code algo que no es llevar una sesión."""


class ClaudeCode(Proveedor):
    id = ID
    nombre = NOMBRE
    sufijo = ' - Claude Code'
    modelo_por_defecto = 'default'

    def configurado(self):
        return ejecutable() is not None

    def con_sesion(self):
        """¿Hay una sesión iniciada en la CLI? None si no se pudo saber. Se lo pregunta a `claude auth status` y
        sólo mira `loggedIn`: la cuenta y la organización que trae ni se guardan ni se enseñan."""
        from ..claude_code.proceso import entorno
        try:
            dicho = subprocess.run([str(ejecutable()), 'auth', 'status'], cwd=Path.home(), env=entorno(),
                                   stdin=subprocess.DEVNULL, capture_output=True, timeout=ESPERA_ESTADO)
            dentro = json.loads(dicho.stdout).get('loggedIn')
        except (OSError, subprocess.SubprocessError, ValueError, AttributeError):
            return None
        return dentro if isinstance(dentro, bool) else None

    def cliente(self, timeout, tarea=None, al_cambiar_cuota=None):
        raise SoloSesiones('Claude Code lleva sesiones enteras; no sirve para una consulta suelta ni '
                           'la lluvia de ideas. Elige ahí un modelo del proveedor Anthropic.')

    def modelos(self):
        return [{'name': PREFIJO + alias, 'nombre': nombre + self.sufijo, 'proveedor': ID, 'vision': True,
                 'razona': True, 'herramientas': True, 'esfuerzos': list(ESFUERZOS)}
                for alias, nombre in MODELOS.items()]

    def falta(self):
        return 'No se encontró Claude Code (`claude`). Instálalo desde ' + INSTALAR + ' y vuelve a intentarlo.'
