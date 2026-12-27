"""One lock over Jackal's shared state: held to run, released to wait."""

import threading;
import time;

glob _GATE: any = threading.Condition(),
     _HOLDER: any = threading.local(),
     _next_ticket: int = 0,
     _serving: int = 0;

def holds_session -> bool;
def _take_session;
def _drop_session;

class released {
    has held_before: bool = False;

    def __enter__;
    def __exit__(kind: any, value: any, trace: any);
}

class held {
    has held_before: bool = False;

    def __enter__;
    def __exit__(kind: any, value: any, trace: any);
}

def pause(secs: float);
def let_others_run;

class SessionThread(threading.Thread) {
    has body: any = None,
        body_args: any = ();

    override def run;
}

def start_session_thread(body: any, args: any = (), name: str = "jackal") -> SessionThread;
def join_thread(thread: any, timeout: float | None = None);
def join_session_threads(secs: float);

class SessionLock {
    has inner: any = None;

    def acquire;
    def release;
    def __enter__;
    def __exit__(kind: any, value: any, trace: any);
}

def session_lock -> SessionLock;

class SessionEvent(threading.Event) {
    override def `wait(timeout: float | None = None) -> bool;
}

def session_event -> SessionEvent;
