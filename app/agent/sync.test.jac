import time;

test "threads never lose updates to shared state" {
    counts: dict[str, int] = {"n": 0};
    rows: list[any] = [];
    def work(k: int) {
        for i in range(2000) {
            seen = counts["n"];
            rows.append({"k": k, "i": i});
            counts["n"] = seen + 1;
            if i % 50 == 0 {
                let_others_run();
            }
        }
    }
    threads = [start_session_thread(work, (k, )) for k in range(8)];
    for t in threads {
        join_thread(t);
    }
    assert counts["n"] == 16000, str(counts["n"]);
    assert len(rows) == 16000, str(len(rows));
}

test "waits overlap instead of queueing behind the session" {
    started = time.monotonic();
    threads = [start_session_thread(pause, (0.3, )) for _ in range(5)];
    for t in threads {
        join_thread(t);
    }
    assert time.monotonic() - started < 1.0;
}

test "a thread waiting on a lock lets its holder finish" {
    lock = session_lock();
    order: list[str] = [];
    ready = session_event();
    def holder {
        with lock {
            ready.set();
            pause(0.1);
            order.append("holder");
        }
    }
    t = start_session_thread(holder);
    assert ready.wait(5.0);
    with lock {
        order.append("waiter");
    }
    join_thread(t, 5.0);
    assert order == ["holder", "waiter"], str(order);
}

test "a failing body still hands the session on" {
    def boom {
        raise ValueError("expected by this test");
    }
    join_thread(start_session_thread(boom), 5.0);
    done = session_event();
    start_session_thread(done.set);
    assert done.wait(5.0);
    assert holds_session();
}
