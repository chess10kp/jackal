import from tui.harness { open_tui }

def _fake_matches(n: int) -> list[list[str]] {
    out: list[list[str]] = [];
    for i in range(n) {
        out.append(["/cmd" + str(i), "desc " + str(i)]);
    }
    return out;
}

test "the slash palette lists every command, not just the first handful" {
    matches = _slash_command_candidates("/");
    assert len(matches) >= 24, str(len(matches));
    labels: list[str] = [];
    for m in matches {
        labels.append(str(m[0]));
    }
    assert "/skills" in labels, "missing /skills: " + str(labels);
    assert "/mcp" in labels, "missing /mcp: " + str(labels);
    assert "/explorer" in labels, "missing /explorer";
    narrowed = _slash_command_candidates("/mod");
    narrowed_labels: list[str] = [];
    for m in narrowed {
        narrowed_labels.append(str(m[0]));
    }
    assert "/model" in narrowed_labels, str(narrowed_labels);
    assert "/skills" not in narrowed_labels, str(narrowed_labels);
    assert len(narrowed) < len(matches);
}

test "the slash popup scrolls a window over a long list" {
    h = open_tui(columns=90, rows=24);
    try {
        rows = _slash_popup_rows(h.app, _fake_matches(25));
        assert len(rows) <= 10, "popup should stay compact: " + str(len(rows));
        assert rows[0].lstrip().startswith("→"), str(rows[0]);
        assert any("/25)" in str(r) for r in rows), str(rows);
        h.app.slash_sel = 24;
        tail_rows = _slash_popup_rows(h.app, _fake_matches(25));
        assert any("/cmd24" in str(r) for r in tail_rows), str(tail_rows);
        assert str(tail_rows[len(tail_rows) - 2]).lstrip().startswith("→ "), str(tail_rows);
        joined: str = " ".join([str(r) for r in tail_rows]);
        assert "/25)" in joined, joined;
        h.app.slash_sel = 0;
        short = _slash_popup_rows(h.app, _fake_matches(3));
        assert len(short) == 3, str(short);
        assert not any("/3)" in str(r) for r in short), str(short);
    } finally {
        h.close();
    }
}

test "the popup highlights the selected row even when it is scrolled" {
    h = open_tui(columns=90, rows=24);
    try {
        h.type_text("/");
        h.step(1);
        h.app.slash_sel = 22;
        h.app.dirty = True;
        h.step(1);
        assert h.app.slash_sel == 22, "post " + str(h.app.slash_sel);
        screen = h.screen();
        assert "→ /" in screen, screen;
        for row in screen.split("\n") {
            if row.strip().startswith("→") {
                assert row.strip().startswith("→ /"), str(row);
            }
        }
        assert "(23/" in screen, screen;
    } finally {
        h.close();
    }
}
