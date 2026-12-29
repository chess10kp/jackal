"""Black-box Jackal scenarios. Only synthetic data enters the child or failure screen."""
import errno
import json
import os
from pathlib import Path
import pty
import select
import signal
import subprocess
import tempfile
import termios
import time

END = b'\x1b[?2026l'
ESC = b'\x1b'
BACKSPACE = b'\x7f'


def require(ok, message):
    if not ok:
        raise AssertionError(message)


class Fixture:
    def __init__(self, binary, samples):
        self.binary = binary
        self.samples = samples
        self.proc = None
        self.pending = bytearray()

    def __enter__(self):
        self.temp = tempfile.TemporaryDirectory(prefix='jackal-scenario-')
        base = Path(self.temp.name)
        self.project = base / 'project'
        self.agent = base / 'agent'
        self.script = base / 'responses.json'
        self.log = base / 'calls.jsonl'
        for directory in (self.project, self.agent, base / 'pi'):
            directory.mkdir()
        self.env = dict(HOME=str(base), PATH=os.environ['PATH'], LANG='C.UTF-8',
                        TERM='xterm-256color', JACKAL_AGENT_DIR=str(self.agent),
                        PI_CODING_AGENT_DIR=str(base / 'pi'), JACKAL_MODEL='mock',
                        JACKAL_MOCK_SCRIPT=str(self.script), JACKAL_MOCK_LOG=str(self.log),
                        JACKAL_TRUST_PROJECT='0', JACKAL_MCP_NO_IMPORT='1',
                        JACKAL_SANDBOX_ROOT=str(self.project), JACKAL_SKIP_NET_TESTS='1')
        return self

    def __exit__(self, kind, error, tb):
        try:
            if self.proc is not None:
                if error is not None:
                    error.add_note('Last terminal screen:\n' + self.text)
                try:
                    os.killpg(self.proc.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                self.proc.wait()
                os.close(self.fd)
        finally:
            self.temp.cleanup()

    def calls(self):
        if not self.log.exists():
            return []
        return [json.loads(line) for line in self.log.read_text().splitlines()]

    @property
    def text(self):
        return '\n'.join(line.rstrip() for line in self.screen.display)

    def start(self, *steps, cols=140, rows=40):
        import pyte
        self.script.write_text(json.dumps(steps))
        self.screen = pyte.Screen(cols, rows)
        self.stream = pyte.ByteStream(self.screen)
        self.fd, slave = pty.openpty()
        try:
            termios.tcsetwinsize(slave, (rows, cols))
            start = time.monotonic()
            self.proc = subprocess.Popen([self.binary], stdin=slave, stdout=slave, stderr=slave,
                                         cwd=self.project, env=self.env, start_new_session=True)
        except BaseException:
            os.close(self.fd)
            raise
        finally:
            os.close(slave)
        self.wait('startup', lambda text: 'jackal' in text and 'mock' in text, start)

    def read(self, deadline, label):
        remaining = deadline - time.monotonic()
        if remaining <= 0 or not select.select([self.fd], [], [], remaining)[0]:
            raise TimeoutError(f'{label}: deadline exceeded')
        try:
            return os.read(self.fd, 65536)
        except OSError as error:
            if error.errno != errno.EIO:
                raise
            return b''

    def wait(self, label, matches, start, timeout=8):
        # Deduce latency from receipt of a complete synchronized frame, not a sleep,
        # a partial ANSI write, or time spent decoding the matching screen in pyte.
        deadline = start + timeout
        while True:
            end = self.pending.find(END)
            if end < 0:
                chunk = self.read(deadline, label)
                if not chunk:
                    raise RuntimeError(f'{label}: PTY closed, exit={self.proc.poll()}')
                self.received = time.monotonic()
                self.pending.extend(chunk)
                if len(self.pending) > 4 * 1024 * 1024:
                    raise RuntimeError(f'{label}: unterminated frame')
                continue
            stop = end + len(END)
            self.stream.feed(bytes(self.pending[:stop]))
            del self.pending[:stop]
            if self.received >= start and matches(self.text):
                self.samples.setdefault(label, []).append((self.received - start) * 1000)
                return

    def send(self, keys, label, matches):
        data = keys.encode() if isinstance(keys, str) else keys
        start = time.monotonic()
        require(os.write(self.fd, data) == len(data), f'{label}: partial key write')
        self.wait(label, matches, start)

    def close_cleanly(self):
        deadline = time.monotonic() + 4
        os.write(self.fd, b'\x04')
        tail = bytes(self.pending)
        while chunk := self.read(deadline, 'shutdown'):
            tail = (tail + chunk)[-65536:]
        require(self.proc.wait(timeout=2) == 0, 'nonzero exit on Ctrl+D')
        require(b'\x1b[?1049l' in tail and b'\x1b[?25h' in tail, 'terminal modes not restored')


def cli(f):
    for args, code, expected in [(['--help'], 0, 'Usage: jackal'), (['-V'], 0, 'jackal '),
                                 (['--unknown'], 2, 'Unsupported arguments'), ([], 1, 'real TTY')]:
        result = subprocess.run([f.binary, *args], cwd=f.project, env=f.env, timeout=5,
                                stdin=subprocess.DEVNULL, capture_output=True, text=True)
        require(result.returncode == code and expected in result.stdout + result.stderr,
                f'{args}: {result.returncode}: {result.stdout} {result.stderr}')
    require(not f.calls(), 'CLI flags must not invoke a model')


def editor(f):
    f.start({'text': 'paste received'}, cols=80, rows=24)
    f.send('界', 'input.wide', lambda t: t.endswith('› 界'))
    require(f.screen.cursor.x == 4, 'wide glyph cursor drift')
    f.send(BACKSPACE, 'input.erase', lambda t: t.endswith('›'))
    f.send(b'\x1b[200~alpha beta\x1b[201~', 'input.paste', lambda t: t.endswith('› alpha beta'))
    require(not f.calls(), 'paste submitted before Enter')
    f.send('\r', 'turn.paste', lambda t: 'paste received' in t)
    require([c['last']['content'] for c in f.calls()] == ['alpha beta'], 'wrong submitted text')
    f.screen.resize(lines=30, columns=100)
    start = time.monotonic()
    termios.tcsetwinsize(f.fd, (30, 100))
    f.wait('resize', lambda t: t.endswith('›') and 'paste received' in t, start)
    require(f.screen.cursor.y == 29, 'prompt did not follow resize')
    f.close_cleanly()


def tool_loop(f):
    f.start({'tool_calls': [{'name': 'write_file', 'args': {'path': 'result.txt', 'content': 'saved'}}]},
            {'text': 'write complete'})
    f.send('create result\r', 'turn.tool', lambda t: 'write complete' in t)
    require((f.project / 'result.txt').read_text() == 'saved', 'tool did not persist the result')
    calls = f.calls()
    require(len(calls) == 2 and 'write_file' in calls[0]['tools'] and calls[1]['last']['role'] == 'tool',
            'missing tool definition or tool result on second request')
    f.close_cleanly()


def recovery(f):
    f.start({'error': 'HTTP 400: invalid request'}, {'text': 'recovered successfully'})
    f.send('first turn\r', 'turn.error', lambda t: 'invalid request' in t)
    f.send('second turn\r', 'turn.recovery', lambda t: 'recovered successfully' in t)
    require([c['last']['content'] for c in f.calls()] == ['first turn', 'second turn'],
            'unexpected retries or lost input after error')
    f.close_cleanly()


def overlay(f):
    f.send('/mcp', 'input.completion', lambda t: t.endswith('› /mcp'))
    f.send('\r', 'input.open', lambda t: 'MCP STATUS' in t)
    f.send('a', 'input.wizard', lambda t: 'MCP ADD SERVER' in t and 'MCP STATUS' not in t)
    for n in range(1, 9):
        f.send('z', 'input.modal-edit', lambda t: 'z' * n in t)
    for n in range(8, 0, -1):
        f.send(BACKSPACE, 'input.modal-erase', lambda t: 'z' * n not in t)
    f.send(ESC, 'input.back', lambda t: 'MCP STATUS' in t and 'MCP ADD SERVER' not in t)
    f.send(ESC, 'input.close', lambda t: 'MCP STATUS' not in t)


def navigate(f):
    for n in range(1, 11):
        f.send('x', 'input.type', lambda t: t.endswith('› ' + 'x' * n))
    for n in range(9, -1, -1):
        f.send(BACKSPACE, 'input.erase', lambda t: t.endswith(('› ' + 'x' * n).rstrip()))
    for key, label in [(b'\x1b[5~', 'page-up'), (b'\x1b[6~', 'page-down'),
                       (b'\x1b[1;2A', 'line-up'), (b'\x1b[1;2B', 'line-down')]:
        for _ in range(6):
            before = f.screen.display[2:-2]
            f.send(key, 'input.' + label, lambda t: f.screen.display[2:-2] != before)
        require(('row0999' in f.text) == label.endswith('down'), 'scroll did not leave or regain tail')
    before = f.screen.display[2:-2]
    overlay(f)
    require(f.screen.display[2:-2] == before, 'closing overlay left stale cells on transcript')
    f.close_cleanly()


def long_reply(f):
    f.start({'text': '\n'.join(f'row{i:04} ' + 'abcdefghij ' * 7 for i in range(1000))})
    f.send('large reply\r', 'turn.1000-lines', lambda t: 'row0999' in t and 'working' not in t)
    navigate(f)


def history(f):
    sid = 'sess_1234567890123'
    directory = f.project / '.jackal/sessions'
    directory.mkdir(parents=True)
    messages = [{'role': 'assistant' if i % 2 else 'user', 'content': f'row{i:04} example'}
                for i in range(1000)]
    (directory / (sid + '.json')).write_text(json.dumps(dict(sessionId=sid, sessionName='fixture',
        cwd=str(f.project), updatedAt='2026-12-29T00:00:00Z', messages=messages)))
    f.start()
    f.send('/resume ' + sid + '\r', 'resume.1000-messages', lambda t: 'row0999' in t)
    navigate(f)
    require(not f.calls(), 'resume/navigation made a provider request')


def permissions(f):
    (f.agent / 'config.json').write_text(json.dumps({'permissions': {'default': 'ask'}}))
    target = f.project / 'consent.txt'
    request = {'tool_calls': [{'name': 'write_file', 'args': {'path': target.name, 'content': 'once'}}]}
    f.start(request, {'text': 'denial returned'}, request, {'text': 'approval returned'},
            request, {'text': 'second denial returned'})
    for n, (key, answer) in enumerate([('n', 'denial returned'), ('y', 'approval returned'),
                                       ('n', 'second denial returned')]):
        f.send(f'attempt {n}\r', 'turn.prompt', lambda t: 'Tool permission' in t and 'consent.txt' in t)
        require(not target.exists(), 'write happened before consent')
        f.send(key, 'turn.decision', lambda t: answer in t and 'Tool permission' not in t)
        if key == 'y':
            require(target.read_text() == 'once', 'approved write did not execute')
            target.unlink()
        else:
            require(not target.exists(), 'denied write executed')
            require('permission denied' in f.calls()[-1]['last']['content'], 'denial not sent to model')
    f.close_cleanly()


def account_picker(f):
    key = 'oaiapp_fixture:fixture'
    registration = {'client_id': 'oaiapp_fixture', 'subject': 'fixture', 'email': 'fixture@example.invalid'}
    path = f.agent / 'openai-accounts.json'
    saved = {'active': key, 'accounts': {key: registration}}
    path.write_text(json.dumps(saved))
    f.start({'text': 'still using mock'})
    f.send('/login openai\r', 'input.accounts', lambda t: registration['email'] in t)
    f.send(ESC, 'input.cancel-login', lambda t: registration['email'] not in t)
    require(json.loads(path.read_text()) == saved and not f.calls(), 'cancel changed account or invoked model')
    f.send('continue\r', 'turn.after-login-cancel', lambda t: 'still using mock' in t)
    f.close_cleanly()


CASES = {'cli': cli, 'pty.editor': editor, 'pty.tools': tool_loop, 'pty.recovery': recovery,
         'pty.permissions': permissions, 'pty.accounts': account_picker,
         'pty.long-reply': long_reply, 'pty.history': history}
