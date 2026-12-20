"""Reads pi agent settings and models.json to resolve the default model, OpenAI base URL, and provider model lists."""

import os;
import json;

def pi_settings_path -> str;

def pi_settings -> dict[str, any];

def pi_models_json_path -> str;

def pi_models_openai_base -> str;

def pi_models_store_path -> str;

def pi_models_store -> any;

def pi_provider_models(provider: str) -> list[str];

def pi_default_model -> str;

def pi_suggested_model -> str;
