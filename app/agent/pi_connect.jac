import os;

def pi_config_paths -> dict[str, str];

def pi_config_present -> list[str];

def connect_from_pi(provider: str = "") -> dict[str, any];

def prune_duplicate_credentials -> list[str];

def pi_connected(provider: str) -> bool;

def format_connect_report(result: dict[str, any]) -> str;
