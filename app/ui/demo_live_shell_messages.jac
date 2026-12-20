"""Appends and rewrites demo live shell transcript turns, assigning message IDs and committing revisions."""

import from osprey.ui.demo_live_shell_model { LiveShell }
import from osprey.ui.transcript { TranscriptMessage, apply_transcript_revision }

def _next_id(app: LiveShell) -> str;

def _commit_messages(app: LiveShell);

def _push_turn(app: LiveShell, role: str, body: str) -> str;

def _rewrite_turn(app: LiveShell, message_id: str, role: str, body: str);
