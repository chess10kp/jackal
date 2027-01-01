import tempfile;
import os;
import from agent.system { SYSTEM_PROMPT }
import from .session_config { clear_history }
import from .skills { skill_catalog }
import from .session_state { history, plugins }

test "_ensure_system_prompt seeds the prompt with the skill catalog" {
    clear_history();
    _ensure_system_prompt();
    assert len(history) == 1, str(len(history));
    content = str(history[0]["content"]);
    assert content.startswith(SYSTEM_PROMPT), content[:80];
    catalog = skill_catalog();
    if catalog {
        assert "<available_skills>" in content, content[-200:];
        assert content.count("<available_skills>") == 1, content;
        assert content.endswith(catalog), content[-200:];
    }
}

test "repeated prompt refreshes do not duplicate the catalog" {
    clear_history();
    _ensure_system_prompt();
    _ensure_system_prompt();
    assert len(history) == 1, str(len(history));
    content = str(history[0]["content"]);
    assert content.startswith(SYSTEM_PROMPT), content[:80];
    assert content.count("<available_skills>") <= 1, content;
    _ensure_system_prompt();
    content2 = str(history[0]["content"]);
    assert content2 == content, content2[:200];
}

test "a foreign system prompt survives a prompt refresh" {
    clear_history();
    history.append({"role": "system", "content": "FOREIGN PROMPT"});
    _ensure_system_prompt();
    assert str(history[0]["content"]) == "FOREIGN PROMPT", str(history[0]["content"]);
}

test "manual compaction keeps the system prompt and replaces old turns with a summary" {
    clear_history();
    history.append({"role": "system", "content": "sys"});
    for i in range(8) {
        history.append({"role": "user", "content": "turn " + str(i) + " " + "x" * 40});
        history.append({"role": "assistant", "content": "reply " + str(i) + " " + "y" * 40});
    }
    res = compact_history(True);
    assert res["ok"] is True, str(res);
    assert res["strategy"] == "mechanical", str(res);
    assert res["before"] == 17 and res["after"] == 6, str(res);
    assert str(history[0]["content"]) == "sys", str(history[0]);
    assert history[1]["role"] == "user" and str(history[1]["content"]), str(history[1]);
    assert str(history[-1]["content"]).startswith("reply 7"), str(history[-1]);
    clear_history();
}

test "a turn cancelled during startup leaves history untouched and releases the session" {
    clear_history();
    session_boot("t-startup-cancel", os.getcwd());
    session = admit_turn();
    assert plugins.turn is session;
    assert session.cancel() and not session.cancel();
    kinds: list[str] = [];
    def _collect(kind: str, data: dict[str, any]) {
        kinds.append(kind);
    }
    assert run_turn("never sent", _collect, session=session) == "";
    assert kinds == ["cancelled"], str(kinds);
    assert len(history) == 0, str(history);
    assert session.active is None;
    assert plugins.turn is None;
    second = admit_turn();
    assert second.active is not None and second.active is not session.active;
    second.cancel();
    run_turn("also never sent", None, session=second);
    assert plugins.turn is None;
}

test "a crashed turn's checkpoint is restored as an interrupted reply" {
    clear_history();
    old_cwd = plugins.cwd;
    old_sid = plugins.session_id;
    plugins.cwd = tempfile.mkdtemp();
    plugins.session_id = new_session_id();
    try {
        history.append({"role": "user", "content": "hello"});
        save_session(plugins.cwd, history, session_id=plugins.session_id);
        ConversationStore(cwd=plugins.cwd, sid=plugins.session_id).checkpoint("half a reply");
        recover_interrupted();
        session = admit_turn();
        assert history[-1] == {"role": "assistant", "content": "half a reply", "stopReason": "interrupted"}, str(history);
        session.active.cancelled = True;
        run_turn("next", None, session=session);
        assert not os.path.exists((session.store as ConversationStore).partial_path());
    } finally {
        plugins.cwd = old_cwd;
        plugins.session_id = old_sid;
        clear_history();
    }
}
