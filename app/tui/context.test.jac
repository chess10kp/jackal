import os;
import shutil;
import tempfile;

import from tui.harness { open_tui }

test "file index walks a plain project and skips vendor dirs" {
    tmp: str = tempfile.mkdtemp(prefix="jackal-file-index-");
    try {
        os.makedirs(os.path.join(tmp, "src"));
        os.makedirs(os.path.join(tmp, "node_modules", "dep"));
        os.makedirs(os.path.join(tmp, ".git"));
        for rel in ["a.txt", "src/b.jac", "node_modules/dep/c.js", ".git/HEAD"] {
            path = os.path.join(tmp, rel);
            fh = open(path, "w");
            fh.write("x");
            fh.close();
        }
        paths = file_index_paths(tmp);
        assert "a.txt" in paths, str(paths);
        assert "src/b.jac" in paths, str(paths);
        for p in paths {
            assert not str(p).startswith("node_modules/"), str(p);
            assert not str(p).startswith(".git/"), str(p);
        }
    } finally {
        shutil.rmtree(tmp, ignore_errors=True);
    }
}

test "file search matches substrings and reports the parent dir" {
    tmp: str = tempfile.mkdtemp(prefix="jackal-file-search-");
    try {
        os.makedirs(os.path.join(tmp, "src"));
        os.makedirs(os.path.join(tmp, "docs"));
        for rel in ["src/index.jac", "src/main.jac", "docs/notes.md"] {
            path = os.path.join(tmp, rel);
            fh = open(path, "w");
            fh.write("x");
            fh.close();
        }
        found = file_search(tmp, "ind", 5);
        assert len(found) == 1, str(found);
        assert found[0][0] == "src/index.jac", str(found);
        assert found[0][1] == "src", str(found);
        assert file_search(tmp, "", 2) == [
            [str(p), os.path.dirname(str(p)) or "./"]
            for p in file_index_paths(tmp)[:2]
        ];
        assert len(file_search(tmp, "zzz-nothing", 5)) == 0;
    } finally {
        shutil.rmtree(tmp, ignore_errors=True);
    }
}

test "recently used files outrank the rest" {
    tmp: str = tempfile.mkdtemp(prefix="jackal-file-frecency-");
    saved = os.environ.get("JACKAL_AGENT_DIR");
    try {
        os.makedirs(os.path.join(tmp, "a"));
        for rel in ["a/x1.txt", "a/x2.txt"] {
            path = os.path.join(tmp, rel);
            fh = open(path, "w");
            fh.write("x");
            fh.close();
        }
        os.environ["JACKAL_AGENT_DIR"] = os.path.join(tmp, "agent");
        _FILE_FRECENCY_LOADED = False;
        _FILE_FRECENCY_CACHE.clear();
        assert file_search(tmp, "x", 2)[0][0] == "a/x1.txt";
        record_file_use(tmp, "a/x2.txt");
        record_file_use(tmp, "a/x2.txt");
        assert file_search(tmp, "x", 2)[0][0] == "a/x2.txt";
        assert os.path.isfile(os.path.join(tmp, "agent", "file-frecency.json"));
    } finally {
        if saved is None {
            os.environ.pop("JACKAL_AGENT_DIR", None);
        } else {
            os.environ["JACKAL_AGENT_DIR"] = str(saved);
        }
        _FILE_FRECENCY_LOADED = False;
        _FILE_FRECENCY_CACHE.clear();
        shutil.rmtree(tmp, ignore_errors=True);
    }
}

test "typing an @ token opens a file popup and accepting splices the path" {
    h = open_tui(files={"src/app.jac": "x\n", "src/apple.txt": "y\n", "docs/notes.md": "z\n"});
    try {
        h.type_text("@app");
        h.step(2);
        state = _mention_popup_state(h.app);
        assert state is not None, "no mention popup";
        matches: list[list[str]] = list(state.get("matches", []));
        assert len(matches) >= 2, str(matches);
        assert any(str(m[0]).endswith("app.jac") for m in matches), str(matches);
        assert "src/app.jac" in h.screen(), h.dump();
        h.press("tab");
        h.step(1);
        draft = str(h.app.shell.prompt.draft);
        assert draft.startswith("@"), draft;
        assert "app.jac" in draft, draft;
        assert draft.endswith(" "), draft;
        assert _mention_popup_state(h.app) is None, "popup stayed open after accept";
    } finally {
        h.close();
    }
}

test "escape dismisses the @ popup for the current draft" {
    h = open_tui(files={"src/app.jac": "x\n"});
    try {
        h.type_text("@app");
        h.step(2);
        assert _mention_popup_state(h.app) is not None;
        h.press("escape");
        h.step(1);
        assert _mention_popup_state(h.app) is None, "popup came back after escape";
        assert str(h.app.shell.prompt.draft) == "@app";
    } finally {
        h.close();
    }
}

test "an email-style at-sign does not open the file popup" {
    h = open_tui(files={"src/app.jac": "x\n"});
    try {
        h.type_text("mail me at foo@bar");
        h.step(2);
        assert _mention_popup_state(h.app) is None, "popup opened inside an email";
        h.app.shell.prompt.draft = "look at @src";
        h.app.shell.prompt.caret = len(str(h.app.shell.prompt.draft));
        state = _mention_popup_state(h.app);
        assert state is not None, "popup missing after a real @mention";
    } finally {
        h.close();
    }
}
