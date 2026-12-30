"""ChatGPT and Claude browser sign-in with PKCE and loopback callbacks."""

import secrets;
import base64;
import hashlib;
import time;
import http.server;
import urllib.parse;
import webbrowser;
import queue;

glob CALLBACK_PORTS: list[int] = [1455, 1457],
     LOGIN_EVENTS: any = queue.Queue(),
     _attempts: list[any] = [],
     _login_guard: any = session_lock();

obj LoginAttempt {
    has state: str = "",
        verifier: str = "",
        redirect_uri: str = "",
        previous: dict[str, any] = {},
        callback: dict[str, str] = {},
        claude: dict[str, str] = {},
        pasted: str = "",
        new_account: bool = False,
        cancelled: bool = False,
        server: any = None;
}

class LoginServer(http.server.HTTPServer) {
    has attempt: any = None;
}

class CallbackHandler(http.server.BaseHTTPRequestHandler) {
    override def log_message(format: str, *args: any);

    override def setup;

    def do_GET;
    def _answer_callback;
}

def callback_fields(attempt: LoginAttempt, address: str) -> dict[str, str];

def finish_callback(attempt: LoginAttempt) -> dict[str, any];

def run_login(attempt: LoginAttempt);

def cancel_login;

def start_login(new_account: bool = False);
def start_claude_login;
def run_claude_login(attempt: LoginAttempt);
def submit_login_callback(value: str);

def poll_login -> dict[str, any];

def start_logout;
def run_logout(attempt: LoginAttempt);
