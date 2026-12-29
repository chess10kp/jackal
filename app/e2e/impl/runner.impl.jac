impl suite_commands(repo: str) -> dict[str, list[list[str]]] {
    commands: dict[str, list[list[str]]] = {
        "guards": [
            ["python3", os.path.join(repo, "scripts", guard + ".py")]
            for guard in ["session-lock-guard", "no-node-in-harness", "seal-pin-guard"]
        ],
        "extensions": [["node", "plugin_host/check_surface.mjs"]],
        "check": [["neojac", "check"]],
        "build": [["neojac", "build", "jackal", "-o", ".jac/bin/jackal", "--release"]]
    };
    for name in ["agent", "tui", "ui"] {
        commands[name] = [["neojac", "test", name]];
    }
    for name in ["tui", "integrations"] {
        commands["e2e." + name] = [["neojac", "test", "e2e/" + name + ".jac"]];
    }
    return commands;
}

impl suite_groups(commands: dict[str, list[list[str]]]) -> dict[str, list[str]] {
    cases: list[str] = scenario_names();
    return {
        "all": [name for name in commands] + cases,
        "unit": ["agent", "tui", "ui"],
        "e2e": ["e2e.tui", "e2e.integrations"],
        "surface": cases,
        "pty": [name for name in cases if name.startswith("pty.")]
    };
}

impl run_command(argv: list[str], cwd: str, env: dict[str, str], timeout: int) {
    print("+ " + " ".join(argv), flush=True);
    proc: any = subprocess.Popen(argv, cwd=cwd, env=env, start_new_session=True);
    try {
        code: int = 0;
        with released() {
            code = proc.wait(timeout=timeout);
        }
        if code {
            raise subprocess.CalledProcessError(code, argv);
        }
    } finally {
        if proc.poll() is None {
            os.killpg(proc.pid, signal.SIGKILL);
            with released() {
                proc.wait();
            }
        }
    }
}

impl run_suites(argv: list[str]) -> int {
    app: str = app_dir();
    repo: str = os.path.dirname(app);
    default_bin: str = os.path.join(app, ".jac", "bin", "jackal");
    commands: dict[str, list[list[str]]] = suite_commands(repo);
    groups: dict[str, list[str]] = suite_groups(commands);
    cases: list[str] = groups["surface"];
    parser: any = argparse.ArgumentParser(
        prog=".jac/bin/test-jackal",
        description="Run Jackal's native suites, extension contract and black-box scenarios serially."
    );
    parser.add_argument("suites", nargs="*", help="suite or group names (default: surface); see --list");
    parser.add_argument("--list", action="store_true");
    parser.add_argument("--binary", help="test a prebuilt executable instead of building");
    parser.add_argument("--report", help="write JSON results including individual timings");
    parser.add_argument("--budget-ms", type=float, help="fail if any measured interactive frame exceeds this");
    parser.add_argument("--timeout", type=int, default=1200, help="seconds per native command");
    args: any = parser.parse_args(argv);
    if args.list {
        for (group, members) in groups.items() {
            print(group + ":", " ".join(members));
        }
        return 0;
    }
    if args.timeout <= 0 or (args.budget_ms is not None and not (0 < args.budget_ms and args.budget_ms < math.inf)) {
        parser.error("timeouts and budgets must be positive and finite");
    }
    requested: set[str] = set();
    for name in (args.suites or ["surface"]) {
        if name not in groups and name not in groups["all"] {
            parser.error("unknown suite " + repr(name) + "; see --list");
        }
        requested.update(groups.get(name, [name]));
    }
    needs_bin = {s for s in cases + groups["e2e"] if s in requested};
    binary: str = os.path.realpath(args.binary or default_bin);
    if args.binary {
        if "build" in args.suites {
            parser.error("choose build or --binary, not both");
        }
        requested.discard("build");
        if not os.path.isfile(binary) or not os.access(binary, os.X_OK) {
            parser.error("not an executable file: " + binary);
        }
    } elif needs_bin {
        requested.add("build");
    }
    if args.budget_ms and not [s for s in groups["pty"] if s in requested] {
        parser.error("--budget-ms requires a PTY scenario");
    }
    results: list[dict[str, any]] = [];
    build_failed: bool = False;
    measured = False;
    for name in groups["all"] {
        if name not in requested {
            continue;
        }
        print("\n=== " + name + " ===", flush=True);
        start: float = time.monotonic();
        samples: dict[str, list[float]] = {};
        result: dict[str, any] = {"suite": name, "status": "pass", "samples_ms": samples};
        try {
            if build_failed and name in needs_bin {
                result["status"] = "blocked";
                result["error"] = "build failed; refusing to use a stale executable";
            } elif name in commands {
                home: any = tempfile.TemporaryDirectory(prefix="jackal-test-");
                try {
                    env: dict[str, str] = {
                        "HOME": home.name,
                        "PATH": os.environ["PATH"],
                        "LANG": "C.UTF-8",
                        "JACKAL_SKIP_NET_TESTS": "1",
                        "JACKAL_TUI_BIN": binary,
                        "JACKAL_BIN": binary,
                        "JACKAL_ROOT": repo,
                        "NEOJAC_TELEMETRY": "off"
                    };
                    for cmd in commands[name] {
                        run_command(cmd, repo if name == "guards" else app, env, int(args.timeout));
                    }
                } finally {
                    home.cleanup();
                }
            } else {
                run_scenario(name, binary, samples);
                for (label, values) in samples.items() {
                    if label.startswith("input.") {
                        measured = True;
                    }
                    print(f"{label}: n={len(values)} max={max(values):.2f} ms");
                }
                if args.budget_ms {
                    slow: list[str] = [
                        f"{label}: {max(values):.2f} ms"
                        for (label, values) in samples.items()
                        if label.startswith("input.") and max(values) > args.budget_ms
                    ];
                    if slow {
                        raise AssertionError(f"over {args.budget_ms} ms: " + ", ".join(slow));
                    }
                }
            }
        } except Exception as error {
            result["status"] = "fail";
            result["error"] = str(error);
            print(str(error), file=sys.stderr);
            build_failed = build_failed or name == "build";
        }
        result["seconds"] = round(time.monotonic() - start, 3);
        results.append(result);
        print(f"{result['status'].upper()} {name} ({result['seconds']}s)", flush=True);
    }
    if args.budget_ms and not measured and all([r["status"] == "pass" for r in results]) {
        parser.error("selected scenarios produced no interactive samples for --budget-ms");
    }
    if args.report {
        report_dir: str = os.path.dirname(os.path.abspath(args.report));
        os.makedirs(report_dir, exist_ok=True);
        fh: any = open(args.report, "w", encoding="utf-8");
        fh.write(json.dumps({"binary": binary, "budget_ms": args.budget_ms, "results": results}, indent=2) + "\n");
        fh.close();
    }
    failed: list[str] = [r["suite"] for r in results if r["status"] != "pass"];
    print(f"\n{len(results) - len(failed)}/{len(results)} suites passed");
    if failed {
        print("Failed or blocked:", ", ".join(failed));
    }
    return int(bool(failed));
}
