#!/usr/bin/env python3
"""Una CLI `claude` simulada: sigue el guion de CLAUDE_GUION y apunta lo que recibe en CLAUDE_REGISTRO.

El guion es una lista de turnos; cada turno, una lista de pasos: {texto}, {llama, entrada, resultado, fallo?},
{pregunta, entrada} (un can_use_tool suelto), {mcp, entrada}
(una herramienta de AlfalfaCode), {evento}, {muere} o {espera}. Sin pasos `fin`, acaba en éxito.
"""
import json
import os
import sys

registro = open(os.environ['CLAUDE_REGISTRO'], 'a')
guion = json.load(open(os.environ['CLAUDE_GUION']))
marca = os.environ['CLAUDE_GUION'] + '.turno'
SESION = '11111111-1111-4111-8111-111111111111'


def apunta(que, valor):
    registro.write(json.dumps({que: valor}) + '\n')
    registro.flush()


def di(**evento):
    print(json.dumps(evento), flush=True)


def lee():
    linea = sys.stdin.readline()
    if not linea:
        sys.exit(143)
    dato = json.loads(linea)
    apunta('entrada', dato)
    return dato


def permiso(nombre, entrada, ident='t'):
    di(type='control_request', request_id='p-' + ident,
       request={'subtype': 'can_use_tool', 'tool_name': nombre, 'input': entrada, 'tool_use_id': ident})
    while True:
        dato = lee()
        if dato['type'] == 'control_response':
            return dato['response']['response']
        if dato['type'] == 'control_request':
            return None


def mcp(metodo, ident, **params):
    di(type='control_request', request_id='m-' + ident, request={
        'subtype': 'mcp_message', 'server_name': 'alfalfa',
        'message': {'jsonrpc': '2.0', 'id': 1, 'method': metodo, 'params': params}})
    while True:
        dato = lee()
        if dato['type'] == 'control_response':
            return dato['response']['response']['mcp_response']['result']
        if dato['type'] == 'control_request':
            return None


def resultado(n, **extra):
    base = {'type': 'result', 'subtype': 'success', 'is_error': False, 'result': '', 'num_turns': 1,
            'session_id': SESION, 'total_cost_usd': 0.01 * n,
            'modelUsage': {'m': {'inputTokens': 10 * n, 'outputTokens': 5 * n, 'cacheReadInputTokens': 100 * n,
                                 'cacheCreationInputTokens': 0, 'contextWindow': 200000}}}
    di(**{**base, **extra})


apunta('argv', sys.argv[1:])
apunta('entorno', sorted(os.environ))
n = int(open(marca).read()) if os.path.exists(marca) else 0
while True:
    linea = sys.stdin.readline()
    if not linea:
        break
    apunta('entrada', json.loads(linea))
    pasos = guion[n]
    n += 1
    with open(marca, 'w') as f:
        f.write(str(n))
    di(type='system', subtype='init', session_id=SESION, apiKeySource=os.environ.get('CLAUDE_FUENTE', 'none'))
    final = {}
    for i, paso in enumerate(pasos):
        ident = f't{n}-{i}'
        if 'texto' in paso:
            di(type='stream_event', event={'type': 'content_block_delta',
                                           'delta': {'type': 'text_delta', 'text': paso['texto']}})
            di(type='assistant', message={'content': [{'type': 'text', 'text': paso['texto']}],
                                          'usage': {'input_tokens': 10, 'cache_read_input_tokens': 100,
                                                    'output_tokens': 5}})
        elif 'llama' in paso:
            di(type='assistant', message={'content': [{'type': 'tool_use', 'id': ident, 'name': paso['llama'],
                                                       'input': paso['entrada']}]})
            respuesta = permiso(paso['llama'], paso['entrada'], ident) if paso.get('pide', True) else {
                'behavior': 'allow'}
            if respuesta is None:
                resultado(n, subtype='error_during_execution', is_error=True)
                final = None
                break
            negado = respuesta['behavior'] == 'deny'
            if not negado and 'escribe' in paso:
                with open(paso['escribe'][0], 'w') as f:
                    f.write(paso['escribe'][1])
            di(type='user', message={'content': [{
                'type': 'tool_result', 'tool_use_id': ident, 'is_error': negado,
                'content': respuesta['message'] if negado else paso.get('resultado', 'ok')}]})
        elif 'mcp' in paso:
            nombre = 'mcp__alfalfa__' + paso['mcp']
            di(type='assistant', message={'content': [{'type': 'tool_use', 'id': ident, 'name': nombre,
                                                       'input': paso['entrada']}]})
            permiso(nombre, paso['entrada'], ident)
            hecho = mcp('tools/call', ident, name=paso['mcp'], arguments=paso['entrada'])
            if hecho is None:
                resultado(n, subtype='error_during_execution', is_error=True)
                final = None
                break
            di(type='user', message={'content': [{'type': 'tool_result', 'tool_use_id': ident,
                                                  'is_error': hecho['isError'], 'content': hecho['content']}]})
        elif 'pregunta' in paso:
            permiso(paso['pregunta'], paso['entrada'], ident)
        elif 'evento' in paso:
            di(**paso['evento'])
        elif 'espera' in paso:
            while lee()['type'] != 'control_request':
                pass
            resultado(n, subtype='error_during_execution', is_error=True)
            final = None
            break
        elif 'muere' in paso:
            sys.stderr.write(paso['muere'])
            sys.exit(1)
        elif 'fin' in paso:
            final = paso['fin']
    if final is not None:
        resultado(n, **final)
