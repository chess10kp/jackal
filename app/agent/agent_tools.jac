"""Tools for tasks, skills and subagents, with filtered tool access."""

import os;
import json;
import functools;

glob TASK_STATUSES: list[str] = ["pending", "in_progress", "completed"],
     SUBAGENT_MAX_ITERS: int = 20,
     SUBAGENT_RESULT_CAP: int = 20_000,
     CHILD_MESSAGING_PROMPT: str = "\n\nYou run as background job {job}. Use send_message (to=\"parent\" or a peer job id) to ask questions or share findings, and report_progress for short status updates. New messages for you arrive as user turns.",
     WORKTREE_TOOLS: set[str] = {
         "read_file", "write_file", "edit_file", "edit_lines", "list_dir",
         "glob", "grep", "run_command", "jac_check", "jac_format",
     },
     NATIVE_TOOL_NAMES: dict[str, str] = {
         "read": "read_file",
         "write": "write_file",
         "edit": "edit_file",
         "bash": "run_command",
         "ls": "list_dir",
     };

def _list_tasks_tool(ctx: AgentContext, args: dict[str, any]) -> str;

def _create_task_tool(ctx: AgentContext, args: dict[str, any]) -> str;

def _update_task_tool(ctx: AgentContext, args: dict[str, any]) -> str;

def _delete_task_tool(ctx: AgentContext, args: dict[str, any]) -> str;
def _skill_tool(args: dict[str, any]) -> str;
def _skill_body(skill: dict[str, any]) -> str;
def _skill_dir_listing(base_dir: str, limit: int = 20) -> list[str];
def _skill_file_read(base_dir: str, rel: str) -> str;
def subagent_tool_names(parent: ToolRegistry, allowed: list[str] | None) -> list[str];
def _check_result_schema(schema: any, path: str = "result_schema") -> str;
def _result_type(value: any) -> str;
def _result_equal(left: any, right: any) -> bool;
def _validate_result(schema: dict[str, any], value: any, path: str = "$") -> str;
def _structured_result(schema: dict[str, any], answer: str, workspace: str = "") -> str;
def _prepare_subagent(ctx: AgentContext, args: dict[str, any]) -> dict[str, any] | str;
def _run_subagent(prep: dict[str, any], cancel: any, parent_cancel: any = None, job_id: str = "") -> str;
def _subagent_reply(prep: dict[str, any], cancel: any, parent_cancel: any, job_id: str, workspace: str) -> str;
def _child_message_tools(reg: ToolRegistry, job_id: str);
def _subagent_tool(ctx: AgentContext, args: dict[str, any]) -> str;

def agent_tool_specs(ctx: AgentContext) -> list[ToolSpec];

def register_agent_tools(reg: ToolRegistry, ctx: AgentContext | None = None);
