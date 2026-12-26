"""Live shell state for the TUI, holding transcript, streaming, window, slash-command and file-explorer settings."""

import from osprey.ui.input { InputNormalizer }
import from osprey.ui.renderer { Renderer }
import from osprey.ui.runtime { UiSession }
import from osprey.ui.screen { ShellScreen }
import from osprey.ui.terminal { Terminal }
import from osprey.ui.transcript { TranscriptMessage, TranscriptProjection }

glob _EXPLORER_SKIP_DIRS: list[str] = [
         "node_modules",
         "__pycache__",
         ".git",
         ".jac",
         ".jackal",
         ".venv",
         "venv",
         ".mypy_cache",
         ".pytest_cache",
     ],
     _EXPLORER_MAX_FILES: int = 400,
     _EXPLORER_MAX_DEPTH: int = 6;

glob _QUOTED_MENTION_PATTERN: str = r'@"([^"]+)"(?::(\d+)(?:-(\d+))?)?';

glob SLASH_BUILTINS: dict[str, str] = {
    "exit": "quit jackal",
    "quit": "quit jackal",
    "help": "list commands",
    "clear": "clear conversation history (starts a new session)",
    "new": "start a new session",
    "compact": "summarize older history to free context",
    "reload": "reload skills and rules from disk",
    "context": "show context-window usage",
    "logout": "remove a stored provider credential",
    "abort": "abort the active turn",
    "login": "configure provider authentication",
    "connect": "reuse pi's stored connections (credentials, models, MCP)",
    "sessions": "list saved sessions",
    "resume": "resume a saved session",
    "tree": "show the session tree or switch to an entry",
    "branch": "branch from a session entry",
    "fork": "copy a branch to a new session",
    "clone": "duplicate the current session",
    "label": "label a session entry",
    "jobs": "list jobs or inspect one (/jobs ID)",
    "agents": "list saved agents or inspect one (/agents ID)",
    "send": "message an agent (/send ID TEXT)",
    "cancel": "cancel a background job (/cancel ID)",
    "settings": "view or change persistent defaults",
    "worktree": "list, create or remove isolated Git worktrees",
    "package": "install, list, update or remove extension packages",
    "permissions": "show the active tool policy",
    "commit": "preview or apply a selective Git commit",
    "export": "export transcript to markdown",
    "model": "show or set the model",
    "commands": "list extension commands",
    "shortcuts": "list extension shortcuts",
    "tasks": "list project tasks",
    "checkpoint": "create a checkpoint (/checkpoint NAME)",
    "checkpoints": "browse and restore checkpoints",
    "explorer": "multi-select files as @mentions",
    "mcp": "show MCP server status (/mcp restart NAME)",
    "skills": "list available skills (/skill:name)",
};

obj LiveShell {
    has session: UiSession,
        shell: ShellScreen,
        proj: TranscriptProjection,
        renderer: Renderer,
        term: Terminal,
        normalizer: InputNormalizer,
        messages: list[TranscriptMessage] = [],
        rev: int = 0,
        msg_n: int = 0,
        phase: str = "ready",
        stream_full: str = "",
        stream_shown: int = 0,
        stream_msg_id: str = "",
        stream_tick: int = 0,
        turn_started: float = 0.0,
        ext_title_applied: str = "",
        spin_i: int = 0,
        running: bool = True,
        dirty: bool = True,
        columns: int = 80,
        rows: int = 24,
        evq: any = None,
        worker: any = None,
        tool_msg_id: str = "",
        windows: list[WindowState] = [],
        cmd_q: any = None,
        permission_request: any = None,
        auth_flow: dict[str, any] = {},
        auth_data: dict[str, any] = {},
        slash_sel: int = 0,
        slash_dismissed: str = "",
        mention_dismissed: str = "",
        queued_steer: int = 0,
        queued_follow: int = 0,
        session_booted: bool = False,
        jobs_chip: str = "";
}
