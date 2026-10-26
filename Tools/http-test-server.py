"""Loopback-only transport tests. No blockchain node, credentials or assets."""
import argparse
import collections
import http.server
import json
import threading
import time
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument('--ready-file', type=Path, required=True)
args = parser.parse_args()
counts = collections.Counter()
lock = threading.Lock()

class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass
    def do_GET(self):
        self.handle_request()
    def do_POST(self):
        self.handle_request()
    def handle_request(self):
        path = self.path.split('?', 1)[0]
        with lock:
            counts[path] += 1
        raw = self.rfile.read(int(self.headers.get('Content-Length', '0')))
        request = json.loads(raw) if raw else {}
        identifier = request.get('id', 'unused')
        status = 503 if path == '/status' else 200
        if path == '/redirect':
            self.send_response(307)
            self.send_header('Location', '/rpc')
            self.send_header('Content-Length', '0')
            self.end_headers()
            return
        if path == '/delay':
            time.sleep(2)
        if path == '/stats':
            with lock:
                body = json.dumps(dict(counts)).encode()
        elif path in ('/large', '/stream-large'):
            body = b' ' * 8192
        else:
            body = json.dumps({'id':identifier, 'error':0, 'desc':'SUCCESS', 'result':18446744073709551615}).encode()
        try:
            self.send_response(status)
            self.send_header('Content-Type', 'application/json')
            if path != '/stream-large':
                self.send_header('Content-Length', str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError):
            pass

server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)
args.ready_file.write_text(json.dumps({'url':f'http://127.0.0.1:{server.server_port}'}))
server.serve_forever()
