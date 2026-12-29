import os;
import subprocess;

import from .plugin_bridge_host { resolve_node_bin }
import from .plugin_bridge_support { resolve_host_mjs }

def _host_dir -> str {
    host: str = resolve_host_mjs();
    return os.path.dirname(str(host));
}

test "host surface covers the pinned Pi manifest" {
    host_dir: str = _host_dir();
    script: str = os.path.join(host_dir, "check_surface.mjs");
    node_bin: str = resolve_node_bin();
    res = subprocess.run([node_bin, script], capture_output=True, text=True, timeout=120.0);
    out: str = str(res.stdout) + str(res.stderr);
    assert res.returncode == 0, out;
}
