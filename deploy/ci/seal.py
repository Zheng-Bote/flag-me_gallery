"""Bedient `flagme-config seal` über ein Pseudo-Terminal.

Das Programm nimmt Geheimnisse absichtlich nur am Terminal an. Nur für CI, mit
Zufallswerten. Aufruf: seal.py <passwortdatei> <flagme-config> <argumente…>
"""

import os
import pty
import sys

password = open(sys.argv[1], encoding="ascii").read().strip().encode()
pid, terminal = pty.fork()
if pid == 0:
    os.execv(sys.argv[2], sys.argv[2:])

output = b""
answered = 0
while True:
    try:
        chunk = os.read(terminal, 1024)
    except OSError:  # Linux meldet so das Ende des Terminals
        break
    if not chunk:
        break
    output += chunk
    if output.count(b"/db_password: ") > answered:
        answered += 1
        os.write(terminal, password + b"\n")

code = os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1])
if code != 0 or answered != 2:
    sys.exit(f"seal fehlgeschlagen (exit {code}, {answered} Eingaben)")
