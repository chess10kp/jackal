impl enqueue_turn_input(text: str, follow_up: bool) {
    if text.strip() {
        if follow_up {
            _follow_ups.put(text);
        } else {
            _steering.put(text);
        }
    }
}

impl take_steering -> str {
    try {
        return str(_steering.get_nowait());
    } except queue.Empty {
        return "";
    }
}

impl take_next_input -> str {
    pending = take_steering();
    if pending {
        return pending;
    }
    try {
        return str(_follow_ups.get_nowait());
    } except queue.Empty {
        return "";
    }
}

impl clear_turn_inputs {
    while take_next_input() {
        continue;
    }
}

impl set_model_state(name: str) {
    model = name;
}

impl get_model_state -> str {
    if model {
        return model;
    }
    if not _default_model_loaded {
        _default_model = pi_suggested_model();
        _default_model_loaded = True;
    }
    return _default_model;
}

impl set_thinking_level_state(level: str) {
    thinking_level = level;
}

impl get_thinking_level_state -> str {
    return thinking_level;
}

impl reset_turn_stats(t0: float) {
    _t0 = t0;
    _n_tools = 0;
}

impl bump_tool_count {
    _n_tools += 1;
}

impl adopt_model_prefs(raw: dict[str, any]) {
    _model_prefs = raw;
    _model_prefs_loaded = True;
}

impl set_max_turns_state(n: int) {
    max_turns = n;
}

impl get_max_turns_state -> int {
    return max_turns;
}
