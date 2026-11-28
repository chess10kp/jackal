import from agent.system { SYSTEM_PROMPT }
import from .session_config { clear_history }
import from .skills { skill_catalog }
import from .session_state { history }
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
