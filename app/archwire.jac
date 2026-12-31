graph layers {
    """Base utilities, stores, integrations and UI primitives others build on."""
    layer foundation {
        """The session lock, preferences, permissions and path boundaries."""
        layer preferences {
            agent.sync | agent.user_settings | agent.path_guard | agent.permissions | agent.preflight;
        }
        """Auth stubs, context input, extension config, interactions, logging."""
        layer core_services {
            agent.auth_network | agent.context_input | agent.context_usage | agent.ext_resources | agent.extensions | agent.extension_packages | agent.fake_host_types | agent.interactions | agent.json_pretty | agent.logging;
        }
        """MCP clients, identity and trust checks, session entries, skills."""
        layer integration_services {
            agent.mcp | agent.mcp_admin | agent.mcp_auth | agent.pi_compat | agent.project_trust | agent.protocol | agent.session_entries | agent.skills_support | agent.sse_test_server;
        }
        """Leaf modules: prompts, tool specs, formatting, theme and pickers."""
        layer core_primitives {
            agent.system | agent.tool_spec | e2e.harness | run | tui.format | tui.model_picker_ids | tui.overlays | tui.popup_pick | tui.preview | tui.theme;
        }
        """Credential, checkpoint and extension stores, plugin host support."""
        layer support_services {
            tui.window | ui.demo_complex_shell_render | ui.demo_live_shell_render | agent.auth_credentials | agent.checkpoints | agent.ext_ui_state | agent.fake_host | agent.openai_accounts | agent.pi_extensions | agent.plugin_bridge_support;
        }
    }
    """Agent services, sessions, auth, transports, plugin bridge and e2e tests."""
    layer runtime_services {
        """Tools, session storage, skill lookup, tasks, web access, e2e tests."""
        layer services_and_tests {
            agent.anthropic_login | agent.registry | agent.sessions_core | agent.skills_discovery | agent.tasks | agent.web_tools | e2e.driver | e2e.scenarios | e2e.integrations | e2e.tui;
        }
        """Shell state, MCP panels, demos, OpenAI clients and plugin bridge I/O."""
        layer shell_integrations {
            tui.mcp | tui.state | ui.demo_complex_shell | ui.demo_live_shell_messages | ui.n1_acceptance | agent.auth_display | agent.openai_login | agent.openai_responses | agent.plugin_bridge_io | agent.plugin_bridge_traffic;
        }
        """Auth, provider routes, sessions, skills, tools and the plugin host."""
        layer agent_services {
            agent.provider_routes | agent.sessions_maintenance | agent.tools | ui.demo_live_shell | agent.auth_flow | agent.pi_settings | agent.plugin_bridge_host | agent.sessions | agent.skills | agent.auth;
        }
        """Session state, LLM transports and the plugin bridge's routing."""
        layer plugin_routing {
            agent.session_state | agent.plugin_bridge_ctx | agent.plugin_bridge_core | agent.plugin_bridge_extensions | agent.plugin_bridge_hooks | agent.plugin_bridge_ui | agent.plugin_bridge_features | agent.plugin_bridge | agent.llm_transport | agent.plugin_hooks_events;
        }
        """Execution controls shared by foreground turns and background workers."""
        layer execution {
            agent.agent_context | agent.session_agent_context;
            agent.turn_control | agent.jobs | agent.agent_sessions | agent.language_server | agent.worktrees | agent.selective_commit | agent.fusion_gate;
        }
    }
    """LLM access, agent sessions and the interactive terminal shell built on them."""
    layer agent_runtime {
        """Headless agent and command-line frontend."""
        layer coding {
            core.storage | core.session | agent.agent_tools | core.native_tools | cli.launch;
        }
        """LLM loop, model catalogs, compaction, session config and subagents."""
        layer llm_runtime {
            agent.extension_transport;
            agent.llm_loop | agent.model_catalog | agent.llm | agent.auth_env | agent.compaction | agent.session_config | agent.subagents | agent.chains;
        }
        """Session lifecycle and turns, live shell runtime, windows, pickers."""
        layer session_shell {
            agent.fusion | agent.session_commands | agent.session_lifecycle | agent.session_turn | agent.session | tui.core | ui.keybinding_probe | tui.runtime | tui.windows | tui.picker_base;
        }
        """Live terminal shell: input, overlays, slash commands and harness."""
        layer interactive_shell {
            e2e.ablation | e2e.runner | tui.context | tui.overlay | tui.picker_actions | tui.commands | tui.input | tui.shell | tui.harness | tui.launch;
        }
    }
}

