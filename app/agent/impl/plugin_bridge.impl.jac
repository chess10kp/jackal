impl create_bridge(session_id: str) -> PluginBridge {
    return new_bridge(
        session_id,
        BridgeLoopHooks(
            context_gate=context_gate,
            tool_call_gate=tool_call_gate,
            tool_result_gate=tool_result_gate,
            fire_hook=fire_hook,
        ),
    );
}
