"""Worktrees de una cola: sólo Git local, sin hooks, fsmonitor ni filtros de checkout."""
from __future__ import annotations

import fcntl
import os
import signal
import subprocess
import time
from contextlib import contextmanager
from pathlib import Path

# Un proyecto grande tarda en copiarse; detener la cola corta la creación sin esperar a este tope.
MAX_CREACION = 600
# Lo que se espera a que otros acaben con los worktrees del mismo repositorio. Quien crea puede tener delante
# las otras tres creaciones de su cola (y deja de esperar si la detienen); la limpieza se puede repetir luego.
ESPERA_CREAR, ESPERA_LIMPIAR = 4 * MAX_CREACION, 180
OPCIONES = ['-c', 'core.hooksPath=/dev/null', '-c', 'core.fsmonitor=false']


def opciones_seguras(raiz):
    # Las mismas que el resto del git del arnés (git_arnes): sin hooks, fsmonitor, filtros ni textconv.
    from .git_arnes import opciones
    return opciones(raiz)


def git(raiz, *args):
    resultado = subprocess.run(['git', *opciones_seguras(raiz), '-C', str(raiz), *args], capture_output=True,
                               text=True, timeout=30)
    if resultado.returncode:
        raise ValueError('Git no pudo preparar la cola: ' + (resultado.stderr.strip() or 'operación rechazada')[:400])
    return resultado.stdout.strip()


@contextmanager
def cerrojo(raiz, espera, parar=None):
    """Crear, listar y quitar worktrees de un repositorio, de uno en uno entre hilos y procesos de AlfalfaCode.

    `git worktree add` escribe su registro archivo a archivo, y otro git que recorra los registros en ese
    momento muere («failed to read .git/worktrees/<id>/commondir»). El candado va sobre la propia carpeta
    `.git` común (la misma desde cualquier worktree): no deja archivos y se suelta solo si el proceso muere.
    Devuelve su descriptor: el `git worktree add` lo hereda y, si AlfalfaCode muere de golpe, sigue siendo suyo
    hasta que termine de copiar; así nadie toma por abandonado lo que aún se está creando.
    """
    comun = git(raiz, 'rev-parse', '--path-format=absolute', '--git-common-dir')
    fd = os.open(comun, os.O_RDONLY | os.O_DIRECTORY)
    try:
        limite = time.monotonic() + espera
        while True:
            try:
                fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except BlockingIOError:
                if parar is not None and parar.is_set():
                    raise ValueError('No se creó el worktree: se detuvo la cola.') from None
                if time.monotonic() > limite:
                    raise ValueError('Otra cola está creando o quitando worktrees de este repositorio y no '
                                     'termina.') from None
                time.sleep(.05)
            except OSError:
                break  # Un disco de red sin candados de carpeta: se sigue sin él, como hace Git.
        yield fd
    finally:
        os.close(fd)


def base_limpia(raiz):
    raiz = Path(raiz).resolve()
    if Path(git(raiz, 'rev-parse', '--show-toplevel')).resolve() != raiz:
        raise ValueError('La cola en paralelo necesita la carpeta raíz de un repositorio Git.')
    if git(raiz, 'status', '--porcelain', '--untracked-files=normal'):
        raise ValueError('Guarda o confirma los cambios del proyecto antes de iniciar la cola en paralelo. '
                         'Cada worktree parte del mismo HEAD; los archivos ignorados no se copian.')
    return git(raiz, 'rev-parse', '--verify', 'HEAD^{commit}')


def _incompleto(registro, carpeta):
    """¿Git no llegó a terminar el checkout? Mientras crea un worktree lo tiene bloqueado, y sólo escribe
    su índice al acabar de copiar los archivos. No mira el motivo del bloqueo: Git lo traduce."""
    if registro is None or 'locked' not in registro:
        return False
    codigo, gitdir, _ = _correr(carpeta, 'rev-parse', '--absolute-git-dir')
    return codigo == 0 and bool(gitdir) and not (Path(gitdir) / 'index').exists()


def _descartar_incompleto(raiz, destino):
    """Quita un worktree a medio crear en el que no trabajó nadie. Es el único sitio con --force (doble,
    porque Git lo dejó bloqueado): quien llama ya comprobó `_incompleto` y que ninguna sesión empezó ahí."""
    codigo, _, error = _correr(raiz, 'worktree', 'remove', '--force', '--force', str(destino), timeout=MAX_CREACION)
    if codigo:
        raise ValueError('No se pudo quitar el worktree a medio crear: ' + (error or 'operación rechazada')[:300])


