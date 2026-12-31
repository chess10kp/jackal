"""Bridge Jackal's streaming chat transport to the existing tool-free subscription runner."""
import json
import socketserver
import threading
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler

from ablation_model import Subscription, schema


CALL = schema({'name': {'type': 'string'}, 'arguments': {'type': 'string'}})
DECISION = schema({'text': {'type': 'string'}, 'calls': {'type': 'array', 'items': CALL}})
INSTRUCTION = ('Choose the next Jackal action. Use only functions in tools. Each arguments field '
               'is a JSON-encoded object. Wait for tool results before claiming success. '
               'Return empty calls and final text when finished. Use relative paths.')


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        try:
            size = int(self.headers['Content-Length'])
            if not 0 < size <= 4_000_000 or self.path != '/chat/completions':
                self.send_error(400)
                return
            request = json.loads(self.rfile.read(size))
            if self.server.initial:
                decision = self.server.initial.pop(0)
            else:
                decision, _ = self.server.model.ask('story', request, INSTRUCTION, DECISION)
            delta = {'content': decision['text'], 'tool_calls': [
                {'index': i, 'id': f"story_{len(request['messages'])}_{i}", 'function': call}
                for i, call in enumerate(decision['calls'])]}
            payload = json.dumps({'choices': [{'delta': delta}]})
        except Exception as exc:
            self.server.errors.append(str(exc))
            self.send_error(400, 'subscription decision failed')
            return
        self.send_response(200)
        self.send_header('Content-Type', 'text/event-stream')
        self.end_headers()
        self.wfile.write(f'data: {payload}\n\ndata: [DONE]\n\n'.encode())


@contextmanager
def decisions(directory, limit):
    model = Subscription(directory, limit)
    with socketserver.ThreadingUnixStreamServer(str(directory / 'provider'), Handler) as server:
        server.model = model
        server.errors = []
        server.initial = []
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            yield server
        finally:
            server.shutdown()
            thread.join()


# Runs inside the network namespace. Only the host's decision socket is mounted.
RELAY = '''
import os, socket, socketserver, threading, sys, subprocess
class Relay(socketserver.BaseRequestHandler):
    def handle(self):
        with socket.socket(socket.AF_UNIX) as upstream:
            upstream.connect('/provider')
            def forward():
                try:
                    while data := self.request.recv(65536):
                        upstream.sendall(data)
                except OSError:
                    pass
            threading.Thread(target=forward, daemon=True).start()
            while data := upstream.recv(65536):
                self.request.sendall(data)
with socketserver.ThreadingTCPServer(('127.0.0.1', 0), Relay) as server:
    server.daemon_threads = True
    threading.Thread(target=server.serve_forever, daemon=True).start()
    os.environ['OPENAI_COMPAT_BASE'] = 'http://127.0.0.1:%s' % server.server_address[1]
    sys.exit(subprocess.call(sys.argv[1:]))
'''
