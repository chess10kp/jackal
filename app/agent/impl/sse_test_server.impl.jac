impl _SSEHandler.do_POST {
    with held() {
        self._answer();
    }
}

impl _SSEHandler._answer {
    length: int = int(self.headers.get("Content-Length", "0"));
    if length {
        self.rfile.read(length);
    }
    _sse_posts[0] += 1;
    mode: str = _sse_mode[0];
    if (mode == "flaky" and _sse_posts[0] == 1) or mode == "boom" {
        self.send_response(503);
        self.end_headers();
        self.wfile.write(b"flaky upstream" if mode == "flaky" else b"upstream down");
        self.wfile.flush();
        return;
    }
    self.send_response(200);
    self.send_header("Content-Type", "text/event-stream");
    self.end_headers();
    self.wfile.write(b'data: {"choices":[{"delta":{"content":"hello"}}]}\n\n');
    self.wfile.flush();
    if mode == "usage" {
        self.wfile.write(b'data: {"choices":[],"usage":{"prompt_tokens":12,"completion_tokens":3,"prompt_tokens_details":{"cached_tokens":5}}}\n\n');
        self.wfile.flush();
    }
    self.wfile.write(b"data: [DONE]\n\n");
    self.wfile.flush();
}

impl _SSEHandler.log_message(format: str, *args: any) {}

impl _serve(srv: ThreadingHTTPServer) {
    with released() {
        srv.serve_forever(0.01);
    }
}

impl make_sse_server(mode: str = "ok") -> ThreadingHTTPServer {
    _sse_mode[0] = mode;
    _sse_posts[0] = 0;
    srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), _SSEHandler);
    start_session_thread(_serve, (srv, ), "sse-server");
    return srv;
}
