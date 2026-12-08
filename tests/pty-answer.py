"""Run a command in a pseudo-terminal and answer its prompts, like a person.

Usage: python3 -I tests/pty-answer.py <expect> <answer> [<expect> <answer> ...] -- <cmd> [args...]

Each <expect> is waited for in the output after the previous match; then
<answer> is typed followed by Enter. All output is copied to stdout, and the
command's exit status is returned. Gives up after 300 seconds.
"""
import os
import pty
import select
import sys
import time

sep = sys.argv.index("--")
pairs = sys.argv[1:sep]
cmd = sys.argv[sep + 1:]
steps = [(pairs[i].encode(), pairs[i + 1]) for i in range(0, len(pairs), 2)]

pid, fd = pty.fork()
if pid == 0:
    os.execvp(cmd[0], cmd)

buf = b""
pos = 0
deadline = time.time() + 300
while time.time() < deadline:
    ready, _, _ = select.select([fd], [], [], 0.5)
    if ready:
        try:
            data = os.read(fd, 4096)
        except OSError:
            break
        if not data:
            break
        buf += data
        sys.stdout.buffer.write(data)
        sys.stdout.flush()
    if steps:
        idx = buf.find(steps[0][0], pos)
        if idx >= 0:
            pos = idx + len(steps[0][0])
            time.sleep(0.3)
            os.write(fd, (steps[0][1] + "\r").encode())
            steps.pop(0)

_, status = os.waitpid(pid, 0)
sys.exit(os.waitstatus_to_exitcode(status))
