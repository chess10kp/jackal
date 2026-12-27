"""Local SSE server for tests, with failing and flaky modes."""

import http.server;
import from http.server { ThreadingHTTPServer }

glob _sse_mode: list[str] = ["ok"],
     _sse_posts: list[int] = [0];

class _SSEHandler(http.server.BaseHTTPRequestHandler) {
    def do_POST;
    def _answer;

    override def log_message(format: str, *args: any);
}

def _serve(srv: ThreadingHTTPServer);
def make_sse_server(mode: str = "ok") -> ThreadingHTTPServer;
