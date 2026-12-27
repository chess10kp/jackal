"""The provider routes, and whether each is on and has a credential."""

import os;

glob PROVIDER_ROUTES: dict[str, dict[str, any]] = {
    "openai": {
        "description": "Continue with ChatGPT",
        "base_url": "https://api.openai.com/v1",
        "base_url_env": "",
        "key_env": "",
        "authType": "oauth",
        "models": [],
    },
    "openrouter": {
        "description": "OpenRouter multi-provider gateway",
        "base_url": "https://openrouter.ai/api/v1",
        "base_url_env": "",
        "key_env": "OPENROUTER_API_KEY",
        "models": ["anthropic/claude-sonnet-5", "openai/gpt-5"],
    },
    "anthropic": {
        "description": "Anthropic (Claude Pro/Max)",
        "base_url": "https://api.anthropic.com/v1",
        "base_url_env": "",
        "key_env": "ANTHROPIC_API_KEY",
        "authType": "oauth",
        "models": ["claude-sonnet-5", "claude-opus-5-6", "claude-haiku-4-5"],
    },
    "deepseek": {
        "description": "DeepSeek API",
        "base_url": "https://api.deepseek.com/v1",
        "base_url_env": "",
        "key_env": "DEEPSEEK_API_KEY",
        "models": ["deepseek-chat", "deepseek-reasoner"],
    },
    "zai": {
        "description": "Z.ai GLM models (OpenAI-compatible)",
        "base_url": "https://api.z.ai/api/paas/v4",
        "base_url_env": "",
        "key_env": "ZAI_API_KEY",
        "models": ["glm-4.6", "glm-4.5", "glm-4.5-air"],
    },
    "openai_compat": {
        "description": "Any OpenAI-compatible chat-completions endpoint",
        "base_url": "https://api.openai.com/v1",
        "base_url_env": "OPENAI_COMPAT_BASE",
        "key_env": "OPENAI_API_KEY",
        "models": ["gpt-4o", "gpt-4o-mini"],
    },
    "mock": {
        "description": "Local mockllm (no network, no credential)",
        "base_url": "local://mockllm",
        "base_url_env": "",
        "key_env": "",
        "models": ["mock"],
    },
};

glob OPT_IN_ROUTES: dict[str, str] = {"openrouter": "JACKAL_ENABLE_OPENROUTER"};

def route_available(provider: str) -> bool;

def provider_configured(provider: str) -> bool;