def _crear(raiz, destino, rama, base, parar, candado):
    """`git worktree add`, que se puede cortar. Devuelve el error, o None si terminó."""
    codigo, punta, _ = _correr(raiz, 'rev-parse', '--verify', '-q', 'refs/heads/' + rama + '^{commit}')
    # Un intento cortado pudo dejar la rama ya creada; sólo se aprovecha si sigue en el punto de partida.
    final = [str(destino), rama] if codigo == 0 and punta == base else ['-b', rama, str(destino), base]
    proceso = subprocess.Popen(['git', *opciones_seguras(raiz), '-C', str(raiz), 'worktree', 'add', *final],
                               stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                               text=True, start_new_session=True, pass_fds=(candado,))
    limite = time.monotonic() + MAX_CREACION
    motivo = None
    while True:
        try:
            _, error = proceso.communicate(timeout=.1)
            break
        except subprocess.TimeoutExpired:
            if parar is not None and parar.is_set():
                motivo = 'se detuvo la cola'
            elif time.monotonic() > limite:
                motivo = 'tardó más de ' + str(MAX_CREACION) + ' s'
            if motivo:
                _cortar(proceso)
                break
    if motivo:
        return motivo
    return (error.strip()[:400] or 'operación rechazada') if proceso.returncode else None


def _cortar(proceso):
    # Todo el grupo: el checkout lo hace un git hijo. Con SIGTERM, Git borra él mismo lo que llevaba.
    for senal, espera in ((signal.SIGTERM, 30), (signal.SIGKILL, None)):
        try:
            os.killpg(proceso.pid, senal)
        except ProcessLookupError:
            pass
        try:
            proceso.communicate(timeout=espera)
            return
        except subprocess.TimeoutExpired:
            continue


def preparar(raiz, destino, rama, base, sin_usar=False, parar=None):
    """Crea el worktree o comprueba el que ya hay. `sin_usar`: ninguna sesión llegó a empezar en él, así que
    si quedó a medio crear se rehace. `parar` (threading.Event) corta la creación."""
    with cerrojo(raiz, ESPERA_CREAR, parar) as candado:
        _preparar(raiz, Path(destino), rama, base, sin_usar, parar, candado)


def _preparar(raiz, destino, rama, base, sin_usar, parar, candado):
    if sin_usar and (destino / '.git').is_file() and not destino.is_symlink():
        if _incompleto(_registros(raiz).get(str(destino.resolve())), destino):
            _descartar_incompleto(raiz, destino)
    if destino.exists():
        # Reanudar no pisa ni regenera el trabajo que ya hay.
        if (destino.is_symlink() or not (destino / '.git').is_file()
                or git(destino, 'rev-parse', '--git-common-dir') == '.git'):
            raise ValueError('El worktree guardado ya no está disponible; revisa su carpeta antes de continuar.')
        comun = Path(git(raiz, 'rev-parse', '--path-format=absolute', '--git-common-dir')).resolve()
        if Path(git(destino, 'rev-parse', '--path-format=absolute', '--git-common-dir')).resolve() != comun:
            raise ValueError('La carpeta guardada no pertenece al repositorio de la cola.')
        if git(destino, 'symbolic-ref', '--short', 'HEAD') != rama:
            raise ValueError('La rama del worktree cambió; revísala antes de reanudar la cola.')
        if _incompleto(_registros(raiz).get(str(destino.resolve())), destino):
            raise ValueError('El worktree quedó a medio crear y una sesión ya empezó en él; revisa su carpeta y '
                             'quítalo antes de reanudar la cola.')
        return
    # Un .gitattributes puede activar filtros del config al hacer checkout. Desactivarlos
    # evita ejecutar programas del proyecto sólo por elegir «En paralelo».
    error = _crear(raiz, destino, rama, base, parar, candado)
    if error:
        if destino.exists() and _incompleto(_registros(raiz).get(str(destino.resolve())), destino):
            _descartar_incompleto(raiz, destino)
        raise ValueError('No se pudo crear el worktree; se conserva cualquier trabajo existente. ' + error)


# Limpieza. Sólo se quita un worktree de la cola (y su rama) si no guarda nada que no esté ya en otro sitio:
# sin cambios ni archivos nuevos sin seguimiento (los ignorados se van con la carpeta), en su rama y sin commits
# que no estén ya en el punto de partida, la rama base, la rama actual del repositorio o lo último que se bajó de
# la rama base remota y la principal. También cuentan los cambios integrados con squash o rebase; entonces la rama
# se queda, porque `branch -d` se niega. Nunca `--force` (salvo un worktree a medio crear que nadie usó) ni
# `branch -D`: si Git se niega, se conserva y se dice por qué.
QUITADO, CONSERVADO, RAMA_CONSERVADA = 'quitado', 'conservado', 'rama_conservada'


