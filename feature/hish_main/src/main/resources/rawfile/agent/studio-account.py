#!/usr/bin/env python3
"""Guest-only agy PTY. Never persist PTY output, OAuth URLs or one-time input."""
import contextlib
import errno
import fcntl
import json
import os
import pathlib
import pty
import re
import secrets
import select
import signal
import socket
import struct
import subprocess
import sys
import termios
import time
from urllib.parse import parse_qsl, urlsplit

D = pathlib.Path('/run/antigravity-studio')
STATE, SOCK, LOCK = D/'account-state', D/'account-control', D/'account.lock'
START = ('login', 'usage', 'logout')
CONTROL = ('poll', 'cancel', 'code')
SOURCE = 'agy /usage (PTY)'
TICKET = re.compile(r'[a-f0-9]{24}')
CODE = re.compile(rb'[A-Za-z0-9_./+~=\-]{4,512}')
AUTH_PATHS = ('/o/oauth2/auth', '/o/oauth2/v2/auth')
PROMPT = re.compile(r'(?im)^\s*(?:[│┃]\s*)?(?:[❯›>]\s*(?:[│┃]|$)|(?:type (?:a |your )?(?:message|prompt)|ask (?:anything|antigravity))\b)')
LOGIN_SCREEN = re.compile(r'(?im)^\s*(?:[│┃❯›>]\s*)*(?:log in with google|sign in with google|authentication required|not authenticated)\b')
CODE_PROMPT = re.compile(r'(?i)\b(?:enter|paste)\b[^\n]{0,80}\bcode\b|(?:输入|粘贴)[^\n]{0,20}授权码')


def result(state, message, **extra):
    return dict(state=state, message=message, **extra)


def official_url(u):
    # Compare the raw authority and path, before any URL normalization. No callback URLs.
    if len(u) > 4096 or not re.fullmatch(r"[!-~]+", u) or re.search(r'''[\\#<>"']|%(?:0[0-9a-f]|1[0-9a-f]|7f|5c)|%(?![\da-f]{2})''', u, re.I):
        return False
    try:
        p = urlsplit(u)
        if p.scheme != 'https' or p.netloc not in ('accounts.google.com', 'accounts.google.com:443') or p.path not in AUTH_PATHS:
            return False
        params = dict(parse_qsl(p.query, strict_parsing=True, keep_blank_values=True))
        keys = [field.partition('=')[0] for field in p.query.split('&')]
        return (all(re.fullmatch(r'[a-zA-Z0-9_]+', k) for k in keys) and len(set(keys)) == len(keys)
                and params.get('response_type') == 'code' and bool(params.get('client_id'))
                and not {'code', 'access_token', 'id_token', 'refresh_token', 'client_secret'}.intersection(keys))
    except ValueError:
        return False


def public_url(text):
    # A PTY read may end mid-URL. Only consider complete, whitespace-delimited tokens.
    for match in re.finditer(r'(?<!\S)https://\S+(?=\s)', text):
        if official_url(match[0]):
            return match[0]
    return ''


def terminal_text(raw):
    text = raw.rsplit(b'\x1b[2J', 1)[-1].decode('utf-8', 'replace')
    text = re.sub(r'\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)', '', text)
    text = re.sub(r'\x1b\[[0-9;]*[Hf]', '\n', text)
    text = re.sub(r'\x1b\[[0-?]*[ -/]*[@-~]', '', text)
    return text.replace('\r\n', '\n').replace('\r', '\n')


