"""N1 acceptance scenarios for the TUI shell covering first paint, resize, cancel, escape timeout and terminal restore."""

import from osprey.ui.host { create_host_loop, host_events_to_effects, note_interrupt, run_host_tick }
import from osprey.ui.input { InputNormalizer, KeyEvent }
import from osprey.ui.layout_types { LayoutSpec, fill_axis, fixed_axis, grow_axis }
import from osprey.ui.renderer { Renderer, create_renderer, mark_semantic_dirty, render_frame, set_node_content, set_node_contract }
import from osprey.ui.runtime { create_session, dispose_session }
import from osprey.ui.screen { ShellScreen, build_main_shell, shell_cancel, shell_ids, shell_insert_text, shell_resize }
import from osprey.ui.terminal { ProcessTerminal }
import from osprey.ui.virtual_terminal { VirtualTerminal }

obj N1Result {
    has name: str = "",
        ok: bool = False,
        detail: str = "";
}

def _check(name: str, ok: bool, detail: str = "") -> N1Result;

def _wire_shell_content(renderer: Renderer, shell: ShellScreen, transcript: str, prompt: str);

def scenario_first_paint_no_full_clear -> N1Result;

def scenario_resize_mid_stream -> N1Result;

def scenario_cancel_clears_draft -> N1Result;

def scenario_protocol_cancel_drive -> N1Result;

def scenario_esc_timeout -> N1Result;

def scenario_host_interrupt_effect -> N1Result;

def scenario_restore_idempotent -> N1Result;

def scenario_process_terminal_flag_restore -> N1Result;

def scenario_pty_soak_virtual -> N1Result;

def scenario_second_frame_retained -> N1Result;

def run_n1_acceptance -> bool;

test "n1 acceptance suite passes" {
    assert run_n1_acceptance();
}

with entry {
    ok = run_n1_acceptance();
    if not ok {
        raise SystemExit(1);
    }
}
