impl holds_session -> bool {
    return bool(getattr(_HOLDER, "on", False));
}

impl _take_session {
    with _GATE {
        ticket = _next_ticket;
        _next_ticket += 1;
        while _serving != ticket {
            _GATE.wait();
        }
    }
    _HOLDER.on = True;
}

impl _drop_session {
    _HOLDER.on = False;
    with _GATE {
        _serving += 1;
        _GATE.notify_all();
    }
}

impl released.__enter__ {
    self.held_before = holds_session();
    if self.held_before {
        _drop_session();
    }
}

impl released.__exit__(kind: any, value: any, trace: any) {
    if self.held_before {
        _take_session();
    }
}

impl held.__enter__ {
    self.held_before = holds_session();
    if not self.held_before {
        _take_session();
    }
}

impl held.__exit__(kind: any, value: any, trace: any) {
    if not self.held_before {
        _drop_session();
    }
}

impl pause(secs: float) {
    with released() {
        time.sleep(secs);
    }
}

impl let_others_run {
    with released() {}
}

impl SessionThread.run {
    _take_session();
    try {
        self.body(*self.body_args);
    } finally {
        _drop_session();
    }
}

impl start_session_thread(body: any, args: any = (), name: str = "jackal") -> SessionThread {
    if not holds_session() {
        _take_session();
    }
    thread = SessionThread(name=name, daemon=True);
    thread.body = body;
    thread.body_args = args;
    thread.start();
    return thread;
}

impl join_thread(thread: any, timeout: float | None = None) {
    with released() {
        thread.join(timeout);
    }
}

impl join_session_threads(secs: float) {
    deadline = time.monotonic() + secs;
    for thread in threading.enumerate() {
        if isinstance(thread, SessionThread) and thread is not threading.current_thread() {
            join_thread(thread, max(0.0, deadline - time.monotonic()));
        }
    }
}

impl SessionLock.acquire {
    if not self.inner.acquire(blocking=False) {
        with released() {
            self.inner.acquire();
        }
    }
}

impl SessionLock.release {
    self.inner.release();
}

impl SessionLock.__enter__ {
    self.acquire();
}

impl SessionLock.__exit__(kind: any, value: any, trace: any) {
    self.release();
}

impl session_lock -> SessionLock {
    return SessionLock(inner=threading.Lock());
}

impl SessionEvent.`wait(timeout: float | None = None) -> bool {
    if self.is_set() {
        return True;
    }
    with released() {
        return bool(super.wait(timeout));
    }
}

impl session_event -> SessionEvent {
    return SessionEvent();
}
