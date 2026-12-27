import queue;
import from agent.sync { pause }
import time;

import from tui.harness { open_tui }
import from agent.session_state { take_next_input, clear_turn_inputs }
import from agent.jobs { submit_job, shutdown_jobs, job_progress, post_to_parent, take_parent_messages }

def _fake_turn(h: any) -> any {
    q = queue.Queue();
    h.app.phase = "streaming";
    h.app.turn_started = time.time();
    h.app.evq = q;
    h.app.stream_full = "";
    h.app.stream_msg_id = _push_turn(h.app, "assistant", "");
    return q;
}

test "enter while working steers, shows the queue, and renders the consumed steer" {
    clear_turn_inputs();
    h = open_tui();
    try {
        q = _fake_turn(h);
        h.type_text("use tabs");
        h.press("enter");
        h.wait_for("queued steer  use tabs", 1.0);
        assert h.app.queued_steer == 1 and h.app.queued_follow == 0;
        assert "1 queued" in h.term.viewport()[1], str(h.dump());
        assert h.app.shell.prompt.draft == "";
        q.put(("chunk", {"content": "partial answer"}));
        q.put(("steering", {"text": "use tabs"}));
        q.put(("chunk", {"content": "steered answer"}));
        h.wait_for("steered answer");
        assert h.app.queued_steer == 0;
        txt = h.screen();
        assert txt.index("partial answer") < txt.rindex("use tabs") < txt.index("steered answer"), txt;
        clear_turn_inputs();
        q.put(("__done__", {"answer": ""}));
        h.step(2);
        assert h.app.phase == "ready";
        assert "queued" not in h.term.viewport()[1], str(h.dump());
        assert h.calls() == [];
    } finally {
        clear_turn_inputs();
        h.close();
    }
}

test "alt+enter queues a follow-up that runs automatically after the turn" {
    clear_turn_inputs();
    h = open_tui(script=[{"text": "follow-up handled"}]);
    try {
        q = _fake_turn(h);
        h.paste("and then docs");
        h.term.send_input("\x1b\r");
        h.step(2);
        h.wait_for("queued follow-up  and then docs", 1.0);
        assert h.app.queued_follow == 1 and h.app.queued_steer == 0;
        q.put(("__done__", {"answer": "first done"}));
        h.wait_for("follow-up handled");
        h.wait_idle();
        assert h.app.phase == "ready";
        assert h.app.queued_follow == 0;
        assert len(h.calls()) == 1, str(h.calls());
        assert take_next_input() == "";
    } finally {
        clear_turn_inputs();
        h.close();
    }
}

test "late steering left after completion becomes the next turn before follow-ups" {
    clear_turn_inputs();
    h = open_tui(script=[{"text": "steer reply"}, {"text": "follow reply"}]);
    try {
        q = _fake_turn(h);
        h.type_text("later");
        h.term.send_input("\x1b\r");
        h.step(2);
        h.type_text("now");
        h.press("enter");
        h.wait_for("queued steer  now", 1.0);
        q.put(("__done__", {"answer": "first done"}));
        h.wait_for("follow reply");
        h.wait_idle();
        txt = h.screen();
        assert txt.index("steer reply") < txt.index("follow reply"), txt;
        assert len(h.calls()) == 2, str(h.calls());
        assert h.app.queued_steer == 0 and h.app.queued_follow == 0;
    } finally {
        clear_turn_inputs();
        h.close();
    }
}

test "cancelling the turn drops queued input and starts nothing" {
    clear_turn_inputs();
    h = open_tui();
    try {
        q = _fake_turn(h);
        h.type_text("steer me");
        h.press("enter");
        h.type_text("follow me");
        h.term.send_input("\x1b\r");
        h.step(2);
        h.wait_for("queued follow-up  follow me", 1.0);
        h.press("escape");
        h.wait_for("dropped 2 queued messages");
        assert h.app.queued_steer == 0 and h.app.queued_follow == 0;
        assert take_next_input() == "";
        q.put(("cancelled", {}));
        h.step(2);
        assert h.app.phase == "ready";
        assert h.calls() == [];
    } finally {
        clear_turn_inputs();
        h.close();
    }
}

test "slash commands typed while working are not queued" {
    clear_turn_inputs();
    h = open_tui();
    try {
        _fake_turn(h);
        h.type_text("/help");
        h.press("enter");
        h.wait_for("commands run after the turn ends", 1.0);
        assert h.app.shell.prompt.draft == "/help";
        assert take_next_input() == "";
    } finally {
        h.app.phase = "ready";
        clear_turn_inputs();
        h.close();
    }
}

test "background job events render live without starting a turn while streaming" {
    shutdown_jobs();
    h = open_tui();
    try {
        q = _fake_turn(h);
        def hold(cancel: any) -> str {
            while not cancel.cancelled {
                pause(0.01);
            }
            return "";
        }
        jid = submit_job("subagent general: scan", hold, True);
        job_progress(jid, "tool grep");
        post_to_parent(jid, "found three callers");
        _tick_jobs(h.app);
        assert "1 job • " + jid + ": tool grep" in h.app.jobs_chip;
        h.step(1);
        assert "found three callers" in h.screen();
        assert "1 job" in h.term.viewport()[1], str(h.dump());
        assert h.app.phase == "streaming";
        assert "found three callers" in take_parent_messages();
        q.put(("__done__", {"answer": ""}));
        h.step(2);
    } finally {
        shutdown_jobs();
        h.close();
    }
}
