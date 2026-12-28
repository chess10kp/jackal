"""Run inside a disposable grading tree, never the agent's checkout."""
import importlib.util
import json
import os
import platform
import subprocess
import sys
import tempfile
from pathlib import Path
from types import SimpleNamespace


def load(path):
    spec = importlib.util.spec_from_file_location(path.stem, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    assert not any(name.startswith('jaclang') for name in sys.modules)
    return module


def version(scope, tmp):
    api = load(scope / 'version_info.py')
    package = scope.parent / 'jac.toml'
    package.write_text('[project]\nversion="1.2.3"')
    dev = tmp / 'jac.toml'
    dev.write_text('[project]\nversion="2.0.1"')
    assert api.resolve_cli_version(str(tmp)) == '2.0.1'
    dev.write_text('invalid[')
    assert api.resolve_cli_version(str(tmp)) == api.resolve_cli_version() == '1.2.3'
    package.unlink()
    dist = tmp / 'jaclang-7.5.dist-info'
    dist.mkdir()
    (dist / 'METADATA').write_text('Name: jaclang\nVersion: 7.5\n')
    sys.path.insert(0, str(tmp))
    assert api.resolve_cli_version() == '7.5'
    os.environ.update(TERM='dumb')
    assert not api.should_use_color() and not api.use_emoji()
    assert api.render_version_line('2') == f'jac 2  ({platform.system()} {platform.machine()})'
    os.environ.update(TERM='xterm', NO_EMOJI='1', NO_COLOR='1')
    assert not api.should_use_color() and not api.use_emoji()
    del os.environ['NO_EMOJI'], os.environ['NO_COLOR']
    assert api.use_emoji()
    with open(os.devnull, 'w') as redirected:
        original = sys.stdout
        try:
            sys.stdout = redirected
            assert not api.should_use_color()
        finally:
            sys.stdout = original


def recovery(scope, tmp):
    api = load(scope / 'dep_roots.py')
    build = tmp / 'build'
    config = SimpleNamespace(project_root=tmp, toml_path=tmp / 'jac.toml', get_build_dir=lambda: build)
    assert api.read_deps_roots(tmp) == []
    depmap = build / 'deps.json'
    assert api.deps_map_path(config) == depmap
    generation = build / 'dependencies/g1'
    stage = build / 'stage'
    stage.mkdir(parents=True)
    generation.mkdir(parents=True)
    journal = build / 'dependencies/transaction.json'
    active = build / 'packages'
    journal.write_text(json.dumps(dict(generation=str(generation), stage=str(stage), active=str(active))))
    depmap.write_text('not json')
    assert api.read_deps_map(config) == {} and journal.exists() and not active.exists()
    packages = generation / 'packages'
    packages.mkdir()
    manifest = dict(packages=[{'local': str(packages), 'root': str(tmp)}, {'root': str(stage)}, None, {'local': str(tmp / 'missing')}])
    (stage / 'deps.json').write_text(json.dumps(manifest))
    for name in ('jac.toml', 'jac.lock'):
        (stage / name).write_text('next-' + name)
    assert api.read_deps_map(config) == manifest
    assert not journal.exists() and active.is_symlink() and active.resolve() == packages
    for name in ('jac.toml', 'jac.lock'):
        assert (tmp / name).read_text() == 'next-' + name
    # Supply the project layout through Python's import boundary after bootstrap.
    project = tmp / 'jaclang/project'
    project.mkdir(parents=True)
    (project / 'config.py').write_text('from types import SimpleNamespace\ndef get_config_for_path(path):\n    return SimpleNamespace(get_build_dir=lambda: path / "build")\n')
    sys.path.insert(0, str(tmp))
    roots = api.read_deps_roots(tmp)
    assert roots == [str(packages), str(stage)]
    roots.clear()
    assert api.read_deps_roots(tmp) == [str(packages), str(stage)]
    stamp = depmap.stat().st_mtime + 5
    depmap.write_text('{"packages": []}')
    os.utime(depmap, (stamp, stamp))
    assert api.read_deps_roots(tmp) == []


def main():
    if not __debug__:
        raise RuntimeError('grading requires assertions')
    task = json.loads(Path('grade.json').read_text())
    scope = Path(task['scope'])
    if task['tests']:
        version_text = subprocess.check_output(['neojac', '--version'], text=True)
        if not version_text.startswith('neojac 0.8.4 '):
            raise RuntimeError(version_text)
        if scope == Path('app'):
            subprocess.run(['neojac', 'install', '--frozen'], cwd=scope, check=True, timeout=90)
        for module in task['tests']:
            subprocess.run(['neojac', 'test', module], cwd=scope, check=True, timeout=180)
    else:
        with tempfile.TemporaryDirectory() as temp:
            {'seed-version': version, 'dependency-recovery': recovery}[task['name']](scope, Path(temp))
    print('PASS', task['name'])


if __name__ == '__main__':
    main()
