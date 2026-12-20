"""Interactive TTY demo of the live shell UI with simulated assistant streaming, approval prompts, and resize handling."""

import from osprey.ui.demo_live_shell_model { LiveShell, make_live_shell }
import from osprey.ui.editor { editor_backspace, editor_history_next, editor_history_prev }
import from osprey.ui.input { HostEvent, InputNormalizer, KeyEvent, PasteEvent, TextEvent, coalesce_events }
import from osprey.ui.layout_types { LayoutSpec, fill_axis, fixed_axis, grow_axis }
import from osprey.ui.progress_bar { ProgressBar, SetProgress }
import from osprey.ui.renderer { Renderer, create_renderer, mark_layout_dirty, mark_semantic_dirty, render_frame, request_cursor, set_node_content, set_node_contract }
import from osprey.ui.runtime { UiSession, create_session, dispose_session }
import from osprey.ui.screen { ShellScreen, build_main_shell, install_shell_contracts, shell_cancel, shell_close_approval, shell_insert_text, shell_open_approval, shell_resize, shell_submit }
import from osprey.ui.terminal { ProcessTerminal, read_terminal_size }
import from osprey.ui.transcript { TranscriptMessage, TranscriptProjection, apply_transcript_revision, bind_transcript, materialize_visible, set_follow_tail }
import from osprey.ui.width { display_width, truncate_text }
import sys;

glob SPINNER = ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"];

def _apply_resize(app: LiveShell, columns: int, rows: int);

def _begin_assistant_reply(app: LiveShell, user_text: str);

def _tick_stream(app: LiveShell);

def _accept_approval(app: LiveShell);

def _reject_approval(app: LiveShell);
def _history_up(app: LiveShell);

def _history_down(app: LiveShell);

def _handle_key(app: LiveShell, key: str);

def _handle_host_events(app: LiveShell, events: list[HostEvent]);

def create_live_shell -> LiveShell;

def run_live_shell_demo;

with entry {
    if not sys.stdin.isatty() or not sys.stdout.isatty() {
        print("demo_live_shell needs a real TTY.");
        print("  JACPATH=. jac run ui/demo_live_shell.jac");
        raise SystemExit(1);
    }
    run_live_shell_demo();
}
