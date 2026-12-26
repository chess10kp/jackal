import tempfile;

test "path containment distinguishes aliases, siblings and symlink escapes" {
    with tempfile.TemporaryDirectory() as tmp {
        base = os.path.join(tmp, "project");
        alias = os.path.join(tmp, "alias");
        os.mkdir(base);
        os.symlink(base, alias);
        os.symlink(tmp, os.path.join(base, "escape"));
        assert not path_inside(base, alias);
        assert path_inside(base, alias, True);
        assert path_inside(alias, os.path.join(base, "new"));
        assert not path_inside(base, base + "-sibling");
        assert not path_inside(base, os.path.join(alias, "escape", "new"));
        assert path_inside(os.sep, base);
        assert not path_inside(os.sep, os.sep);
    }
}