graph import {
    edge From_agent_services: agent_services --> coding | execution | interactive_shell | llm_runtime | plugin_routing | session_shell;
    edge From_execution: execution --> coding | llm_runtime | session_shell;
    edge From_preferences: preferences --> core_services | integration_services | core_primitives | support_services | services_and_tests | shell_integrations | agent_services | plugin_routing | execution | llm_runtime | session_shell | interactive_shell;
    edge From_core_primitives: core_primitives --> coding | agent_services | interactive_shell | llm_runtime | services_and_tests | session_shell | shell_integrations | support_services;
    edge From_core_services: core_services --> agent_services | execution | interactive_shell | llm_runtime | plugin_routing | services_and_tests | session_shell | shell_integrations | support_services;
    edge From_foundation: foundation --> agent_runtime | runtime_services;
    edge From_integration_services: integration_services --> coding | agent_services | interactive_shell | llm_runtime | plugin_routing | services_and_tests | session_shell | shell_integrations | support_services;
    edge From_llm_runtime: llm_runtime --> coding | interactive_shell | session_shell;
    edge From_plugin_routing: plugin_routing --> coding | execution | interactive_shell | llm_runtime | session_shell;
    edge From_runtime_services: runtime_services --> agent_runtime;
    edge From_services_and_tests: services_and_tests --> coding | agent_services | execution | interactive_shell | llm_runtime | plugin_routing | session_shell | shell_integrations;
    edge From_coding: coding --> session_shell;
    edge From_session_shell: session_shell --> interactive_shell;
    edge From_shell_integrations: shell_integrations --> agent_services | interactive_shell | plugin_routing | session_shell;
    edge From_support_services: support_services --> agent_services | interactive_shell | llm_runtime | plugin_routing | session_shell | shell_integrations | services_and_tests;

    agent.session_entries ++> core.storage { branch_context, encode_session_text, entry_id_of, leaf_id_of, make_header, make_message_entry, read_session_file }
    agent.sessions_core ++> core.storage { is_valid_session_id }
    core.storage ++> core.session { ConversationStore }
    core.storage ++> cli.launch { ConversationStore }
    agent.turn_control ++> core.session { TurnCancel }
    agent.system ++> core.session { SYSTEM_PROMPT }
    agent.registry ++> agent.agent_context { ToolRegistry }
    agent.agent_context ++> agent.agent_tools { AgentContext, resolve_context, context_cwd, context_owner }
    agent.agent_context ++> agent.agent_sessions { AgentContext, resolve_context, context_cwd }
    agent.agent_context ++> agent.jobs { AgentContext, resolve_context, context_owner }
    agent.agent_context ++> agent.session_agent_context { AgentContext }
    agent.session_agent_context ++> agent.session_lifecycle { session_agent_context }
    agent.session_agent_context ++> agent.session_commands { session_agent_context }
    agent.session_agent_context ++> agent.fusion { session_agent_context }
    agent.agent_context ++> core.native_tools { AgentContext, resolve_context, context_cwd, context_owner }
    agent.registry ++> core.native_tools { ToolRegistry, get_tool, register_native }
    agent.tools ++> core.native_tools { default_registry }
    core.native_tools ++> agent.session_lifecycle { native_tools }
    core.native_tools ++> cli.launch { native_tools }
    agent.agent_context ++> cli.launch { AgentContext }
    agent.jobs ++> cli.launch { shutdown_jobs }
    agent.language_server ++> cli.launch { stop_language_servers }
    agent.tools ++> core.session { default_registry }
    agent.registry ++> core.session { ToolRegistry }
    agent.llm_loop ++> core.session { react_loop }
    agent.llm_transport ++> core.session { Transport }
    core.session ++> cli.launch { CodingSession, ScriptedReply }
    agent.llm_transport ++> cli.launch { Transport, credential_error, make_transport }
    agent.auth_env ++> cli.launch { hydrate_auth_environment }
    agent.sync ++> agent.checkpoints { released }
    agent.sync ++> agent.context_input { released }
    agent.sync ++> agent.extension_packages { released }
    agent.sync ++> agent.fusion { session_lock }
    agent.sync ++> agent.interactions { session_lock }
    agent.sync ++> agent.jobs { released, start_session_thread, join_thread, session_lock, session_event }
    agent.sync ++> agent.language_server { released, pause, start_session_thread, session_lock, session_event }
    agent.sync ++> agent.llm_loop { pause, start_session_thread, join_thread }
    agent.sync ++> agent.llm_transport { released }
    agent.sync ++> agent.mcp { released, start_session_thread, session_lock, session_event }
    agent.sync ++> agent.mcp_auth { released, pause, start_session_thread }
    agent.sync ++> agent.model_catalog { released, start_session_thread }
    agent.sync ++> agent.openai_accounts { released }
    agent.sync ++> agent.openai_login { released, held, start_session_thread, session_lock, pause }
    agent.sync ++> agent.anthropic_login { released, session_lock }
    agent.auth_credentials ++> agent.anthropic_login { resolve_auth_path, load_auth_file, save_auth_file, credential_get, credential_set, now_ms }
    agent.sync ++> agent.openai_responses { released }
    agent.sync ++> agent.permissions { session_lock }
    agent.sync ++> agent.plugin_bridge_host { released }
    agent.sync ++> agent.plugin_bridge_io { released, pause, start_session_thread, session_lock, session_event }
    agent.sync ++> agent.selective_commit { released }
    agent.sync ++> agent.session_config { pause, start_session_thread, session_lock }
    agent.sync ++> agent.session_lifecycle { pause, start_session_thread, join_thread }
    agent.sync ++> agent.session_state { SessionThread }
    agent.sync ++> agent.sse_test_server { released, held, start_session_thread }
    agent.sync ++> agent.tools { released, let_others_run, session_lock, pause, start_session_thread, join_thread }
    agent.sync ++> agent.web_tools { released }
    agent.sync ++> agent.worktrees { released }
    agent.sync ++> e2e.harness { released, pause, start_session_thread, session_lock }
    agent.sync ++> tui.commands { start_session_thread }
    agent.sync ++> tui.context { released }
    agent.sync ++> tui.harness { pause, join_session_threads }
    agent.sync ++> tui.runtime { start_session_thread }
    agent.sync ++> tui.shell { released, session_event }
    agent.agent_tools ++> core.native_tools { register_agent_tools }
    agent.user_settings ++> agent.permissions { user_settings_path }
    agent.permissions ++> agent.registry { ToolPolicy, load_permissions, permission_error }
    agent.permissions ++> agent.llm_loop { load_permissions, permission_error }
    agent.permissions ++> agent.session_commands { permissions_summary }
    agent.extension_packages ++> agent.session_commands { package_command }
    agent.extensions ++> agent.extension_packages { ExtensionDecl }
    include agent.extension_packages ++> agent.pi_extensions { pi_extension_entry, PI_EXTENSION_SUFFIXES, installed_package_decls }
    agent.tools ++> agent.llm_loop { get_tool_workspace, set_tool_workspace, _TOOL_SCOPE }
    agent.path_guard ++> agent.preflight { path_inside }
    agent.user_settings ++> agent.preflight { user_settings_path }
    agent.sync ++> agent.preflight { released }
    agent.preflight ++> agent.llm_loop { preflight_context, with_preflight }
    agent.preflight ++> agent.tools { observe_command }
    agent.path_guard ++> agent.tools { path_inside }
    agent.path_guard ++> agent.worktrees { path_inside }
    agent.path_guard ++> agent.selective_commit { path_inside }
    agent.path_guard ++> agent.extension_packages { path_inside }
    agent.tools ++> agent.worktrees { _EDIT_LOCK, _ACTIVE_WORKSPACES, _sandbox_root, _git_child_env }
    agent.tools ++> agent.agent_tools { set_tool_workspace, default_registry }
    agent.tools ++> agent.selective_commit { resolve_path, _git_child_env, _sandbox_root }
    agent.worktrees ++> agent.agent_tools { create_worktree, _worktree_dir, _managed_worktrees }
    agent.sessions_core ++> agent.agent_sessions { _sessions_dir }
    agent.agent_sessions ++> agent.agent_tools { agent_resume_record, agent_checkpoint, agent_transition }
    agent.agent_sessions ++> agent.jobs { agent_job_view }
    agent.agent_sessions ++> agent.session_commands { agent_sessions_command }
    agent.worktrees ++> agent.session_commands { worktree_command }
    agent.jobs ++> agent.fusion_gate { _run_command }
    agent.agent_tools ++> agent.fusion { _prepare_subagent, _run_subagent }
    agent.jobs ++> agent.fusion { submit_job, cancel_job }
    agent.worktrees ++> agent.fusion { fusion_base, create_candidate, candidate_patch, apply_candidate }
    agent.fusion_gate ++> agent.fusion { verify_candidate, select_candidate }
    agent.fusion ++> agent.session_commands { fusion_command }
    agent.selective_commit ++> agent.session_commands { commit_command }
    agent.selective_commit ++> core.native_tools { commit_tool, commit_parameters }
    agent.auth ++> agent.auth_env { load_auth_file, save_auth_file, resolve_auth_path, stored_api_key, credential_remove, has_credential }
    include agent.auth ++> tui.picker_actions { load_auth_file, save_auth_file, resolve_auth_path, credential_set, stored_api_key, get_auth_status, transition_auth_flow, initial_auth_flow_state, format_provider_label, oauth_start_login }
    include agent.auth_credentials ++> agent.auth { AUTH_FILE_NAME, DEFAULT_AGENT_DIR_NAME, KNOWN_AUTH_TYPES, OAUTH_REQUIRED_KEYS, _path_abspath, _path_expanduser, _path_dirname, _file_chmod, resolve_auth_path, load_auth_file, save_auth_file, validate_credential, credential_get, credential_set, credential_remove, has_credential, now_ms, is_expired, stored_api_key, get_auth_status }
    agent.auth_credentials ++> agent.auth_display { KNOWN_AUTH_TYPES }
    include agent.auth_credentials ++> agent.auth_flow { KNOWN_AUTH_TYPES }
    agent.auth_credentials ++> agent.pi_settings { pi_agent_dir }
    agent.auth_credentials ++> agent.provider_routes { has_credential, load_auth_file, resolve_auth_path }
    include agent.auth_display ++> agent.auth { redact_secret, redact_credential, validate_provider_entry, login_kind, needs_oauth, validate_model_entry, filter_providers_by_query, filter_models_by_query, format_provider_label, format_model_label }
    agent.auth_display ++> agent.auth_flow { validate_provider_entry, validate_model_entry }
    agent.auth_env ++> tui.commands { logout_provider, stored_providers }
    agent.auth_env ++> tui.picker_actions { hydrate_auth_environment, note_hydrated }
    include agent.auth_flow ++> agent.auth { initial_auth_flow_state, step_is_pending, transition_auth_flow }
    include agent.auth_network ++> agent.auth { oauth_refresh_credentials, oauth_start_login }
    agent.checkpoints ++> tui.picker_actions { create_checkpoint, list_checkpoints, load_checkpoint, restore_checkpoint_files, format_checkpoint_overlay_row }
    include agent.compaction ++> agent.session { load_project_config, resolve_auto_compact_config, compute_context_usage, should_auto_compact, build_mechanical_summary, summarize_for_compaction }
    agent.compaction ++> agent.session_config { load_project_config }
    agent.compaction ++> agent.session_turn { load_project_config, resolve_auto_compact_config, compute_context_usage, should_auto_compact, build_mechanical_summary, summarize_for_compaction, estimate_messages_tokens }
    agent.compaction ++> agent.subagents { load_project_config }
    agent.compaction ++> tui.commands { compute_context_usage }
    agent.context_input ++> tui.context { expand_context_input, get_current_file_mention, is_valid_file_path, parse_line_range, _load_file_slice }
    include agent.context_usage ++> agent.compaction { CHARS_PER_TOKEN, DEFAULT_CONTEXT_MAX, estimate_tokens, _message_to_text, estimate_messages_tokens, compute_context_usage }
    agent.context_usage ++> agent.plugin_bridge_ctx { compute_context_usage }
    agent.ext_resources ++> agent.session_lifecycle { collect_extension_resources, extension_resource_notes }
    agent.ext_resources ++> agent.skills { extension_skill_paths }
    agent.ext_ui_state ++> agent.plugin_bridge_ctx { ext_ui_snapshot }
    agent.ext_ui_state ++> agent.plugin_bridge_traffic { absorb_ui_events }
    agent.ext_ui_state ++> tui.core { ext_status_text, ext_footer_text }
    agent.ext_ui_state ++> tui.shell { ext_title_text, reset_ext_ui }
    agent.extensions ++> agent.pi_extensions { ExtensionDecl, load_extension_decls }
    include agent.extensions ++> agent.session { ExtensionDecl, ExtensionStatus, load_extension_decls, node_sidecar_decls, extensions_label, resolve_decl_path, decl_from_dict }
    agent.extensions ++> agent.session_lifecycle { ExtensionDecl, ExtensionStatus, node_sidecar_decls, extensions_label, resolve_decl_path, decl_from_dict }
    include agent.fake_host ++> agent.plugin_bridge { FakePluginHost, FakeUi, apply_hello, create_fake_host, ensure_host, touch_bridge }
    agent.fake_host ++> agent.plugin_bridge_core { FakePluginHost, ensure_host, touch_bridge }
    agent.fake_host ++> agent.plugin_bridge_extensions { FakeUi, ensure_host, touch_bridge }
    include agent.fake_host ++> agent.plugin_bridge_features { FakePluginHost, touch_bridge }
    include agent.fake_host ++> agent.plugin_bridge_hooks { FakePluginHost, FakeUi, touch_bridge }
    include agent.fake_host ++> agent.plugin_bridge_host { ensure_host, touch_bridge, apply_hello }
    agent.fake_host ++> agent.plugin_bridge_traffic { FakePluginHost }
    include agent.fake_host ++> agent.plugin_hooks_events { register_fake_listener }
    agent.fake_host ++> ui.keybinding_probe { register_fake_shortcut }
    include agent.fake_host_types ++> agent.fake_host { FAKE_HOST_CAPS, FAKE_COMPAT_TIER, FakePluginHost, create_fake_host }
    include agent.interactions ++> agent.plugin_bridge { new_ui_queue, UiInteractionQueue }
    agent.interactions ++> agent.plugin_bridge_io { new_ui_queue, UiInteractionQueue }
    agent.interactions ++> agent.plugin_bridge_ui { UiInteractionQueue }
    agent.json_pretty ++> agent.auth_credentials { json_pretty }
    agent.json_pretty ++> agent.checkpoints { json_pretty }
    agent.json_pretty ++> agent.session_config { json_pretty }
    agent.json_pretty ++> agent.sessions_core { json_pretty }
    agent.json_pretty ++> agent.tasks { json_pretty }
    agent.turn_control ++> agent.jobs { TurnCancel }
    agent.tools ++> agent.jobs { _capture_command, get_tool_workspace, set_tool_workspace }
    agent.turn_control ++> agent.agent_tools { TurnCancel }
    include agent.turn_control ++> agent.llm_loop { TurnCancel }
    agent.jobs ++> agent.agent_tools { submit_job, send_job_message, post_to_parent, job_progress }
    agent.jobs ++> agent.session_turn { steer_with_jobs, take_parent_messages }
    agent.jobs ++> tui.runtime { take_job_events, jobs_chip, has_parent_messages, take_parent_messages }
    agent.jobs ++> core.native_tools { MAX_JOB_WAIT_SECS, submit_command, list_jobs, job_status, wait_job, cancel_job, send_job_message }
    agent.jobs ++> agent.session_lifecycle { shutdown_jobs }
    agent.jobs ++> agent.session_commands { job_status, jobs_summary, send_job_message, cancel_job, shutdown_jobs }
    agent.tools ++> agent.language_server { resolve_path, atomic_replace_files, _jac_child_env }
    agent.user_settings ++> agent.language_server { user_settings_path, project_settings_path, _read_json }
    agent.language_server ++> core.native_tools { lsp_parameters, lsp_tool, diagnostics_for_edit }
    agent.language_server ++> agent.session_lifecycle { stop_language_servers }
    agent.user_settings ++> agent.session_config { SETTING_NAMES, setting_name, parse_setting, user_settings_path, project_settings_path, write_setting, resolve_settings, format_settings }
    core.session ++> agent.agent_tools { CodingSession }
    agent.llm_transport ++> agent.agent_tools { make_transport, credential_error }
    agent.provider_routes ++> agent.auth_env { PROVIDER_ROUTES }
    agent.llm_transport ++> agent.compaction { make_transport }
    include agent.llm ++> agent.session { Transport, react_loop, make_transport, make_ext_transport, TurnCancel, provider_for, credential_error }
    agent.llm ++> agent.session_config { provider_for, credential_error }
    core.session ++> agent.session_turn { CodingSession }
    core.storage ++> agent.session_turn { ConversationStore, stable_message }
    agent.llm ++> agent.session_turn { make_transport, make_ext_transport }
    agent.llm ++> tui.overlay { PROVIDER_ROUTES, catalog_models, routed_model_id, provider_for, route_available }
    agent.llm ++> tui.picker_actions { PROVIDER_ROUTES, provider_for, route_available }
    agent.llm ++> tui.shell { warm_model_catalog }
    include agent.llm_loop ++> agent.llm { ToolSpec, MAX_TOOL_RESULT, ToolRegistry, TurnCancel, react_loop, _tool_defs, _find_spec, _is_transient_error, _cap_tool_result, _notify_message_end }
    include agent.llm_transport ++> agent.llm { Transport, AnthropicTransport, anthropic_parse, anthropic_messages, anthropic_tools, anthropic_usage, PROVIDER_ROUTES, provider_for, credential_error, routed_model_id, route_available, route_opt_in_hint, make_transport }
    agent.llm_transport ++> agent.extension_transport { Transport }
    include agent.extension_transport ++> agent.llm { ProviderTransport, PluginBridge, make_ext_transport }
    agent.llm_transport ++> agent.llm_loop { Transport }
    agent.llm_transport ++> agent.model_catalog { PROVIDER_ROUTES, route_available }
    agent.logging ++> agent.agent_sessions { log_warn }
    agent.logging ++> agent.checkpoints { log_debug, log_warn, log_exception }
    agent.logging ++> agent.registry { log_exception }
    include agent.mcp ++> agent.session { McpClient, create_mcp_client, mcp_start, mcp_list_tools, mcp_stop }
    agent.mcp ++> agent.session_config { McpClient, create_mcp_client, mcp_start, mcp_start_http, mcp_list_tools, mcp_stop, mcp_drain_notifications, mcp_is_alive, mcp_get_prompt, mcp_list_resources, mcp_read_resource }
    include agent.mcp ++> agent.session_lifecycle { McpClient, mcp_stop }
    agent.mcp ++> agent.session_state { McpClient }
    agent.mcp_admin ++> tui.commands { mcp_add, mcp_add_usage, mcp_list_text, mcp_parse_add, mcp_remove, mcp_show }
    agent.mcp_auth ++> agent.session_config { mcp_auth_header, mcp_probe_auth }
    agent.mcp_auth ++> tui.commands { mcp_auth_clear, mcp_auth_state, mcp_login_begin, mcp_login_pending, mcp_login_poll, mcp_logout }
    include agent.model_catalog ++> agent.llm { catalog_models, warm_model_catalog, refresh_model_catalog }
    agent.model_catalog ++> tui.overlay { account_model_label }
    agent.model_catalog ++> tui.picker_actions { invalidate_openai_catalog, warm_model_catalog }
    agent.openai_accounts ++> agent.auth_env { logout_account, configured_account }
    agent.openai_accounts ++> agent.llm_transport { configured_account, account_revision }
    agent.openai_accounts ++> agent.model_catalog { configured_account, request_json, access_token, account_revision, CODEX_BASE, CODEX_VERSION }
    agent.openai_accounts ++> agent.openai_login { ISSUER, CODEX_CLIENT_ID, CODEX_ORIGINATOR, selected_account, request_json, token_record, save_account, logout_account }
    agent.openai_accounts ++> agent.openai_responses { access_token, codex_headers, CODEX_BASE }
    agent.openai_accounts ++> agent.provider_routes { configured_account }
    agent.openai_accounts ++> tui.picker_actions { configured_account, read_accounts, select_account }
    agent.openai_login ++> tui.commands { start_logout }
    agent.anthropic_login ++> agent.openai_login { anthropic_begin, anthropic_finish }
    agent.anthropic_login ++> agent.llm_transport { anthropic_headers }
    agent.anthropic_login ++> agent.model_catalog { anthropic_headers }
    agent.openai_login ++> tui.input { submit_login_callback }
    agent.openai_login ++> tui.picker_actions { start_login, start_claude_login, cancel_login, poll_login }
    agent.openai_responses ++> agent.llm_transport { responses_stream }
    agent.pi_extensions ++> agent.session_lifecycle { all_extension_decls }
    agent.pi_settings ++> agent.model_catalog { pi_provider_models }
    agent.pi_settings ++> agent.session_state { pi_suggested_model }
    include agent.plugin_bridge ++> agent.extension_transport { PluginBridge, prepare_provider_request, resolve_ext_model }
    include agent.plugin_bridge ++> agent.plugin_hooks_events { create_bridge, ensure_node_host, load_extension_path, dispose_bridge, fire_hook, fire_user_bash, fire_project_trust, PluginBridge }
    include agent.plugin_bridge ++> agent.session { PluginBridge, create_bridge, dispose_bridge, host_status, ensure_node_host, load_extension_path, invoke_command, invoke_shortcut, fire_user_bash, fire_hook, transform_markdown, drain_extension_traffic, agent_start_gate, input_gate, render_extension_block, list_shortcuts, list_labels, drain_model_requests, fire_project_trust }
    agent.plugin_bridge ++> agent.session_commands { PluginBridge, invoke_command, invoke_shortcut, list_shortcuts, list_labels }
    agent.plugin_bridge ++> agent.session_config { PluginBridge, fire_hook, drain_model_requests }
    agent.plugin_bridge ++> agent.session_lifecycle { PluginBridge, create_bridge, dispose_bridge, host_status, load_extension_path, fire_hook, fire_user_bash, fire_project_trust }
    include agent.plugin_bridge ++> agent.session_turn { PluginBridge, input_gate, agent_start_gate, fire_hook, drain_extension_traffic, transform_markdown, render_extension_block, drain_model_requests }
    agent.plugin_bridge ++> tui.commands { poll_ui_request, respond_ui, cancel_ui }
    agent.plugin_bridge ++> ui.keybinding_probe { create_bridge, dispose_bridge }
    include agent.plugin_bridge_core ++> agent.plugin_bridge { PluginBridge, new_bridge, BridgeLoopHooks, _alloc_corr, _node_alive, _emit_host_status, invoke_tool, _invoke_tool_fake, _invoke_tool_node }
    agent.plugin_bridge_core ++> agent.plugin_bridge_extensions { PluginBridge, _alloc_corr, _node_alive, _emit_host_status }
    agent.plugin_bridge_core ++> agent.plugin_bridge_features { PluginBridge, _alloc_corr, _node_alive }
    agent.plugin_bridge_core ++> agent.plugin_bridge_hooks { PluginBridge, _alloc_corr, _node_alive }
    agent.plugin_bridge_core ++> agent.plugin_bridge_ui { PluginBridge }
    agent.plugin_bridge_ctx ++> agent.plugin_bridge_core { bridge_ctx_live, bridge_ctx_session_dirty }
    agent.plugin_bridge_ctx ++> agent.plugin_bridge_extensions { bridge_ctx_static, bridge_ctx_live, bridge_ctx_session }
    agent.plugin_bridge_ctx ++> agent.session_commands { bridge_ctx_static, bridge_ctx_live, bridge_ctx_session }
    agent.plugin_bridge_ctx ++> agent.plugin_bridge_hooks { bridge_ctx_live, bridge_ctx_session_dirty }
    include agent.plugin_bridge_extensions ++> agent.plugin_bridge { load_extension, caps_satisfied, ui_cap_satisfied, load_extension_path, unload_extension, invoke_shortcut, cancel_tool, drain_inbox, invoke_command }
    include agent.plugin_bridge_features ++> agent.plugin_bridge { transform_markdown, drain_extension_traffic, set_session_name, resolve_ext_model, prepare_provider_request, _fake_content_lines, render_extension_block }
    include agent.plugin_bridge_hooks ++> agent.plugin_bridge { fire_hook_data, _absorb_hook_results, _ok_verdicts, tool_call_gate, tool_result_gate, input_gate, context_gate, agent_start_gate, fire_hook, fire_user_bash, fire_project_trust }
    agent.plugin_bridge_hooks ++> agent.plugin_bridge_features { fire_hook_data, _ok_verdicts }
    include agent.plugin_bridge_host ++> agent.plugin_bridge { host_status, maybe_reap_idle, ensure_node_host, maybe_restart_host, dispose_bridge }
    agent.plugin_bridge_host ++> agent.plugin_bridge_core { maybe_restart_host, host_status }
    agent.plugin_bridge_host ++> agent.plugin_bridge_extensions { ensure_node_host, maybe_restart_host, host_status }
    include agent.plugin_bridge_io ++> agent.plugin_bridge { _write_node, _dispatch_inbound, _reader_loop, _ensure_io, _start_reader, _stop_reader, _prepare_corr, _wait_corr, _read_node, _read_node_until, _ui_queue, _ui_enqueue_from_env, _ui_send_response }
    agent.plugin_bridge_io ++> agent.plugin_bridge_core { _write_node, _prepare_corr, _read_node_until }
    agent.plugin_bridge_io ++> agent.plugin_bridge_extensions { _write_node, _prepare_corr, _read_node_until }
    agent.plugin_bridge_io ++> agent.plugin_bridge_features { _write_node, _prepare_corr, _read_node_until }
    agent.plugin_bridge_io ++> agent.plugin_bridge_hooks { _write_node, _prepare_corr, _read_node_until }
    agent.plugin_bridge_io ++> agent.plugin_bridge_host { _ensure_io, _start_reader, _stop_reader, _read_node_until, _write_node }
    include agent.plugin_bridge_io ++> agent.plugin_bridge_ui { _ui_queue, _ui_send_response }
    include agent.plugin_bridge_support ++> agent.plugin_bridge { _path_abspath, _path_dirname, resolve_host_mjs, resolve_stub_echo, resolve_pi_greet, resolve_pi_ctx_probe, resolve_stub_commands, resolve_pi_gated, resolve_node_bin, envelope_to_dict, envelope_from_dict }
    agent.plugin_bridge_support ++> agent.plugin_bridge_extensions { _path_abspath }
    agent.plugin_bridge_support ++> agent.plugin_bridge_host { resolve_host_mjs, resolve_node_bin }
    agent.plugin_bridge_support ++> agent.plugin_bridge_io { envelope_to_dict, envelope_from_dict }
    include agent.plugin_bridge_traffic ++> agent.plugin_bridge { _absorb_payload, list_shortcuts, list_labels, drain_model_requests, _absorb_pending_fake }
    agent.plugin_bridge_traffic ++> agent.plugin_bridge_core { _absorb_payload }
    agent.plugin_bridge_traffic ++> agent.plugin_bridge_extensions { _absorb_payload, _absorb_pending_fake }
    agent.plugin_bridge_traffic ++> agent.plugin_bridge_features { _absorb_payload, _absorb_pending_fake }
    agent.plugin_bridge_traffic ++> agent.plugin_bridge_hooks { _absorb_payload, _absorb_pending_fake }
    include agent.plugin_bridge_ui ++> agent.plugin_bridge { poll_ui_request, respond_ui, cancel_ui, cancel_all_ui }
    agent.project_trust ++> agent.session_lifecycle { default_project_trust, remember_trust, stored_trust_decision, trust_env_override, trust_note }
    agent.protocol ++> agent.fake_host { Envelope, make_envelope }
    include agent.protocol ++> agent.plugin_bridge { Envelope, make_envelope, is_plugin_kind }
    agent.protocol ++> agent.plugin_bridge_core { Envelope, make_envelope }
    include agent.protocol ++> agent.plugin_bridge_extensions { Envelope, make_envelope, is_plugin_kind }
    include agent.protocol ++> agent.plugin_bridge_features { Envelope, make_envelope }
    include agent.protocol ++> agent.plugin_bridge_hooks { Envelope, make_envelope }
    include agent.protocol ++> agent.plugin_bridge_host { Envelope, make_envelope }
    include agent.protocol ++> agent.plugin_bridge_io { Envelope, make_envelope, is_plugin_kind }
    agent.protocol ++> agent.plugin_bridge_support { Envelope, make_envelope }
    agent.protocol ++> ui.demo_complex_shell { create_adapter, make_envelope, enqueue, dequeue, drive_screen, cancel_turn, queue_stats }
    agent.protocol ++> ui.n1_acceptance { create_adapter, make_envelope, enqueue, drain_and_drive }
    include agent.provider_routes ++> agent.llm_transport { PROVIDER_ROUTES, OPT_IN_ROUTES, route_available, provider_configured }
    agent.provider_routes ++> agent.pi_settings { PROVIDER_ROUTES, provider_configured, route_available }
    agent.registry ++> agent.agent_tools { ToolRegistry, register_native_spec, create_registry, get_tool, register_native }
    agent.registry ++> agent.llm_loop { ToolRegistry, as_tool_specs, invoke }
    include agent.registry ++> agent.plugin_bridge { ToolRegistry, register_js, unregister_extension }
    agent.registry ++> agent.plugin_bridge_extensions { ToolRegistry, register_js, unregister_extension }
    include agent.registry ++> agent.plugin_hooks_events { create_registry }
    include agent.registry ++> agent.session { ToolRegistry, register_native, get_tool }
    agent.registry ++> agent.session_config { ToolRegistry, register_native, unregister, get_tool }
    agent.registry ++> agent.session_lifecycle { get_tool }
    agent.registry ++> agent.tools { ToolRegistry, create_registry, register_native_spec }
    include agent.session ++> tui.commands { clear_history, get_history, restore_history, recover_interrupted, session_action, list_commands, run_command, list_extension_shortcuts, run_extension_shortcut, plugins, new_session_id, set_model, get_model, cancel_active_turn, compact_now, set_current_session_id, mcp_restart, mcp_restart_failed, mcp_prompt, mcp_resources, mcp_configured_specs }
    agent.session ++> tui.core { get_model }
    agent.session ++> tui.harness { restore_model, clear_history }
    agent.session ++> tui.input { cancel_active_turn, list_extension_shortcuts, run_extension_shortcut }
    agent.session ++> tui.overlay { get_model, model_preferences }
    agent.session ++> tui.picker_actions { get_history, restore_history, get_model }
    agent.session ++> tui.runtime { admit_turn, run_turn, cancel_active_turn }
    agent.session ++> tui.shell { session_boot, get_model, drain_mcp_notices, session_dispose }
    agent.session_state ++> tui.runtime { enqueue_turn_input, take_next_input, clear_turn_inputs }
    agent.session ++> ui.keybinding_probe { plugins, list_extension_shortcuts, run_extension_shortcut }
    include agent.session_commands ++> agent.session { get_history, restore_history, set_current_session_id, session_action, cancel_active_turn, list_commands, run_command, run_extension_shortcut, list_extension_shortcuts, list_extension_labels }
    agent.session_commands ++> agent.session_lifecycle { extension_tree_action }
    include agent.session_config ++> agent.session { model_preferences, set_model as _set_model, set_thinking_level as _set_thinking_level, clear_history, mcp_restart, mcp_restart_failed, mcp_prompt, mcp_resources, mcp_configured_specs, mcp_status_lines, mcp_server_specs, drain_mcp_notices }
    agent.session_config ++> agent.session_commands { _apply_pending_model_requests, settings_command }
    agent.session_config ++> agent.session_lifecycle { _attach_mcp_servers, _load_model_prefs, apply_settings }
    include agent.session_config ++> agent.session_turn { set_model, set_thinking_level, _apply_pending_model_requests, wait_mcp_ready }
    agent.session_entries ++> agent.sessions_core { entry_id_of, leaf_id_of, make_compaction_entry, make_header, make_message_entry, make_model_change_entry, make_session_info_entry, branch_context, read_session_file, session_name_of, write_session_file }
    agent.session_entries ++> agent.sessions { branch_context, branch_entries, entry_id_of, is_context_entry, labels_map, make_label_entry, make_session_info_entry, session_name_of }
    agent.sessions_core ++> agent.sessions { sync_session_entries, live_leaf_id, commit_session_tree }
    include agent.session_lifecycle ++> agent.session { session_boot, wait_extensions_ready, enqueue_prompt, drain_prompt_queue, session_dispose, extensions_status }
    agent.session_lifecycle ++> agent.session_turn { session_boot, wait_extensions_ready }
    agent.session_state ++> agent.session_agent_context { plugins, get_model_state, get_thinking_level_state }
    agent.session_state ++> agent.plugin_bridge_ctx { plugins, history, get_model_state, get_thinking_level_state }
    include agent.session_state ++> agent.session { SessionPlugins, history, show_stats, plugins, get_model_state, get_thinking_level_state, set_model_state }
    agent.session_state ++> agent.session_commands { history, plugins }
    agent.session_state ++> tui.shell { plugins }
    include agent.session_state ++> agent.session_config { history, model, thinking_level, plugins, _model_prefs, _model_prefs_loaded, set_model_state, get_model_state, set_thinking_level_state, get_thinking_level_state, adopt_model_prefs, set_max_turns_state, get_max_turns_state }
    agent.session_state ++> agent.session_lifecycle { plugins, clear_turn_inputs }
    agent.session_state ++> agent.session_turn { history, show_stats, plugins, _t0, _n_tools, reset_turn_stats, bump_tool_count, get_model_state, get_thinking_level_state, take_steering, get_max_turns_state }
    include agent.session_turn ++> agent.session { render_event, relay_tool_hooks, admit_turn, run_turn, recover_interrupted, _apply_extension_traffic, compact_now }
    include agent.sessions ++> agent.session { save_session, list_sessions, latest_session_id, get_session_record, export_session, new_session_id, is_valid_session_id }
    agent.sessions ++> agent.session_commands { new_session_id, session_tree_command }
    agent.sessions ++> agent.session_turn { save_session, new_session_id, is_valid_session_id }
    agent.sessions ++> agent.session_lifecycle { new_session_id }
    agent.sessions ++> tui.commands { list_sessions, get_session_record, export_session, save_session, is_valid_session_id }
    agent.sessions ++> tui.picker_actions { list_sessions }
    agent.sessions_core ++> agent.plugin_bridge_ctx { session_snapshot }
    agent.sessions_core ++> agent.session_turn { note_compaction }
    include agent.sessions_core ++> agent.sessions { _last_id_ms, _SESSION_ID_PATTERN, _DEFAULT_NAME, _INDEX_NAME, _LEGACY_INDEX_NAME, _TRANSCRIPT_SUFFIX, _path_abspath, _path_dirname, _sessions_dir, _session_path, _index_path, is_valid_session_id, _next_epoch_ms, new_session_id, _iso_from_ms, _now_iso, _read_json, _write_json, _is_record, _is_index_entry, _entry_sort_key, _newest_first, _read_index, _write_index, _upsert_index_entry, _scan_directory, save_session, get_session_record, load_session, list_sessions, rename_session, delete_session }
    include agent.sessions_core ++> agent.sessions_maintenance { _path_abspath, _path_dirname, _sessions_dir, _session_path, _read_json, _write_json, _write_index, get_session_record, list_sessions }
    include agent.sessions_maintenance ++> agent.sessions { _iso_to_epoch, prune_sessions, latest_session_id, export_session }
    agent.skills ++> agent.agent_tools { cached_skills }
    agent.skills ++> agent.session_lifecycle { refresh_skills }
    agent.skills ++> agent.session_turn { append_skills_to_prompt, cached_skills }
    agent.skills ++> tui.commands { cached_skills, expand_skill_command, refresh_skills, skill_names }
    agent.skills ++> tui.context { _load_ignore_rules, _match_ignore_pattern }
    agent.skills ++> tui.core { cached_skills }
    agent.skills ++> tui.overlay { cached_skills }
    agent.skills ++> tui.picker_actions { cached_skills }
    agent.skills ++> tui.shell { skills_diagnostics }
    include agent.skills_discovery ++> agent.skills { _load_skills_from_dir, load_skills_from_dir, _find_project_skills_dir, _normalize_path, _resolve_skill_path, _path_under, _get_source, _add_loaded, _resolve_package_root, _skill_sort_key, load_jackal_skills }
    agent.skills_support ++> agent.agent_tools { parse_frontmatter }
    include agent.skills_support ++> agent.skills { MAX_NAME_LENGTH, MAX_DESCRIPTION_LENGTH, IGNORE_FILE_NAMES, _base_name, _dir_name, _rel_path, _abs_path, _canonical, _is_abs, _user_home, _parse_scalar, parse_frontmatter, frontmatter_string, _gitignore_parse_rules, _load_ignore_rules, _match_ignore_pattern, _validate_name, _validate_description, _warning, _load_skill_from_file }
    include agent.skills_support ++> agent.skills_discovery { _abs_path, _base_name, _canonical, _dir_name, _load_ignore_rules, _load_skill_from_file, _match_ignore_pattern, _rel_path, _user_home, _is_abs, _warning }
    agent.subagents ++> agent.agent_tools { list_subagents, get_subagent, EXCLUDED_SUBAGENT_TOOLS, load_project_model_overrides }
    agent.subagents ++> agent.chains { resolve_jackal_root, frontmatter_string, parse_frontmatter, _abs_path }
    agent.system ++> agent.agent_tools { SYSTEM_PROMPT }
    include agent.system ++> agent.session { SYSTEM_PROMPT }
    agent.system ++> agent.session_turn { SYSTEM_PROMPT }
    agent.tasks ++> agent.agent_tools { load_tasks, add_task, update_tasks, remove_task_by_id, format_tasks_list }
    agent.tasks ++> tui.input { load_tasks, format_tasks_list }
    agent.tasks ++> tui.picker_actions { load_tasks, format_tasks_list, task_counts }
    agent.tool_spec ++> agent.agent_tools { make_tool_spec, ToolSpec }
    agent.tool_spec ++> agent.llm_loop { ToolSpec, MAX_TOOL_RESULT }
    agent.tool_spec ++> agent.registry { ToolSpec, make_tool_spec }
    agent.tool_spec ++> agent.tools { ToolSpec, make_tool_spec, MAX_TOOL_RESULT, MAX_SEARCH_RESULTS }
    agent.tool_spec ++> agent.web_tools { MAX_TOOL_RESULT }
    include agent.tools ++> agent.session { default_registry }
    agent.tools ++> agent.session_turn { default_registry }
    agent.tools ++> agent.skills { set_skill_read_allowlist }
    agent.web_tools ++> agent.tools { _web_search_tool, _web_fetch_tool }
    agent.llm ++> e2e.ablation { Transport, react_loop }
    agent.tools ++> e2e.ablation { tool_specs }
    agent.system ++> e2e.ablation { SYSTEM_PROMPT }
    agent.sync ++> e2e.ablation { released }
    agent.sync ++> e2e.driver { released }
    agent.sync ++> e2e.runner { released }
    agent.sync ++> e2e.scenarios { released }
    e2e.driver ++> e2e.scenarios { Driver }
    e2e.harness ++> e2e.driver { Sandbox }
    e2e.harness ++> e2e.runner { app_dir }
    e2e.harness ++> e2e.scenarios { make_sandbox }
    e2e.scenarios ++> e2e.runner { scenario_names, run_scenario }
    include e2e.harness ++> e2e.integrations { make_sandbox, fixture_path, write_project_config, spawn_tui, TuiSession, Sandbox }
    include e2e.harness ++> e2e.tui { make_sandbox, spawn_tui, TuiSession }
    tui.commands ++> tui.input { _resume_session, _show_tree_action, _handle_ui_modal_key, _tick_ui_modal, _run_slash, _tick_mcp_login }
    tui.context ++> tui.commands { _open_explorer_picker }
    tui.context ++> tui.input { _accept_mention, _dismiss_mention, _expand_quoted_context, _format_mentions, _insert_into_draft, _mention_popup_state }
    tui.context ++> tui.overlay { _mention_popup_rows, _mention_popup_state }
    tui.context ++> tui.picker_actions { _skills_picker_entries }
    tui.core ++> tui.commands { _push_turn, _show_history }
    tui.core ++> tui.input { _push_turn, _scroll_transcript, _scroll_transcript_bottom, _scroll_transcript_page, _scroll_transcript_prompt, _scroll_transcript_top, _transcript_following }
    tui.core ++> tui.overlay { _header_lines, _prompt_lines, _welcome_lines }
    tui.core ++> tui.picker_actions { _push_turn, _meter, _show_history }
    tui.core ++> tui.runtime { _push_turn, _rewrite_turn, _finish_turn, _install_layout, _commit_messages }
    tui.core ++> tui.shell { _push_turn, _install_layout }
    tui.core ++> tui.windows { _push_turn }
    tui.format ++> tui.core { format_turn }
    tui.format ++> tui.runtime { format_tool_call, format_tool_result }
    tui.format ++> ui.demo_live_shell_messages { format_turn }
    tui.input ++> tui.shell { _tick_app, _handle_host_events }
    tui.mcp ++> tui.commands { _mcp_window_state, mcp_action_ids, mcp_action_labels, mcp_add_field_labels, mcp_add_rows, mcp_window_mode, mcp_set_mode }
    tui.overlay ++> tui.input { _slash_popup_state, _slash_popup_pick }
    tui.overlay ++> tui.shell { _render }
    tui.picker_actions ++> tui.commands { _open_login_picker, _open_resume_picker, _open_tasks_picker, _open_checkpoints_picker, _create_checkpoint_now, _open_skills_picker }
    tui.picker_actions ++> tui.input { _complete_api_key_login, _start_login_provider, _cancel_login, _restore_checkpoint, _tick_login }
    tui.picker_actions ++> tui.shell { _hydrate_auth_environment }
    tui.picker_base ++> tui.commands { _open_picker }
    tui.picker_base ++> tui.context { _open_picker }
    tui.picker_base ++> tui.input { _close_picker, _multi_filtered }
    tui.picker_base ++> tui.overlay { _picker_filtered }
    tui.picker_base ++> tui.picker_actions { _open_picker, _close_picker }
    tui.preview ++> tui.runtime { tool_result_preview }
    tui.runtime ++> tui.commands { _begin_assistant_reply }
    include tui.runtime ++> tui.input { _begin_assistant_reply, _finish_stream, _tick_stream, _interrupt_turn, _queue_turn_input, _clear_queued_inputs, _tick_jobs }
    tui.runtime ++> tui.shell { _apply_resize }
    tui.shell ++> tui.harness { boot_tui, tui_step, shutdown_tui }
    tui.shell ++> tui.launch { run_tui }
    tui.state ++> tui.commands { LiveShell, SLASH_BUILTINS }
    tui.state ++> tui.context { LiveShell, _QUOTED_MENTION_PATTERN, _EXPLORER_SKIP_DIRS, _EXPLORER_MAX_FILES, _EXPLORER_MAX_DEPTH }
    tui.state ++> tui.core { LiveShell }
    tui.state ++> tui.harness { LiveShell }
    tui.state ++> tui.input { LiveShell }
    tui.state ++> tui.overlay { LiveShell, SLASH_BUILTINS }
    tui.state ++> tui.picker_actions { LiveShell }
    tui.state ++> tui.picker_base { LiveShell }
    tui.state ++> tui.runtime { LiveShell }
    tui.state ++> tui.shell { LiveShell }
    tui.state ++> tui.windows { LiveShell }
    tui.theme ++> agent.ext_ui_state { apply_theme, current_theme, reset_theme_palette, theme_names }
    tui.theme ++> tui.core { THEME_READY_GLYPH, busy_label, spin_glyph }
    tui.theme ++> tui.overlay { header_paints, prompt_paints, transcript_paints, welcome_paints, window_paints }
    tui.window ++> tui.commands { WindowSpec, WindowState }
    include tui.window ++> tui.mcp { WindowSpec, WindowState, window_lines }
    tui.window ++> tui.overlay { WindowSpec, window_frame, window_view }
    tui.window ++> tui.picker_base { WindowSpec, WindowState }
    tui.window ++> tui.state { WindowState }
    tui.window ++> tui.windows { WindowState, window_lines }
    tui.windows ++> tui.commands { _picker_state, _ui_modal_state, _close_top_window, _open_window }
    tui.windows ++> tui.context { _picker_state, _ui_modal_state }
    tui.windows ++> tui.input { _picker_state, _handle_window_key, _ui_modal_state }
    tui.windows ++> tui.overlay { _picker_state, _window_paint_lines, _ui_modal_state }
    tui.windows ++> tui.picker_actions { _picker_state }
    tui.windows ++> tui.picker_base { _open_window, _close_top_window, _picker_state, _ui_modal_state }
    ui.demo_complex_shell_render ++> ui.demo_complex_shell { _install_shell_layout, _paint_shell }
    ui.demo_live_shell_messages ++> ui.demo_live_shell { _push_turn, _rewrite_turn }
    ui.demo_live_shell_render ++> ui.demo_live_shell { _install_layout, _render }
}

graph spaces {
    space tui: native { entry tui.launch; }
    app jackal { run tui; }
    space tests: native { entry e2e.runner; }
    app test_jackal { run tests; }
    space ablation_driver: native { entry e2e.ablation; }
    app ablation { run ablation_driver; }
    space headless: native { entry cli.launch; }
    app jackal_cli { run headless; }
}
