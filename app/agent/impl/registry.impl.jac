impl create_registry -> ToolRegistry {
    return ToolRegistry(policy=load_permissions());
}

impl register_native(
    reg: ToolRegistry,
    name: str,
    description: str,
    parameters: dict[str, any],
    handler: Callable[[dict[str, any]], str],
) -> RegisteredTool {
    if not name {
        raise ValueError("tool name must not be empty");
    }
    if handler is None {
        raise ValueError("native tool requires a handler");
    }
    ent = RegisteredTool(
        name=name,
        description=description,
        parameters=parameters,
        handler=handler,
    );
    reg.tools[name] = ent;
    return ent;
}

impl register_native_spec(reg: ToolRegistry, spec: ToolSpec) -> RegisteredTool {
    if spec.handler is None {
        raise ValueError("native ToolSpec requires a handler");
    }
    return register_native(reg, spec.name, spec.description, spec.parameters, spec.handler);
}

impl get_tool(reg: ToolRegistry, name: str) -> RegisteredTool | None {
    if name in reg.tools {
        return reg.tools[name];
    }
    return None;
}

impl unregister(reg: ToolRegistry, name: str) -> bool {
    if name in reg.tools {
        del reg.tools[name];
        return True;
    }
    return False;
}

impl as_tool_specs(reg: ToolRegistry) -> list[ToolSpec] {
    out: list[ToolSpec] = [];
    for (_name, ent) in reg.tools.items() {
        out.append(
            make_tool_spec(
                name=ent.name,
                description=ent.description,
                parameters=ent.parameters,
                handler=ent.handler,
            ),
        );
    }
    return out;
}

impl openai_tools(reg: ToolRegistry) -> list[dict[str, any]] {
    defs: list[dict[str, any]] = [];
    for (_name, ent) in reg.tools.items() {
        defs.append({
            "type": "function",
            "function": {
                "name": ent.name,
                "description": ent.description,
                "parameters": ent.parameters,
            },
        });
    }
    return defs;
}

impl invoke(reg: ToolRegistry, name: str, args: dict[str, any]) -> str {
    ent = get_tool(reg, name);
    if ent is None {
        return f"ERROR: unknown tool {name}";
    }
    policy = reg.policy if reg.policy is not None else load_permissions();
    denied = permission_error(policy, name, args, reg.approve);
    if denied {
        return denied;
    }
    if ent.handler is None {
        return f"ERROR: native tool {name} has no handler";
    }
    try {
        return str(ent.handler(args));
    } except Exception as e {
        log_exception("registry.invoke", e, {"tool": name});
        return f"ERROR: {e}";
    }
}
