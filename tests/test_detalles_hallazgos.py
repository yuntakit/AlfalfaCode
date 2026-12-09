from types import SimpleNamespace

from alfalfa.evidencia.registro import RunEvidence


def test_detalles_de_hallazgos_conservan_el_final_y_ocultan_secretos():
    evidencia = RunEvidence.__new__(RunEvidence)
    evidencia.runtime = SimpleNamespace(state={'unresolved_records': {
        'finding-1': {'argv': ['pytest', 'prueba con espacio.py'], 'cwd': '/proyecto',
                      'original': {'exit_code': 1, 'output': 'inicio' * 1000 + '\npassword=secreto\nfalló aquí'}},
        'finding-2': {'cwd': '/proyecto', 'original': {'tool': 'edit_file', 'path': 'a.py', 'error': 'No coincide'}},
    }})
    orden, edicion = evidencia.detalles_bloqueantes({'finding-1': 'Error', 'finding-2': 'Error'})
    assert orden['orden'] == "pytest 'prueba con espacio.py'"
    assert orden['cwd'] == '/proyecto' and orden['exit_code'] == 1
    assert len(orden['output']) <= 450 and orden['output'].endswith(' aquí')
    assert 'inicio' in orden['output']
    assert edicion['tool'] == 'edit_file' and edicion['path'] == 'a.py' and edicion['output'] == 'No coincide'
