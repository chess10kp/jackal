import from agent.system { SYSTEM_PROMPT }
import from .session_config { clear_history }
import from .skills { skill_catalog }
import from .session_state { history }
import from .plugin_bridge_core { create_bridge }
import from .fake_host { register_fake_listener }
import from agent.system { SYSTEM_PROMPT }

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

test "extension-injected system prompts survive a prompt refresh" {
    clear_history();
    history.append({"role": "system", "content": "EXTENSION OWNED PROMPT"});
    _ensure_system_prompt();
    assert str(history[0]["content"]) == "EXTENSION OWNED PROMPT", str(history[0]["content"]);
}

test "session_compact carries Pi's payload shape" {
    clear_history();
    history.append({"role": "system", "content": "sys"});
    for i in range(8) {
        history.append({"role": "user", "content": "turn " + str(i) + " " + "x" * 40});
        history.append({"role": "assistant", "content": "reply " + str(i) + " " + "y" * 40});
    }
    bridge = create_bridge("s-compact");
    seen: dict[str, any] = {};
    before_seen: dict[str, any] = {};

    def _on_before(event_data: dict[str, any], ctx: any) -> any {
        before_seen["reason"] = event_data.get("reason", "");
        before_seen["prep"] = event_data.get("preparation", {});
        return None;
    }

    def _on_compact(event_data: dict[str, any], ctx: any) -> any {
        seen["payload"] = event_data;
        return None;
    }

    register_fake_listener(bridge, "session_before_compact", _on_before);
    register_fake_listener(bridge, "session_compact", _on_compact);
    res = compact_history(bridge, True);
    assert res["ok"] is True, str(res);
    assert before_seen["reason"] == "manual", str(before_seen);
    prep: any = before_seen["prep"];
    assert isinstance(prep, dict), str(prep);
    assert isinstance(prep.get("messagesToSummarize", None), list), str(prep);
    assert int(prep.get("tokensBefore", 0)) > 0, str(prep);
    payload: any = seen.get("payload", {});
    entry_payload: any = payload.get("compactionEntry", {});
    assert isinstance(entry_payload, dict), str(payload);
    assert entry_payload.get("type") == "compaction", str(entry_payload);
    assert str(entry_payload.get("summary", "")) != "", str(entry_payload);
    assert payload.get("fromExtension") is False, str(payload);
    assert payload.get("reason") == "manual", str(payload);
    assert payload.get("willRetry") is False, str(payload);
    clear_history();
}

test "session_before_compact can supply the summary" {
    clear_history();
    history.append({"role": "system", "content": "sys"});
    for i in range(8) {
        history.append({"role": "user", "content": "turn " + str(i) + " " + "z" * 40});
        history.append({"role": "assistant", "content": "reply " + str(i) + " " + "w" * 40});
    }
    bridge = create_bridge("s-compact-custom");
    seen: dict[str, any] = {};

    def _supply(event_data: dict[str, any], ctx: any) -> any {
        return {"compaction": {"summary": "EXTENSION SUMMARY"}};
    }

    def _on_compact(event_data: dict[str, any], ctx: any) -> any {
        seen["payload"] = event_data;
        return None;
    }

    register_fake_listener(bridge, "session_before_compact", _supply);
    register_fake_listener(bridge, "session_compact", _on_compact);
    res = compact_history(bridge, True);
    assert res["ok"] is True, str(res);
    assert res["strategy"] == "extension", str(res);
    assert str(history[1]["content"]) == "EXTENSION SUMMARY", str(history[1]["content"]);
    payload: any = seen.get("payload", {});
    assert payload.get("fromExtension") is True, str(payload);
    entry_payload: any = payload.get("compactionEntry", {});
    assert entry_payload.get("summary") == "EXTENSION SUMMARY", str(entry_payload);
    clear_history();
}

test "session_before_compact cancel emits session_compact_failed" {
    clear_history();
    history.append({"role": "system", "content": "sys"});
    for i in range(8) {
        history.append({"role": "user", "content": "turn " + str(i) + " " + "q" * 40});
        history.append({"role": "assistant", "content": "reply " + str(i) + " " + "p" * 40});
    }
    bridge = create_bridge("s-compact-cancel");
    failed: dict[str, any] = {};
    compacted_seen: list[any] = [];

    def _cancel(event_data: dict[str, any], ctx: any) -> any {
        return {"cancel": True};
    }

    def _on_failed(event_data: dict[str, any], ctx: any) -> any {
        failed["payload"] = event_data;
        return None;
    }

    def _on_compact(event_data: dict[str, any], ctx: any) -> any {
        compacted_seen.append(event_data);
        return None;
    }

    register_fake_listener(bridge, "session_before_compact", _cancel);
    register_fake_listener(bridge, "session_compact_failed", _on_failed);
    register_fake_listener(bridge, "session_compact", _on_compact);
    res = compact_history(bridge, True);
    assert res["ok"] is False, str(res);
    assert len(compacted_seen) == 0, str(compacted_seen);
    payload: any = failed.get("payload", {});
    assert payload.get("aborted") is True, str(payload);
    assert payload.get("reason") == "manual", str(payload);
    clear_history();
}
