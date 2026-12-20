"""Demo helpers that install the shell screen layout contracts and paint header, transcript, status, and overlay."""

import from osprey.ui.layout_types { LayoutSpec, fill_axis, fixed_axis, grow_axis }
import from osprey.ui.renderer { Renderer, mark_layout_dirty, mark_semantic_dirty, set_node_content, set_node_contract }
import from osprey.ui.screen { ShellScreen }

def _install_shell_layout(renderer: Renderer, shell: ShellScreen, columns: int, rows: int);

def _paint_shell(
    renderer: Renderer,
    shell: ShellScreen,
    header_line: str,
    transcript_lines: list[str],
    status_line: str,
    prompt_lines: list[str],
    overlay_lines: list[str] | None = None,
);
