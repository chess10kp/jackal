import os;
import tempfile;

import from .ext_resources {
    EXT_PROMPT_PATHS,
    EXT_RESOURCE_WARNINGS,
    EXT_SKILL_PATHS,
    EXT_THEME_PATHS,
    collect_extension_resources,
    extension_resource_notes,
    extension_skill_paths,
    reset_extension_resources,
}
import from .skills { cached_skills, refresh_skills }

def _tmpdir -> str {
    return tempfile.mkdtemp(prefix="extres-");
}

def _write_skill(base: str, name: str) -> str {
    d = os.path.join(base, name);
    os.makedirs(d, exist_ok=True);
    fpath = os.path.join(d, "SKILL.md");
    with open(fpath, "w", encoding="utf-8") as fh {
        fh.write(
            "---\nname: "
            + name
            + "\ndescription: contributed by an extension\n---\n\nbody\n"
        );
    }
    return d;
}

test "collect resolves relative skill paths against the base cwd and dedupes" {
    base = _tmpdir();
    name = "ext-tmp-skill-a";
    skill_dir = _write_skill(base, name);
    verdict = {"verdict": {"skillPaths": [name, name, "missing-" + name]}, "extension_id": "ext.a"};
    res = collect_extension_resources([verdict], base);
    paths: list[str] = res["skillPaths"];
    assert len(paths) == 1, str(paths);
    assert paths[0] == skill_dir, str(paths[0]);
    assert extension_skill_paths() == paths;
    warnings = EXT_RESOURCE_WARNINGS;
    assert any("does not exist" in w for w in warnings), str(warnings);
    reset_extension_resources();
}

test "prompt and theme paths are recorded and reported as unsupported" {
    base = _tmpdir();
    verdict = {
        "verdict": {
            "skillPaths": [],
            "promptPaths": [os.path.join(base, "prompts")],
            "themePaths": [os.path.join(base, "themes.json")],
        },
        "extension_id": "ext.b",
    };
    res = collect_extension_resources([verdict], base);
    assert len(res["promptPaths"]) == 1, str(res);
    assert len(res["themePaths"]) == 1, str(res);
    assert EXT_PROMPT_PATHS == res["promptPaths"];
    assert EXT_THEME_PATHS == res["themePaths"];
    warnings = EXT_RESOURCE_WARNINGS;
    assert any("prompt templates are not supported" in w for w in warnings), str(warnings);
    assert any("themes are not supported" in w for w in warnings), str(warnings);
    notes = extension_resource_notes();
    assert len(notes) == 2, str(notes);
    reset_extension_resources();
}

test "results without a verdict object are ignored" {
    base = _tmpdir();
    res = collect_extension_resources(
        [None, {"result": "nope"}, {"verdict": None}], base
    );
    assert res["skillPaths"] == [], str(res);
    assert EXT_RESOURCE_WARNINGS == [], str(EXT_RESOURCE_WARNINGS);
    reset_extension_resources();
}

test "extension skill paths reach the skill catalog after refresh" {
    base = _tmpdir();
    name = "ext-tmp-skill-catalog";
    _write_skill(base, name);
    collect_extension_resources(
        [{"verdict": {"skillPaths": [name]}, "extension_id": "ext.c"}], base
    );
    refresh_skills();
    names: list[str] = [];
    for s in cached_skills() {
        names.append(str(s.get("name", "")));
    }
    assert name in names, str(names);
    reset_extension_resources();
    refresh_skills();
    names2: list[str] = [];
    for s in cached_skills() {
        names2.append(str(s.get("name", "")));
    }
    assert name not in names2, str(names2);
}
