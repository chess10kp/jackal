import json;
import os;
import re;

impl pi_extension_roots(cwd: str = "") -> list[str] {
    roots: list[str] = [];
    agent_dir: str = os.environ.get("JACKAL_AGENT_DIR", "");
    if agent_dir {
        roots.append(os.path.join(agent_dir, "extensions"));
    }
    pi_dir: str = os.environ.get("PI_CODING_AGENT_DIR", "");
    if not pi_dir {
        pi_dir = os.path.join(os.path.expanduser("~"), ".pi", "agent");
    }
    roots.append(os.path.join(pi_dir, "extensions"));
    home: str = os.path.expanduser("~");
    roots.append(os.path.join(home, ".jackal", "extensions"));
    for project_root in pi_project_extension_roots(cwd) {
        roots.append(str(project_root));
    }
    deduped: list[str] = [];
    for base_dir in roots {
        if base_dir not in deduped {
            deduped.append(base_dir);
        }
    }
    return deduped;
}

impl pi_project_extension_roots(cwd: str = "") -> list[str] {
    roots: list[str] = [];
    hops: list[str] = [];
    cur: str = os.path.abspath(cwd or os.getcwd());
    for _i in range(64) {
        hops.append(cur);
        parent: str = os.path.dirname(cur);
        if parent == cur {
            break;
        }
        cur = parent;
    }
    idx: int = len(hops) - 1;
    while idx >= 0 {
        roots.append(os.path.join(str(hops[idx]), ".pi", "extensions"));
        roots.append(os.path.join(str(hops[idx]), ".jackal", "extensions"));
        idx -= 1;
    }
    return roots;
}

impl pi_extension_entry(path: str) -> str {
    if not path {
        return "";
    }
    if os.path.isfile(path) {
        for suffix in PI_EXTENSION_SUFFIXES {
            if path.endswith(str(suffix)) {
                return path;
            }
        }
        return "";
    }
    if not os.path.isdir(path) {
        return "";
    }
    try {
        pkg_path: str = os.path.join(path, "package.json");
        if os.path.isfile(pkg_path) {
            with open(pkg_path, "r", encoding="utf-8") as fh {
                pkg: any = json.load(fh);
            }
            if isinstance(pkg, dict) {
                main: any = pkg.get("main");
                if isinstance(main, str) and main {
                    cand: str = os.path.join(path, main);
                    if os.path.isfile(cand) {
                        return cand;
                    }
                }
                exports: any = pkg.get("exports");
                if isinstance(exports, str) and exports {
                    cand2: str = os.path.join(path, exports);
                    if os.path.isfile(cand2) {
                        return cand2;
                    }
                }
            }
        }
    } except Exception {}
    for name in PI_EXTENSION_ENTRIES {
        cand3: str = os.path.join(path, str(name));
        if os.path.isfile(cand3) {
            return cand3;
        }
    }
    return "";
}

impl _pi_extension_id(path: str, base_dir: str) -> str {
    base: str = base_dir;
    if not path.startswith(base_dir) {
        base = os.path.dirname(path);
    }
    rel: str = os.path.relpath(path, base);
    rel = rel.replace(os.sep, "/");
    for suffix in PI_EXTENSION_SUFFIXES {
        if rel.endswith(str(suffix)) {
            rel = rel[:len(rel) - len(str(suffix))];
            break;
        }
    }
    if rel.endswith("/index") {
        rel = rel[:len(rel) - len("/index")];
    }
    rel = rel.strip("/");
    if rel == "" or rel == "." {
        rel = os.path.basename(base);
    }
    rel = re.sub(r"[^A-Za-z0-9_.-]+", "-", rel);
    return rel;
}

impl discover_pi_extensions(cwd: str = "") -> list[ExtensionDecl] {
    order: list[str] = [];
    by_id: dict[str, ExtensionDecl] = {};
    project_roots: list[str] = pi_project_extension_roots(cwd);
    for base_dir in pi_extension_roots(cwd) {
        if not os.path.isdir(base_dir) {
            continue;
        }
        is_project: bool = str(base_dir) in project_roots;
        try {
            names: list[str] = sorted(os.listdir(base_dir));
        } except Exception {
            continue;
        }
        for name in names {
            entry_name: str = str(name);
            if entry_name.startswith(".") {
                continue;
            }
            full: str = os.path.join(base_dir, entry_name);
            target: str = pi_extension_entry(full);
            if not target {
                continue;
            }
            ext_id: str = _pi_extension_id(full, base_dir);
            if not ext_id {
                continue;
            }
            if by_id.get(ext_id) is None {
                order.append(ext_id);
            }
            by_id[ext_id] = ExtensionDecl(
                id=ext_id,
                path=target,
                runtime="node",
                activation="sidecar",
                project=is_project,
            );
        }
    }
    found: list[ExtensionDecl] = [];
    for ident in order {
        got: ExtensionDecl | None = by_id.get(ident);
        if got is not None {
            found.append(got);
        }
    }
    return found;
}

impl merge_extension_decls(
    base: list[ExtensionDecl], extra: list[ExtensionDecl]
) -> list[ExtensionDecl] {
    order: list[str] = [];
    by_id: dict[str, ExtensionDecl] = {};
    for decl in base {
        ident: str = str(decl.id);
        if not by_id.get(ident) {
            order.append(ident);
        }
        by_id[ident] = decl;
    }
    for decl2 in extra {
        ident2: str = str(decl2.id);
        if not by_id.get(ident2) {
            order.append(ident2);
        }
        by_id[ident2] = decl2;
    }
    out: list[ExtensionDecl] = [];
    for ident3 in order {
        got: ExtensionDecl | None = by_id.get(ident3);
        if got is not None {
            out.append(got);
        }
    }
    return out;
}

impl all_extension_decls(cwd: str = "") -> list[ExtensionDecl] {
    start: str = cwd or os.getcwd();
    declared: list[ExtensionDecl] = [];
    try {
        declared = load_extension_decls(start);
    } except Exception {
        declared = [];
    }
    discovered: list[ExtensionDecl] = [];
    try {
        discovered = discover_pi_extensions(start);
    } except Exception {
        discovered = [];
    }
    merged: list[ExtensionDecl] = merge_extension_decls(discovered, declared);
    declared_ids: dict[str, bool] = {};
    for d in declared {
        declared_ids[str(d.id)] = True;
    }
    first: list[ExtensionDecl] = [];
    rest: list[ExtensionDecl] = [];
    for item in merged {
        if declared_ids.get(str(item.id), False) {
            first.append(item);
        } else {
            rest.append(item);
        }
    }
    for extra in rest {
        first.append(extra);
    }
    return first;
}
