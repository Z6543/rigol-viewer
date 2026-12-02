import re
import time
from pathlib import Path

import pyvisa

IP = "192.168.124.196"
OUT_DIR = Path("screenshots")
INTERVAL = 0.5  # seconds between captures; set to None to capture once per Enter press

OUT_DIR.mkdir(exist_ok=True)

rm = pyvisa.ResourceManager("@py")
scope = rm.open_resource(f"TCPIP::{IP}::INSTR")
scope.timeout = 10000


def next_index():
    nums = [
        int(m.group(1))
        for p in OUT_DIR.glob("screen_*.png")
        if (m := re.fullmatch(r"screen_(\d+)\.png", p.name))
    ]
    return max(nums, default=0) + 1


def grab(path):
    scope.write(":DISP:DATA? ON,OFF,PNG")
    raw = scope.read_raw()
    ndig = int(chr(raw[1]))            # TMC header: #9XXXXXXXXX
    length = int(raw[2:2 + ndig])
    start = 2 + ndig
    path.write_bytes(raw[start:start + length])


i = next_index()
try:
    while True:
        if INTERVAL is None:
            input("Press Enter to capture (Ctrl+C to quit)...")
        path = OUT_DIR / f"screen_{i:04d}.png"
        grab(path)
        print("saved", path)
        i += 1
        if INTERVAL is not None:
            time.sleep(INTERVAL)
except KeyboardInterrupt:
    pass
finally:
    scope.close()