# Closed grammar, not a balance estimator. Unknown panels/rows return unavailable.
TITLE = re.compile(r'(?:Models?\s*(?:&|and)\s*Quotas?|Model quotas?|模型(?:与|和)?(?:配额|额度))', re.I)
NAME = r'(?:Gemini|Claude|GPT)(?:[ -](?:Gemini|Claude|GPT|Flash|Pro|Opus|Sonnet|Haiku|models?|\d+(?:\.\d+)*))*'
GROUP = rf'{NAME}(?:(?: and | & | / |/){NAME})*'
WINDOW = r'(?:weekly|(?:five|5)[ -]hours?|每周|五小时)(?: (?:limit|quota))?'
VALUE = r'(?:[█▓▒░━─▉▊▋▌▍▎▏]+\s*)?(?:100(?:\.0+)?|\d{1,2}(?:\.\d+)?)\s*%(?: (?:remaining|left|used))?'
SEP = r'(?:\s*[:│|]\s*|\s+)'
ROW = re.compile(rf'({GROUP})(?:{SEP}(?:{WINDOW}))?{SEP}{VALUE}(?:{SEP}{VALUE})?', re.I)
SUBROW = re.compile(rf'{WINDOW}{SEP}{VALUE}', re.I)


def quota_lines(text):
    lines = [line.strip(' \t│┃┌┐└┘╭╮╰╯─━') for line in text.splitlines()]
    headers = [i for i, line in enumerate(lines) if TITLE.fullmatch(line)]
    if not headers:
        return ''
    out, group = [], ''
    for line in lines[headers[-1]+1:]:
        if not line or re.fullmatch(r'Model(?: group)?(?:\s*[│|]\s*|\s+)(?:Weekly|5[ -]hour)(?:\s*[│|]\s*|\s+)(?:Weekly|5[ -]hour)', line, re.I):
            continue
        if len(line) > 150:
            break
        if ROW.fullmatch(line):
            out.append(line)
            group = ''
        elif re.fullmatch(GROUP, line, re.I):
            group = line
        elif group and SUBROW.fullmatch(line):
            if group not in out:
                out.append(group)
            out.append(line)
        else:
            break
        if len(out) >= 14:
            break
    return '\n'.join(out) if sum(map(len, out)) <= 1680 else ''


def usage_result(rows='', message='本次未读到可核验的官方额度行。'):
    data = result('unavailable', message, source=SOURCE, at=int(time.time()))
    if rows:
        data.update(state='quota', message='本次读取的官方额度行：', quota=rows)
    return data


def failure(action):
    if action == 'usage':
        return usage_result()
    return result('failed', '本次登录未完成或已过期。' if action == 'login' else '官方 CLI 未确认退出；账号状态待核验。')


def load():
    try:
        return json.loads(STATE.read_text(encoding='ascii'))
    except (ValueError, OSError):
        return {}


def save(data):
    # Called only by the lock owner for starting/terminal metadata, never a browser reply.
    tmp = D/'account-state.tmp'
    tmp.write_text(json.dumps(data), encoding='ascii')
    tmp.replace(STATE)


