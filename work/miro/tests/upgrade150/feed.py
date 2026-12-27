"""Point only the test build at a loopback representation of a GitHub release."""
import http.server
import os
from pathlib import Path
import subprocess
import sys
import threading

feed = Path(sys.argv[1])
paths = {
    '/repos/Misakamiro/MiroPinyin/releases/latest': 'latest.json',
    **{'/Misakamiro/MiroPinyin/releases/download/v1.6.0/' + name: name
       for name in ('release.json', 'release.sig', 'MiroPinyin.exe')}
}
requests = []


class Feed(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path not in paths:
            self.send_error(404)
            return
        file = feed / paths[self.path]
        self.send_response(200)
        self.send_header('Content-Length', str(file.stat().st_size))
        self.end_headers()
        with file.open('rb') as source:
            while block := source.read(65536):
                self.wfile.write(block)
        requests.append(self.path)


with http.server.ThreadingHTTPServer(('127.0.0.1', 0), Feed) as server:
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    result = subprocess.run([sys.argv[2], '--exercise'], timeout=120,
                            env=dict(os.environ, MIRO_FEED_PORT=str(server.server_port)))
    server.shutdown()
    if result.returncode or set(requests) != set(paths):
        raise SystemExit('Legacy update requests incomplete: ' + str(result.returncode))
    print('PASS latest, manifest, signature and full executable transfer')
