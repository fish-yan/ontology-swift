"""One-request, fixed-response peer. Never forwards a request to a blockchain node."""
import argparse
import http.server
import ipaddress
import json
from pathlib import Path
import re
import threading


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--bind', required=True, help='Explicit private LAN address; loopback for tool checks only')
    parser.add_argument('--run-id', required=True)
    parser.add_argument('--output', required=True, type=Path, help='New directory for endpoint and accepted request')
    args = parser.parse_args()
    address = ipaddress.ip_address(args.bind)
    if address.version != 4 or not address.is_private or address.is_unspecified or address.is_multicast:
        parser.error('Require a specific private IPv4 address')
    if not re.fullmatch('[0-9a-f]{32}', args.run_id):
        parser.error('Require a lowercase 16-byte hexadecimal run ID')
    args.output.mkdir(parents=True, exist_ok=False)
    lock = threading.Lock()
    accepted = False

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_POST(self):
            nonlocal accepted
            self.connection.settimeout(5)
            with lock:
                try:
                    if accepted or self.path != '/' + args.run_id:
                        raise ValueError('run path or duplicate request')
                    size = int(self.headers.get('Content-Length', '0'))
                    if not 0 < size < 4096:
                        raise ValueError('request size')
                    request = json.loads(self.rfile.read(size))
                    if (request.get('method') != 'getversion' or request.get('jsonrpc') != '2.0'
                            or request.get('params') != [] or not isinstance(request.get('id'), str)
                            or not request['id']):
                        raise ValueError('only getversion is supported')
                    record = {'runID': args.run_id, 'method': 'POST', 'path': self.path, 'body': request}
                    (args.output / 'request.json').write_text(json.dumps(record) + '\n')
                    accepted = True
                    body = json.dumps({'jsonrpc': '2.0', 'id': request['id'], 'error': 0,
                                       'desc': '', 'result': 'ont-sdk-physical-smoke-v1'}).encode()
                    self.send_response(200)
                    self.send_header('Content-Type', 'application/json')
                    self.send_header('Content-Length', str(len(body)))
                    self.end_headers()
                    self.wfile.write(body)
                    threading.Thread(target=server.shutdown, daemon=True).start()
                except (ValueError, KeyError, OSError):
                    self.send_error(400)

        def log_message(self, *_):
            pass

    server = http.server.ThreadingHTTPServer((args.bind, 0), Handler)
    server.daemon_threads = True
    endpoint = f'http://{args.bind}:{server.server_port}/{args.run_id}'
    (args.output / 'endpoint.json').write_text(json.dumps({'runID': args.run_id, 'url': endpoint}) + '\n')
    timer = threading.Timer(180, server.shutdown)
    timer.daemon = True
    timer.start()
    try:
        print('Controlled peer ready; accepts one getversion request only', flush=True)
        server.serve_forever()
    finally:
        timer.cancel()
        server.server_close()
    if not accepted:
        raise SystemExit('No accepted request before timeout')


if __name__ == '__main__':
    main()