def _correr(raiz, *args, timeout=30):
    from .git_arnes import run
    resultado = run(raiz, *args, capture_output=True, text=True, timeout=timeout)
    return resultado.returncode, resultado.stdout.strip(), resultado.stderr.strip()


def rama_actual(raiz):
    """La rama del repositorio al empezar la cola (None con HEAD suelto)."""
    codigo, salida, _ = _correr(raiz, 'symbolic-ref', '-q', '--short', 'HEAD')
    return salida if codigo == 0 and salida else None


def _registros(raiz):
    """Los worktrees que Git tiene registrados, por ruta real."""
    codigo, salida, error = _correr(raiz, 'worktree', 'list', '--porcelain')
    if codigo:
        raise ValueError('Git no pudo listar los worktrees: ' + (error or 'operación rechazada')[:300])
    registros, actual = {}, None
    for linea in salida.splitlines() + ['']:
        if linea.startswith('worktree '):
            actual = {'ruta': linea[len('worktree '):]}
        elif actual is not None and linea:
            clave, _, valor = linea.partition(' ')
            actual[clave] = valor
        elif actual is not None:
            registros[str(Path(actual['ruta']).resolve())] = actual
            actual = None
    return registros


def _plural(n, uno, varios):
    return f'{n} {uno if n == 1 else varios}'


def _sin_confirmar(carpeta):
    codigo, salida, error = _correr(carpeta, 'status', '--porcelain', '--untracked-files=all',
                                    '--ignore-submodules=none')
    if codigo:
        return 'Git no pudo leer su estado (' + (error or 'sin detalle')[:200] + ')'
    lineas = salida.splitlines()
    nuevos = sum(linea.startswith('??') for linea in lineas)
    partes = []
    if len(lineas) - nuevos:
        partes.append('tiene ' + _plural(len(lineas) - nuevos, 'cambio sin confirmar', 'cambios sin confirmar'))
    if nuevos:
        partes.append(('tiene ' if not partes else '') + _plural(nuevos, 'archivo nuevo sin seguimiento',
                                                                 'archivos nuevos sin seguimiento'))
    return ' y '.join(partes) or None


def _commits_propios(raiz, punta, base, rama_base):
    """Cuántos commits de `punta` no están en el punto de partida ni integrados en la rama base, la actual
    o las remotas (las que ya están bajadas: aquí no se usa la red)."""
    contra = [base]
    patrones = ['refs/remotes/*/HEAD'] + (['refs/remotes/*/' + rama_base] if rama_base else [])
    remotas = _correr(raiz, 'for-each-ref', '--format=%(refname)', *patrones)[1].splitlines()
    for ref in ([('refs/heads/' + rama_base)] if rama_base else []) + ['HEAD'] + remotas:
        codigo, sha, _ = _correr(raiz, 'rev-parse', '--verify', '-q', ref + '^{commit}')
        if codigo == 0 and sha:
            contra.append(sha)
    codigo, salida, error = _correr(raiz, 'rev-list', '--count', punta, '--not', *contra)
    if codigo or not salida.isdigit():
        raise ValueError('Git no pudo comparar la rama (' + (error or 'sin detalle')[:200] + ')')
    if int(salida) and any(_mismos_cambios(raiz, punta, sha) for sha in dict.fromkeys(contra[1:])):
        return 0
    return int(salida)


def _mismos_cambios(raiz, punta, destino):
    """¿Los cambios de `punta` ya están en `destino` con otros commits (rebase, cherry-pick o squash)?
    Ante la duda, no. Un falso sí no pierde commits: la rama sólo se borra con `branch -d`."""
    try:
        codigo, merges, _ = _correr(raiz, 'rev-list', '--merges', '--count', punta, '--not', destino)
        if codigo:
            return False
        if merges == '0':  # `git cherry` no mira los commits de fusión.
            codigo, salida, _ = _correr(raiz, 'cherry', destino, punta)
            if codigo == 0 and salida and all(linea.startswith('-') for linea in salida.splitlines()):
                return True
        codigo, origen, _ = _correr(raiz, 'merge-base', destino, punta)
        if codigo or not origen:
            return False
        codigo, nombres, _ = _correr(raiz, 'diff', '--name-only', '--no-renames', '-z', origen, punta)
        rutas = [n for n in nombres.split('\0') if n]
        if codigo or not rutas:
            return False
        # Squash: un solo commit de `destino` con el mismo parche que toda la rama junta.
        junto = _parches(raiz, 'diff', *_PARCHE, origen, punta)
        # Basta mirar los commits que tocan uno de sus archivos, con su parche entero.
        return bool(junto) and bool(junto & _parches(raiz, 'log', '-p', '--no-merges', '--full-diff', *_PARCHE,
                                                     origen + '..' + destino, '--', ':(literal)' + rutas[0]))
    except (OSError, subprocess.SubprocessError, UnicodeDecodeError):
        return False


