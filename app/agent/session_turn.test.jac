import from agent.system { SYSTEM_PROMPT }
import from .session_config { clear_history }
import from .skills { skill_catalog }
import from .session_state { history, set_mode_state }
import from agent.system { SYSTEM_PROMPT }

test "_ensure_mode_system_prompt seeds the prompt with the skill catalog" {
    clear_history();
    set_mode_state("normal");
    _ensure_mode_system_prompt();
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

test "repeated mode prompt refreshes do not duplicate the catalog" {
    clear_history();
    set_mode_state("plan");
    _ensure_mode_system_prompt();
    _ensure_mode_system_prompt();
    assert len(history) == 1, str(len(history));
    content = str(history[0]["content"]);
    assert "## Plan mode (active)" in content, content[:200];
    assert content.count("<available_skills>") <= 1, content;
    set_mode_state("normal");
    _ensure_mode_system_prompt();
    content2 = str(history[0]["content"]);
    assert "## Plan mode (active)" not in content2, content2[:200];
    assert content2.startswith(SYSTEM_PROMPT), content2[:80];
}

test "extension-injected system prompts survive a mode refresh" {
    clear_history();
    set_mode_state("normal");
    history.append({"role": "system", "content": "EXTENSION OWNED PROMPT"});
    _ensure_mode_system_prompt();
    assert str(history[0]["content"]) == "EXTENSION OWNED PROMPT", str(history[0]["content"]);
}
