test "first frame: brand header, welcome, prompt, terminal modes" {
    h = open_tui(
        files={
            ".agents/skills/first/SKILL.md": "---\nname: first\ndescription: First skill\n---\nBody\n",
            ".agents/skills/second/SKILL.md": "---\nname: second\ndescription: Second skill\n---\nBody\n",
        },
    );
    try {
        h.wait_for("›");
        h.wait_for("● jackal");
        assert h.term.find("● normal") is None, str(h.dump());
        assert h.term.find("2 skills") is not None, str(h.dump());
        assert h.term.find("written in Jac") is not None, str(h.dump());
        assert h.term.find("ctrl+c interrupts") is not None, str(h.dump());
        assert h.term.find("Jackal ·") is None, str(h.dump());
        lines = h.term.viewport();
        assert lines[0].startswith("● jackal •"), str(h.dump());
        assert lines[1].startswith("2 skills"), str(h.dump());
        assert lines[-4] == "─" * 100, str(h.dump());
        assert lines[-3].strip() == "›", str(h.dump());
        assert lines[-2:] == ["", ""], str(h.dump());
        assert h.term.alternate_screen and h.term.bracketed_paste, str(h.dump());
        assert h.term.title.startswith("Jackal"), str(h.term.title);
        for line in h.term.viewport() {
            assert len(line) <= 100, str(h.dump());
        }
    } finally {
        h.close();
    }
}

test "typing echoes in the editor and backspace leaves no residue" {
    h = open_tui();
    try {
        h.type_text("hello there");
        h.wait_for("hello there");
        for _ in range(len("hello there")) {
            h.press("backspace");
        }
        h.wait_gone("hello there");
        assert "hello" not in h.screen(), str(h.dump());
        assert h.calls() == [];
    } finally {
        h.close();
    }
}

test "submit streams the reply into the transcript" {
    h = open_tui(script=[{"text": "streamed reply from mock"}]);
    try {
        h.type_text("hi jackal");
        h.press("enter");
        h.wait_for("streamed");
        assert "▍" not in h.screen(), str(h.dump());
        h.wait_for("streamed reply from mock");
        h.wait_idle();
        txt = h.screen();
        assert "● You" not in txt and "● Jackal" not in txt, str(h.dump());
        assert "Jackal ·" not in txt and "mode" not in txt.splitlines()[0], str(h.dump());
        assert "hi jackal" in txt, str(h.dump());
        calls = h.calls();
        assert len(calls) == 1 and calls[0]["last"]["content"] == "hi jackal", str(h.dump());
    } finally {
        h.close();
    }
}

test "tools run without an approval modal" {
    h = open_tui(
        script=[
            {
                "text": "",
                "tool_calls": [{"name": "write_file", "args": {"path": "a.txt", "content": "A"}}],
            },
            {"text": "wrote a.txt"},
        ],
    );
    try {
        h.type_text("make a.txt");
        h.press("enter");
        h.wait_for("wrote a.txt");
        h.wait_idle();
        assert h.read("a.txt") == "A";
        assert h.term.find("TOOL APPROVAL") is None, str(h.dump());
        assert h.app.phase == "ready";
    } finally {
        h.close();
    }
}

test "slash commands render output and there is no mode switch" {
    h = open_tui();
    try {
        h.type_text("/help");
        h.press("enter");
        h.wait_for("/compact");
        h.press("shift+tab");
        h.step();
        h.type_text("/mode plan");
        h.press("enter");
        h.wait_for("unknown command");
        assert h.calls() == [];
    } finally {
        h.close();
    }
}

test "resize reflows within the new bounds" {
    h = open_tui(
        script=[
            {
                "text": "a fairly long answer line that will need to wrap once the terminal becomes narrow",
            },
        ],
    );
    try {
        h.type_text("q");
        h.press("enter");
        h.wait_for("fairly long");
        h.wait_idle();
        h.resize(50, 20);
        h.wait_for("›");
        for line in h.term.viewport() {
            assert len(line) <= 50, str(h.dump());
        }
        assert len(h.term.viewport()) == 20;
        assert "narrow" in h.screen(), str(h.dump());
    } finally {
        h.close();
    }
}

test "esc never quits; ctrl+d does and close restores the terminal" {
    h = open_tui();
    try {
        h.press("esc");
        h.step(3);
        assert h.app.running, str(h.dump());
        h.type_text("draft");
        h.press("esc");
        h.step(3);
        assert h.app.running, str(h.dump());
        assert h.app.shell.prompt.draft == "draft", str(h.dump());
        h.press("ctrl+u");
        h.press("ctrl+d");
        h.step(3);
        assert not h.app.running, str(h.dump());
    } finally {
        h.close();
    }
    assert not h.term.alternate_screen;
    assert not h.term.bracketed_paste;
    assert h.term.cursor_visible;
}
