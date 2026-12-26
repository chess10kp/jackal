impl path_inside(base: str, path: str, allow_equal: bool = False) -> bool {
    boundary: str = os.path.realpath(base);
    target: str = os.path.realpath(path);
    if target == boundary {
        return allow_equal;
    }
    return target.startswith(boundary.rstrip(os.sep) + os.sep);
}
