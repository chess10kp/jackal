"""CLI entry point that parses options, boots the session, and runs the interactive, JSON, or print-mode loop."""

import sys;
import os;
import json;

def print_banner;

def print_help;
def _approve_tool(name: str, args: dict[str, any]) -> bool;
def handle_command(line: str) -> str | None;
def _mcp_url_of(name: str, cwd: str) -> str;
def _mcp_kind_of(name: str, cwd: str) -> str;
def resume_session(sid: str) -> str;
def apply_cli_options(opts: dict[str, any]) -> str;
def run_print(prompt: str, opts: dict[str, any]) -> int;

with entry:__main__ {
    opts: dict[str, any] = parse_cli(user_argv(list(sys.argv)));
    if opts["help"] {
        print(CLI_USAGE);
        sys.exit(0);
    }
    if opts["version"] {
        print("jackal " + CLI_VERSION);
        sys.exit(0);
    }
    if opts["error"] {
        sys.stderr.write("jackal: " + str(opts["error"]) + "\n" + CLI_USAGE + "\n");
        sys.exit(2);
    }
    print_mode: bool = bool(opts["print"]);
    prompt: str = str(opts["prompt"]);
    if print_mode {
        piped: str = "";
        if not sys.stdin.isatty() {
            piped = sys.stdin.read();
        }
        prompt = combine_prompt(prompt, piped);
        if not prompt {
            sys.stderr.write("jackal: -p needs a prompt (argument or stdin)\n");
            sys.exit(2);
        }
    }
    hydrate_auth_environment();
    try {
        import_pi_accounts();
    } except Exception {}
    _session.session_boot();
    opt_err: str = apply_cli_options(opts);
    if opt_err {
        sys.stderr.write("jackal: " + opt_err + "\n");
        _session.session_dispose();
        sys.exit(1);
    }
    if print_mode {
        code: int = 1;
        try {
            code = run_print(prompt, opts);
        } finally {
            _session.session_dispose();
        }
        sys.exit(code);
    }
    json_mode: bool = bool(opts["json"]);
    _session.plugins.session_mode = "json" if json_mode else "print";
    if json_mode {
        _session.json_event("session_ready", {"model": _session.get_model(), "cwd": os.getcwd()});
    } else {
        print_banner();
        if sys.stdin.isatty() {
            _session.plugins.reg.approve = _approve_tool;
        }
        if prompt {
            print("\n> " + prompt);
            try {
                _session.run_turn(prompt);
            } except KeyboardInterrupt {
                print("\n[interrupted]");
            }
        }
    }
    ended = False;
    try {
        while True {
            for note in _session.drain_mcp_notices() {
                if json_mode {
                    _session.json_event("notice", {"text": str(note)});
                } else {
                    print("[mcp] " + str(note));
                }
            }
            if json_mode {
                raw = sys.stdin.readline();
                if not raw {
                    break;
                }
                raw_line: any = raw;
                text_in: str = str(raw_line).strip();
                if not text_in {
                    continue;
                }
                try {
                    req: any = json.loads(text_in);
                } except ValueError {
                    _session.json_event("error", {"message": "bad json: " + text_in[:80]});
                    continue;
                }
                text = str(req.get("text", ""));
                kind = str(req.get("type", "user"));
            } else {
                try {
                    text = input("\n> ").strip();
                } except EOFError {
                    print("");
                    break;
                } except KeyboardInterrupt {
                    print("");
                    continue;
                }
                if not text {
                    continue;
                }
                kind = "command" if text.startswith("/") else "user";
            }
            if text.startswith("/skill:") {
                expanded_skill: str = expand_skill_command(text, cached_skills());
                if expanded_skill != text {
                    text = expanded_skill;
                    kind = "user";
                }
            }
            if kind == "command" {
                reply = handle_command(text);
                if reply is None {
                    if json_mode {
                        _session.json_event("session_end", {});
                        ended = True;
                    }
                    break;
                }
                if reply {
                    if json_mode {
                        _session.json_event("info", {"text": reply});
                    } else {
                        print(reply);
                    }
                }
                continue;
            }
            try {
                if json_mode {
                    _session.run_turn(text, _session.json_event);
                } else {
                    _session.run_turn(text);
                }
            } except KeyboardInterrupt {
                if json_mode {
                    _session.json_event("error", {"message": "interrupted"});
                } else {
                    print("\n[interrupted]");
                }
            }
        }
    } finally {
        _session.session_dispose();
    }
    if json_mode {
        if not ended {
            _session.json_event("session_end", {});
        }
    } else {
        print("bye.");
    }
}
