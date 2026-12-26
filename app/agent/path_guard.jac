"""Check containment after resolving filesystem links on both paths."""

import os;

def path_inside(base: str, path: str, allow_equal: bool = False) -> bool;
