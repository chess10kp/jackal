"""Holds extension-driven UI state for status, footer, title, and theme, absorbing UI events and exposing snapshots."""

glob EXT_STATUS: dict[str, str] = {},
     EXT_FOOTER: str = "",
     EXT_TITLE: str = "",
     EXT_THEME_NOTE: str = "";

def absorb_ui_events(owner: str, events: list[dict[str, any]]) -> int;
def ext_status_text -> str;
def ext_footer_text -> str;
def ext_title_text -> str;
def ext_ui_snapshot -> dict[str, any];
def apply_theme_event(owner: str, event: dict[str, any]) -> dict[str, any];
def reset_ext_ui;
