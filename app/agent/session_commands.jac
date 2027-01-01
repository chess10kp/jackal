"""Session history, slash actions and turn cancellation."""

import os;

def get_history -> list[dict[str, any]];
def restore_history(msgs: list[dict[str, any]]);

def set_current_session_id(sid: str);
def session_action(line: str) -> dict[str, any] | None;
def cancel_active_turn -> bool;
