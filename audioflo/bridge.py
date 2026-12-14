#!/usr/bin/env python3
"""Read Tetris trigger lines on stdin and play them with SuperCollider.

Each line is: <kind> <level> <intervalMs> <profile>
kind is key, fall, lock, drop, clear, tetris, stop, or go.
profile is pulse, riff, rubber, or glassline.

AUDIOFLO_LANG_PORT and AUDIOFLO_SERVER_PORT override the UDP ports (57140/57141).
Exits with code 3 when sclang is not installed.
"""

import os
import shutil
import signal
import socket
import struct
import subprocess
import sys
import threading
import time

LANG_PORT = int(os.environ.get("AUDIOFLO_LANG_PORT", "57140"))
SERVER_PORT = int(os.environ.get("AUDIOFLO_SERVER_PORT", "57141"))
PROFILES = ("pulse", "riff", "rubber", "glassline")
NO_SCLANG = 3  # exit code the widget reads as "SuperCollider is not installed"
HERE = os.path.dirname(os.path.abspath(__file__))
STATE_DIR = os.path.join(
    os.environ.get("XDG_STATE_HOME") or os.path.expanduser("~/.local/state"), "omarchy"
)
LOG_PATH = os.path.join(STATE_DIR, "audioflo.log")
READY_PATH = os.path.join(STATE_DIR, "audioflo.ready")

proc = None
ready = threading.Event()
queue = []
queue_lock = threading.Lock()
port_lock = threading.Lock()
lang_port = LANG_PORT
sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)


def log(message):
    try:
        os.makedirs(os.path.dirname(LOG_PATH), exist_ok=True)
        with open(LOG_PATH, "a", encoding="utf-8") as handle:
            handle.write(time.strftime("%H:%M:%S ") + message + "\n")
    except OSError:
        pass


def pad(data):
    extra = (4 - (len(data) % 4)) % 4
    return data + (b"\x00" * extra)


def osc_message(address, args):
    tags = ","
    body = b""
    for value in args:
        if isinstance(value, str):
            tags += "s"
            body += pad(value.encode("utf-8") + b"\x00")
        else:
            tags += "f"
            body += struct.pack(">f", float(value))
    return pad(address.encode("utf-8") + b"\x00") + pad(tags.encode("utf-8") + b"\x00") + body


def set_port(port):
    global lang_port
    with port_lock:
        if port == lang_port:
            return
        lang_port = port
    log("lang port %d" % port)


def current_port():
    with port_lock:
        return lang_port


def send(kind, level, interval, profile="pulse"):
    packet = osc_message("/audioflo", [kind, level, interval, profile])
    sock.sendto(packet, ("127.0.0.1", current_port()))


def flush_queue():
    with queue_lock:
        pending = list(queue)
        queue.clear()
    for item in pending:
        send(*item)


def remember(kind, level, interval, profile="pulse"):
    with queue_lock:
        queue.append((kind, level, interval, profile))
        if len(queue) > 48:
            del queue[:-48]


def mark_ready(how):
    if ready.is_set():
        return
    log("ready via " + how)
    ready.set()
    flush_queue()


def watch_sclang(pipe):
    for line in pipe:
        text = line.rstrip()
        log("sc " + text)
        parts = text.split()
        if len(parts) == 2 and parts[0] == "port" and parts[1].isdigit():
            set_port(int(parts[1]))
        if "Audioflo ready" in text:
            mark_ready("stdout")
        if "ERROR" in text or "Exception" in text or "server failed" in text:
            log("sclang reported a failure")


def watch_ready_file():
    while not ready.is_set():
        try:
            raw = open(READY_PATH, encoding="utf-8").read().strip()
        except OSError:
            raw = ""
        if raw.isdigit():
            set_port(int(raw))
            mark_ready("file")
            return
        time.sleep(0.1)


def start_sclang():
    global proc
    try:
        os.remove(READY_PATH)
    except OSError:
        pass
    cmd = ["sclang", "-D", "-u", str(LANG_PORT), os.path.join(HERE, "engine.scd")]
    if shutil.which("stdbuf"):
        cmd = ["stdbuf", "-oL", "-eL", *cmd]
    if shutil.which("pw-jack"):
        cmd = ["pw-jack", *cmd]
    env = os.environ.copy()
    env["QT_QPA_PLATFORM"] = "offscreen"
    env["AUDIOFLO_SERVER_PORT"] = str(SERVER_PORT)
    env["AUDIOFLO_READY_PATH"] = READY_PATH
    env["AUDIOFLO_BRIDGE_PID"] = str(os.getpid())
    log("start " + " ".join(cmd))
    proc = subprocess.Popen(
        cmd,
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        env=env,
        text=True,
        bufsize=1,
        start_new_session=True,
    )
    threading.Thread(target=watch_sclang, args=(proc.stdout,), daemon=True).start()
    threading.Thread(target=watch_ready_file, daemon=True).start()


def stop_sclang():
    if proc is None or proc.poll() is not None:
        return
    try:
        os.killpg(proc.pid, signal.SIGTERM)
    except ProcessLookupError:
        return
    try:
        proc.wait(timeout=2)
    except subprocess.TimeoutExpired:
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass


def shutdown(signum=None, frame=None):
    log("stop")
    stop_sclang()
    sys.exit(0)


last_log = 0.0


def parse_line(line):
    """Return (kind, level, intervalMs) for a trigger line, or None if blank."""
    parts = line.split()
    if not parts:
        return None
    kind = parts[0][:16]
    try:
        level = float(parts[1]) if len(parts) > 1 else 1.0
    except ValueError:
        level = 1.0
    try:
        interval = float(parts[2]) if len(parts) > 2 else 780.0
    except ValueError:
        interval = 780.0
    return kind, level, interval


def dispatch(line):
    global last_log
    parsed = parse_line(line)
    if parsed is None:
        return
    kind, level, interval = parsed
    parts = line.split()
    profile = parts[3] if len(parts) > 3 else "pulse"
    if profile not in PROFILES:
        profile = "pulse"
    now = time.time()
    if kind in ("stop", "go") or (now - last_log) >= 0.5:
        log("trig %s level=%g interval=%g %s" % (kind, level, interval, profile))
        last_log = now
    if not ready.is_set():
        remember(kind, level, interval, profile)
        return
    flush_queue()
    send(kind, level, interval, profile)


def main():
    signal.signal(signal.SIGTERM, shutdown)
    signal.signal(signal.SIGINT, shutdown)
    log("bridge up")
    if not shutil.which("sclang"):
        log("sclang not found; install SuperCollider to hear Audioflo")
        sys.exit(NO_SCLANG)
    start_sclang()
    try:
        for line in sys.stdin:
            dispatch(line.strip())
            if proc.poll() is not None:
                log("sclang exited")
                sys.exit(1)
    except BrokenPipeError:
        pass
    finally:
        stop_sclang()


if __name__ == "__main__":
    main()
