impl suggested_model -> str {
    for prov in PROVIDER_ROUTES {
        pid = str(prov);
        if pid == "mock" or pid == "openai" or pid == "openrouter" {
            continue;
        }
        if not route_available(pid) {
            continue;
        }
        raw: any = PROVIDER_ROUTES[prov];
        route: dict[str, any] = raw if isinstance(raw, dict) else {};
        models: any = route.get("models", []);
        if not isinstance(models, list) or not models {
            continue;
        }
        if not provider_configured(pid) {
            continue;
        }
        return pid + "/" + str(models[0]);
    }
    if route_available("openrouter") {
        return "openrouter/anthropic/claude-sonnet-5";
    }
    return "openai/gpt-6-sol";
}