def begin(action):
    with open(LOCK, 'a') as lock, socket.socket(socket.AF_UNIX) as server:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return result('error', '另一个账号操作仍在进行。')
        token = secrets.token_hex(12)
        initial = result('starting', '正在启动官方 CLI…', ticket=token, verb=action)
        SOCK.unlink(missing_ok=True)
        server.bind(str(SOCK))
        server.listen(4)
        try:
            save(initial)
            # Both descriptors are inherited *before* this process releases its copies.
            fds = (lock.fileno(), server.fileno())
            subprocess.Popen([sys.executable, '-B', __file__, 'worker', action, token, *map(str, fds)],
                             pass_fds=fds, cwd=D, start_new_session=True, stdin=subprocess.DEVNULL,
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        except Exception:
            SOCK.unlink(missing_ok=True)
            final = dict(failure(action), ticket=token, verb=action)
            save(final)
            return final
        return initial


def read_packet(sk, limit):
    with sk.makefile('rb') as src:
        data = src.readline(limit+1)
    if len(data) > limit or not data.endswith(b'\n'):
        raise ValueError('frame')
    packet = json.loads(data)
    if not isinstance(packet, dict):
        raise ValueError('frame')
    return packet


def send_packet(sk, data):
    sk.sendall(json.dumps(data).encode('ascii') + b'\n')


def stale(token):
    return result('expired', '此账号操作已结束或过期，请重新开始。', ticket=token)


class Operation:
    def __init__(self, action, token):
        self.action, self.ticket = action, token
        self.status = result('starting', '正在等待官方 CLI…')
        self.sent = False
        self.sent_at = 0.0

    def reply(self):
        return dict(self.status, ticket=self.ticket, verb=self.action)

    def control(self, packet, master):
        if packet.get('ticket') != self.ticket:
            return stale(str(packet.get('ticket', ''))[:24])
        op = packet.get('op')
        if op == 'cancel':
            self.status = result('cancelled', '已取消本次操作。')
        elif op == 'code':
            value = packet.pop('value', '')
            if self.action != 'login' or self.status['state'] != 'browser' or not isinstance(value, str) or not value.isascii() or not CODE.fullmatch(value.encode('ascii')):
                return result('error', '授权码或操作状态不正确。')
            self.status = result('checking', '已向官方 CLI 提交一次，等待结果…')
            self.sent_at = time.monotonic()
            # Consume before write; even a partial write or a lost reply must never be replayed.
            payload = value.encode('ascii') + b'\r'
            if os.write(master, payload) != len(payload):
                raise OSError('incomplete PTY input')
        elif op != 'poll':
            return result('error', '无效的账号动作。')
        return self.reply()


def claim_tty():
    os.setsid()
    fcntl.ioctl(0, termios.TIOCSCTTY, 0)


def interact(job, server, master, child):
    deadline = time.monotonic() + (300 if job.action == 'login' else 45)
    buf, changed = b'', time.monotonic()
    while time.monotonic() < deadline:
        ready, _, _ = select.select([master, server], [], [], 0.2)
        if master in ready:
            try:
                block = os.read(master, 8192)
            except OSError as e:
                if e.errno != errno.EIO:
                    raise
                block = b''
            if block:
                buf = (buf + block)[-49152:]
                changed = time.monotonic()
        text = terminal_text(buf)
        rc = child.poll()
        if job.action == 'login':
            if rc is not None:
                # Exit zero is only the CLI handoff; the host must verify a fresh ACP session/new.
                return result('cached', '终端登录已结束，正在核验新的 ACP 会话。') if rc == 0 else failure('login')
            if job.status['state'] == 'starting' and CODE_PROMPT.search(text):
                link = public_url(text)
                if not link:
                    return result('failed', '未识别官方 OAuth 地址，请在 Guest 终端运行 agy acp --login。')
                job.status = result('browser', '请在系统浏览器授权，将返回的一次性授权码粘贴到此处。', url=link)
            elif (job.status['state'] == 'checking' and CODE_PROMPT.search(text)
                  and time.monotonic() - job.sent_at >= 2.0):
                # The CLI refused the submitted code and asks again. The old code was consumed and is
                # never replayed; the user gets a fresh prompt and must paste a newly issued code.
                link = public_url(text)
                if link:
                    job.status = result('browser', '官方 CLI 未接受上一次授权码，请重新授权并粘贴新的一次性授权码。', url=link)
        elif not job.sent:
            if LOGIN_SCREEN.search(text):
                return usage_result(message='官方 CLI 要求先登录。') if job.action == 'usage' else result('signedOut', 'CLI 处于登录界面。')
            if PROMPT.search(text) and rc is None:
                os.write(master, b'/usage\r' if job.action == 'usage' else b'/logout\r')
                job.sent, buf = True, b''  # Never parse the startup/account screen as /usage output.
        elif job.action == 'usage':
            rows = quota_lines(text)
            if rows and (rc is not None or time.monotonic() - changed >= 0.7):
                return usage_result(rows)
        elif LOGIN_SCREEN.search(text) or re.search(r'(?im)^\s*(?:successfully (?:signed|logged) out|(?:signed|logged) out successfully)[.!]?\s*$', text):
            return result('signedOut', '官方 CLI 已确认退出。')
        if rc is not None:
            return failure(job.action)
        if server in ready:
            conn, _ = server.accept()
            with conn:
                conn.settimeout(1)
                try:
                    packet = read_packet(conn, 1600)
                except (ValueError, OSError):
                    continue
                if time.monotonic() >= deadline:
                    break
                previous_state = job.status['state']
                reply = job.control(packet, master)
                # 只清理本次有效提交前的输出；轮询必须保留跨批读取的拒绝提示和授权链接。
                if previous_state == 'browser' and job.status['state'] == 'checking':
                    buf = b''
                with contextlib.suppress(OSError):
                    send_packet(conn, reply)
                if job.status['state'] == 'cancelled':
                    return job.status
    return failure(job.action)


def worker(action, token, lock_fd, sock_fd):
    job = Operation(action, token)
    with os.fdopen(lock_fd, 'a'), socket.socket(fileno=sock_fd) as server:
        master = child = None
        try:
            master, slave = pty.openpty()
            with os.fdopen(slave, 'rb', buffering=0) as tty:
                attr = termios.tcgetattr(tty)
                attr[3] &= ~(termios.ECHO | termios.ECHONL)
                termios.tcsetattr(tty, termios.TCSANOW, attr)
                cols = 4096 if action == 'login' else 180
                fcntl.ioctl(tty, termios.TIOCSWINSZ, struct.pack('HHHH', 40, cols, 0, 0))
                env = dict(os.environ, BROWSER='/bin/false', COLUMNS=str(cols), LINES='40', NO_COLOR='1')
                args = ['agy', 'acp', '--login'] if action == 'login' else ['agy']
                child = subprocess.Popen(args, cwd=D, env=env, stdin=tty, stdout=tty, stderr=tty,
                                         close_fds=True, preexec_fn=claim_tty)
            final = interact(job, server, master, child)
        except Exception:
            final = failure(action)
        finally:
            if master is not None:
                os.close(master)
            if child and child.poll() is None:
                with contextlib.suppress(ProcessLookupError):
                    os.killpg(child.pid, signal.SIGTERM)
                try:
                    child.wait(timeout=1)
                except subprocess.TimeoutExpired:
                    with contextlib.suppress(ProcessLookupError):
                        os.killpg(child.pid, signal.SIGKILL)
                    child.wait()
        save(dict(final, ticket=token, verb=action))
        SOCK.unlink(missing_ok=True)


def command(op, token):
    state = load()
    if not TICKET.fullmatch(token) or state.get('ticket') != token:
        return stale(token) if TICKET.fullmatch(token) else result('error', '账号操作已失效。')
    if state['state'] != 'starting':
        return state if op == 'poll' else stale(token)
    packet = dict(op=op, ticket=token)
    if op == 'code':
        raw = sys.stdin.buffer.read(513)
        if state.get('verb') != 'login' or not CODE.fullmatch(raw):
            return result('error', '授权码格式不正确。')
        packet['value'] = raw.decode('ascii')
    try:
        with socket.socket(socket.AF_UNIX) as sk:
            sk.settimeout(3)
            sk.connect(str(SOCK))
            send_packet(sk, packet)
            return read_packet(sk, 20000)
    except (OSError, ValueError):
        current = load()
        if op == 'poll' and current.get('ticket') == token and current.get('state') != 'starting':
            return current
        with open(LOCK, 'a') as lock:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                return result('error', '账号服务正在处理，请查询状态；请勿重新提交授权码。')
        return stale(token)


if __name__ == '__main__':
    os.umask(0o077)
    a = sys.argv[1:]
    try:
        if len(a) == 5 and a[0] == 'worker' and a[1] in START and TICKET.fullmatch(a[2]):
            worker(a[1], a[2], int(a[3]), int(a[4]))
            sys.exit(0)
        if len(a) == 1 and a[0] in START:
            response = begin(a[0])
        elif len(a) == 2 and a[0] in CONTROL:
            response = command(*a)
        else:
            response = result('error', '无效的账号动作。')
    except Exception:
        response = result('error', '本次账号操作未完成，请查询状态。')
    print(json.dumps(response, ensure_ascii=True), flush=True)
