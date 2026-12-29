"""Paints pickers, modals and popups over the transcript."""

import from osprey.ui.cells { CellBuffer, TextSpan, attrs_eq, buffer_blit_spans, create_buffer, diff_buffers_ansi }
import from osprey.ui.layout_types_core { Rect }
import from osprey.ui.terminal { synchronized_write }
import from osprey.ui.fuzzy { fuzzy_rank }
import from osprey.ui.layout { LayoutSpec, OverlayAnchor, fill_axis, fixed_axis }
import from osprey.ui.model { UiNode, node_id }
import from osprey.ui.paint_style { LinePaint, line_paints, paint_at, paint_line_spans, set_line_paints }
import from osprey.ui.renderer { mark_layout_dirty, mark_semantic_dirty, render_frame, request_cursor, set_node_content, set_node_contract }
import from osprey.ui.transcript { visible_line_roles, visible_lines }
import from osprey.ui.width { display_width, truncate_text }
import os;
def _ui_modal_lines(app: LiveShell) -> list[str];
def _picker_popup_rows(app: LiveShell) -> list[str];
def _ui_select_popup_rows(app: LiveShell) -> list[str];
def _paint_overlay(app: LiveShell, lines: list[str], outer_width: int = 48);
def _model_completion_candidates(prefix: str) -> list[list[str]];
def _skill_completion_candidates(prefix: str) -> list[list[str]];
def _slash_command_candidates(prefix: str) -> list[list[str]];
def _popup_suppressed(raw: str, dismissed: str) -> bool;
def _slash_popup_state(app: LiveShell) -> list[list[str]] | None;
def _slash_popup_pick(matches: list[list[str]], draft: str, sel: int) -> tuple[str, bool];
def _slash_popup_rows(app: LiveShell, matches: list[list[str]]) -> list[str];

def _transcript_lines(app: LiveShell) -> list[str];

def _paint(app: LiveShell);

def _same_row(a: list[TextSpan], b: list[TextSpan]) -> bool;
def _shell_rows(app: LiveShell) -> list[list[TextSpan]];
def _patch_rows(app: LiveShell, previous: CellBuffer, rows: list[list[TextSpan]]);

def _render(app: LiveShell);
