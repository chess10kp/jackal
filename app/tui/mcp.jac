"""MCP server status window rows, per-server action menus, and add-server form fields and summaries for the TUI."""

def mcp_window_rows(
    specs: dict[str, list[str]], status: dict[str, dict[str, any]]
) -> dict[str, list[str]];
def _mcp_window_state(
    specs: dict[str, list[str]], status: dict[str, dict[str, any]]
) -> WindowState;
def mcp_action_labels(server: str, state: str) -> list[str];
def mcp_action_ids(server: str, state: str) -> list[str];
def mcp_add_field_labels(kind: str) -> list[str];
def mcp_add_rows(
    labels: list[str], values: list[str], focus: int
) -> list[str];
def mcp_add_summary(kind: str, values: list[str], scope: str) -> dict[str, str];
def mcp_window_mode(win: WindowState) -> dict[str, any];
def mcp_set_mode(win: WindowState, payload: dict[str, any]) -> any;
