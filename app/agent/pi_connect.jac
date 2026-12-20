"""Imports Pi agent credentials and config into Jackal, pruning duplicate auth entries and reporting account status."""

import os;
import json;
import base64;

def pi_config_paths -> dict[str, str];

def pi_config_present -> list[str];

def connect_from_pi(provider: str = "") -> dict[str, any];

def prune_duplicate_credentials -> list[str];

def pi_connected(provider: str) -> bool;

def format_connect_report(result: dict[str, any]) -> str;

def _jwt_claim(token: str, claim: str) -> str;

def pi_account_status(provider: str = "") -> any;

def _pi_scope_list(raw: any) -> list[str];

def import_pi_accounts(format: str = "provider") -> list[str];
