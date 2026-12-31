"""Conversation transcripts and crash recovery checkpoints."""

import json;
import os;
import tempfile;
import time;

obj ConversationStore {
    has cwd: str,
        sid: str;

    def path -> str;
    def partial_path -> str;
    def load -> list[dict[str, any]];
    def save(messages: list[dict[str, any]]);
    def checkpoint(text: str);
    def recover -> str;
    def _read -> dict[str, any];
    def clear_checkpoint;
}

def read_transcript(path: str, sid: str) -> dict[str, any];
def stable_message(msg: dict[str, any]) -> str;
def write_atomic(path: str, text: str);
