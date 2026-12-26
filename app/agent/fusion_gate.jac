"""Verify isolated fusion candidates and choose a passing patch from a finished group."""

def verify_candidate(workspace: str, command: str, cancel: any) -> dict[str, any];
def select_candidate(rows: list[dict[str, any]]) -> int;
