"""Runs an end-to-end demo of the main shell UI, exercising transcript, streaming, and rendering, and reports results."""

import from osprey.ui.bindings { is_empty }
import from osprey.ui.inspect { dump_bindings, dump_graph, dump_lifetimes, validate_invariants }
import from osprey.ui.layout_types { LayoutSpec, fill_axis, fixed_axis, grow_axis }
import from osprey.ui.model { node_id }
import from osprey.ui.progress_bar { ProgressBar, SetProgress, render_progress }
import from osprey.ui.renderer { create_renderer, frame_used_full_clear, mark_layout_dirty, mark_semantic_dirty, render_frame, request_cursor, set_node_content, set_node_contract }
import from osprey.ui.runtime { create_session, dispose_session }
import from osprey.ui.runtime_jids { ui_jids_reachable_from_persistent_root }
import from osprey.ui.screen { build_main_shell, install_shell_contracts, shell_close_approval, shell_ids, shell_insert_text, shell_open_approval, shell_resize, shell_submit }
import from osprey.ui.transcript { TranscriptMessage, apply_transcript_revision, bind_transcript, materialize_visible, set_follow_tail }
import from osprey.ui.virtual_terminal { VirtualTerminal }
import from time { perf_counter }

obj DemoStep {
    has name: str,
        ok: bool,
        detail: str = "";
}

obj DemoReport {
    has passed: bool = False,
        steps: list[DemoStep] = [],
        cells_written_total: int = 0,
        coalesced_deltas: int = 0,
        frames_rendered: int = 0,
        invariant_findings: int = 0,
        stable_ids: bool = False,
        disposed_clean: bool = False,
        latency_ms: float = 0.0,
        last_frame: str = "",
        graph_dump: str = "",
        binding_dump: str = "";
}

def _step(demo: DemoReport, name: str, ok: bool, detail: str = "");

def _frame_text(rows: list[str]) -> str;
def run_complex_shell_demo(columns: int = 80, rows: int = 24, verbose: bool = False) -> DemoReport;
def format_demo_report(demo: DemoReport) -> str;

with entry {
    demo = run_complex_shell_demo(verbose=False);
    print(format_demo_report(demo));
    if not demo.passed {
        failed = [s.name for s in demo.steps if not s.ok];
        raise SystemExit("demo failed: " + ", ".join(failed));
    }
}
