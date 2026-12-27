"""Verifies fusion candidates and picks a passing patch."""

def verify_candidate(workspace: str, command: str, cancel: any) -> dict[str, any];
def select_candidate(rows: list[dict[str, any]]) -> int;