_PARCHE = ('--no-ext-diff', '--no-textconv', '--no-renames', '--no-color', '--binary', '--full-index')


def _parches(raiz, *args):
    """Los patch-id de lo que escribe esa orden de Git."""
    from .git_arnes import entorno
    orden = ['git', *opciones_seguras(raiz), '-C', str(raiz)]
    origen = subprocess.Popen([*orden, *args], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                              stderr=subprocess.DEVNULL, env=entorno())
    try:
        resultado = subprocess.run([*orden, 'patch-id', '--stable'], stdin=origen.stdout, capture_output=True,
                                   text=True, timeout=30, env=entorno())
    finally:
        origen.stdout.close()
        origen.kill()
        origen.wait()
    return {linea.split()[0] for linea in resultado.stdout.splitlines() if linea.strip()}


def limpiar(raiz, carpeta, rama, base, rama_base=None, sin_usar=False):
    """Quita el worktree `carpeta` y su `rama` si no guardan trabajo propio. Devuelve (estado, motivo)."""
    try:
        with cerrojo(raiz, ESPERA_LIMPIAR):
            return _limpiar(Path(raiz).resolve(), Path(carpeta), rama, base, rama_base, sin_usar)
    except (ValueError, OSError, subprocess.SubprocessError) as exc:
        return CONSERVADO, 'no se pudo comprobar: ' + str(exc)[:300]


def _limpiar(raiz, carpeta, rama, base, rama_base, sin_usar):
    if Path(_correr(raiz, 'rev-parse', '--show-toplevel')[1] or '/').resolve() != raiz:
        return CONSERVADO, 'la carpeta del proyecto ya no es la raíz de su repositorio'
    registro = _registros(raiz).get(str(carpeta.resolve()))
    existe = carpeta.exists() or carpeta.is_symlink()
    if sin_usar and existe and not carpeta.is_symlink() and _incompleto(registro, carpeta):
        _descartar_incompleto(raiz, carpeta)
        registro, existe = None, False
    if registro is not None and 'locked' in registro:
        return CONSERVADO, 'el worktree está bloqueado (git worktree lock)'
    if existe:
        if carpeta.is_symlink() or not (carpeta / '.git').is_file() or registro is None:
            return CONSERVADO, 'la carpeta ya no es un worktree registrado de este repositorio'
        comun = _correr(raiz, 'rev-parse', '--path-format=absolute', '--git-common-dir')[1]
        propio = _correr(carpeta, 'rev-parse', '--path-format=absolute', '--git-common-dir')[1]
        if not comun or not propio or Path(propio).resolve() != Path(comun).resolve():
            return CONSERVADO, 'la carpeta ya no pertenece al repositorio de la cola'
        if registro.get('branch') != 'refs/heads/' + rama:
            return CONSERVADO, 'su HEAD ya no está en la rama ' + rama
        pendiente = _sin_confirmar(carpeta)
        if pendiente:
            return CONSERVADO, pendiente
    elif registro is not None and registro.get('branch') != 'refs/heads/' + rama:
        # Sin carpeta, lo único que queda del worktree es su registro; con HEAD suelto, el registro
        # es lo que apunta a esos commits.
        return CONSERVADO, 'la carpeta ya no existe y su HEAD no estaba en la rama ' + rama
    codigo, punta, _ = _correr(raiz, 'rev-parse', '--verify', '-q', 'refs/heads/' + rama + '^{commit}')
    punta = punta if codigo == 0 and punta else None
    if punta:
        propios = _commits_propios(raiz, punta, base, rama_base)
        if propios:
            return CONSERVADO, ('tiene ' + _plural(propios, 'commit sin integrar', 'commits sin integrar')
                                + ' en ' + (rama_base or 'la rama base'))
    if registro is not None:
        # Sin --force: Git vuelve a comprobar que está limpio. Con la carpeta ya borrada, quita sólo
        # su registro (lo que haría `git worktree prune`, pero sin tocar otros worktrees del usuario).
        codigo, _, error = _correr(raiz, 'worktree', 'remove', str(carpeta))
        if codigo:
            return CONSERVADO, 'Git no quitó el worktree: ' + (error or 'operación rechazada')[:300]
    if punta:
        # -d, no -D: Git se niega si la rama tiene algo que no está en HEAD.
        codigo, _, error = _correr(raiz, 'branch', '-d', rama)
        if codigo:
            return RAMA_CONSERVADA, 'se quitó el worktree, pero Git conserva la rama: ' + (error or '')[:300]
    return QUITADO, None
