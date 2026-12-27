"""Reads model preferences from Pi's settings and model store; never its credentials or endpoints."""

import os;
import json;

def pi_settings_path -> str;

def pi_settings -> dict[str, any];

def pi_models_store_path -> str;

def pi_models_store -> any;

def pi_provider_models(provider: str) -> list[str];

def pi_default_model -> str;

def pi_suggested_model -> str;
