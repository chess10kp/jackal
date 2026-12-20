"""Renders the demo live shell's layout, header, status spinner, prompt, approval, and transcript into terminal frames."""

import from osprey.ui.demo_live_shell_model { LiveShell }
import from osprey.ui.layout_types { LayoutSpec, fill_axis, fixed_axis, grow_axis }
import from osprey.ui.renderer { mark_layout_dirty, mark_semantic_dirty, render_frame, request_cursor, set_node_content, set_node_contract }
import from osprey.ui.transcript { materialize_visible }
import from osprey.ui.width { display_width, truncate_text }

glob SPINNER = ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"];

def _rule(width: int, ch: str = "─") -> str;

def _pad_to(text: str, width: int) -> str;
def _meter(value: float, width: int) -> str;

def _install_layout(app: LiveShell);

def _header_lines(app: LiveShell) -> list[str];

def _status_line(app: LiveShell) -> str;

def _prompt_lines(app: LiveShell) -> list[str];

def _approval_lines(app: LiveShell) -> list[str];

def _transcript_lines(app: LiveShell) -> list[str];

def _paint(app: LiveShell);

def _render(app: LiveShell);
