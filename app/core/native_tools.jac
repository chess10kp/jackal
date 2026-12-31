"""Bind workspace tools and job handlers to a single coding session."""

import os;
import functools;

def _background_command(ctx: AgentContext, args: dict[str, any]) -> str;
def _job_action(ctx: AgentContext, args: dict[str, any]) -> str;
def _with_diagnostics(handler: any, batch: bool) -> any;
def native_tools(ctx: AgentContext) -> ToolRegistry;
