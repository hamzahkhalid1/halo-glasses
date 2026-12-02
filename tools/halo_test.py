"""
HALO bench test from a PC: talks to the board over Bluetooth exactly like the phone does.

  pip install bleak
  python tools/halo_test.py                   # 3 live frames (320x240), saved as JPEGs
  python tools/halo_test.py --sharp           # ... plus one sharp 800x600 frame
  python tools/halo_test.py --text "Hello"    # show text on the board's display
  python tools/halo_test.py --listen 20       # print touch-pad / fall / sleep events for 20 s
  python tools/halo_test.py --stream 10       # video speed test: frames per second for 10 s
  python tools/halo_test.py --stream 10 --size 2   # ... with the detailed live picture (1 = fast, 2 = detailed)

Works on Windows, macOS and Linux with a Bluetooth adapter. Close Bluefy / the HALO app first:
the board talks to one device at a time. A few seconds after connecting, the board asks to pair
(for iPhone notifications); on a PC you can ignore that request.
"""

import argparse
import asyncio
import pathlib
import sys
import time

try:
    from bleak import BleakClient, BleakScanner
except ImportError:
    sys.exit("This needs the bleak library:  pip install bleak")

# must match the firmware and link.html
FRAME = "7a1f0002-3c2b-4d8e-9a10-48414c4f0000"   # notify: 'S' + 4-byte length, then JPEG chunks
CTRL = "7a1f0003-3c2b-4d8e-9a10-48414c4f0000"    # write: 'F' live frame, 'H' sharp frame, '1'-'3' live size
TEXT = "7a1f0004-3c2b-4d8e-9a10-48414c4f0000"    # write: text for the display
EVENT = "7a1f0005-3c2b-4d8e-9a10-48414c4f0000"   # notify: events below

SIZES = {1: "small", 2: "medium", 3: "large"}   # GC2145 board: 400x300 / 800x600 / 800x600; others: 320x240 / 480x320 / 640x480

EVENTS = {
    "T": "tap", "H": "hold", "X": "FALL detected", "x": "fall cancelled ('I'm OK')",
    "S": "asleep (taken off)", "R": "awake",
}


class Frames:
    def __init__(self):
        self.reset()

    def reset(self):
        self.buf, self.want, self.done = bytearray(), None, asyncio.Event()

    def on_data(self, _, data: bytearray):
        if self.want is None and len(data) == 5 and data[0] == ord("S"):
            self.want = int.from_bytes(data[1:5], "little")
            return
        self.buf.extend(data)
        if self.want is not None and len(self.buf) >= self.want:
            self.done.set()


def on_event(_, data: bytearray):
    kind = chr(data[0]) if data else "?"
    if kind == "N":                                    # iPhone notification mirrored to the phone
        print("  event: notification", bytes(data[1:]).decode("utf-8", "replace").replace("\x1f", " | "))
    else:
        print(f"  event: {EVENTS.get(kind, repr(kind))}")


async def grab(client, frames, cmd, name, out, timeout):
    frames.reset()
    t = time.time()
    await client.write_gatt_char(CTRL, cmd, response=False)
    try:
        await asyncio.wait_for(frames.done.wait(), timeout)
    except asyncio.TimeoutError:
        pass
    data, secs = bytes(frames.buf), time.time() - t
    if frames.want is None:
        print(f"  {name}: FAILED, no frame (is the board asleep? see the serial monitor)")
        return False
    ok = len(data) == frames.want and data[:2] == b"\xff\xd8" and data[-2:] == b"\xff\xd9"
    path = out / f"{name}.jpg"
    path.write_bytes(data)
    status = "ok" if ok else f"INCOMPLETE ({len(data)} of {frames.want} bytes)"
    print(f"  {name}: {len(data):,} bytes in {secs:.2f}s, {status} -> {path}")
    return ok


async def stream(client, frames, out, seconds):
    """Like the phone: ask for the next frame the moment one arrives. Reports frames per second."""
    print(f"Streaming for {seconds:g} s...")
    n, total, t0, last = 0, 0, time.time(), None
    while time.time() - t0 < seconds:
        frames.reset()
        await client.write_gatt_char(CTRL, b"F", response=False)
        try:
            await asyncio.wait_for(frames.done.wait(), 5)
        except asyncio.TimeoutError:
            print("  a frame got lost, asking again")
            continue
        n += 1
        total += len(frames.buf)
        last = bytes(frames.buf)
    secs = time.time() - t0
    if not n:
        print("  stream: FAILED, no frames")
        return False
    (out / "stream_last.jpg").write_bytes(last)
    print(f"  stream: {n} frames in {secs:.1f}s = {n / secs:.1f} fps, "
          f"average {total / n / 1024:.1f} KB per frame, {total / secs / 1024:.1f} KB/s -> {out / 'stream_last.jpg'}")
    return True


async def main(a):
    print(f"Looking for '{a.name}'...")
    dev = await BleakScanner.find_device_by_name(a.name, timeout=10)
    if not dev:
        sys.exit(f"'{a.name}' not found. Is the board powered, and is nothing else connected to it?")
    out = pathlib.Path(a.out)
    out.mkdir(parents=True, exist_ok=True)
    frames, ok = Frames(), True
    async with BleakClient(dev) as client:
        print(f"Connected to {dev.address}")
        await client.start_notify(FRAME, frames.on_data)
        await client.start_notify(EVENT, on_event)
        if a.size:
            await client.write_gatt_char(CTRL, str(a.size).encode(), response=True)
            await asyncio.sleep(1.0)                   # the camera may restart at the new size
            print(f"  live size set to {SIZES[a.size]}")
        if a.text is not None:
            await client.write_gatt_char(TEXT, a.text.encode()[:500], response=True)
            print(f"  display text sent: {a.text!r}")
        for i in range(a.frames):
            ok &= await grab(client, frames, b"F", f"live{i + 1}", out, 10)
            await asyncio.sleep(0.5)
        if a.sharp:
            ok &= await grab(client, frames, b"H", "sharp", out, 30)
        if a.stream:
            ok &= await stream(client, frames, out, a.stream)
        if a.listen:
            print(f"Listening for events for {a.listen} s (tap or hold the touch pad)...")
            await asyncio.sleep(a.listen)
    print("PASS" if ok else "FAIL")
    return 0 if ok else 1


if __name__ == "__main__":
    p = argparse.ArgumentParser(description="Test HALO over Bluetooth from a PC.")
    p.add_argument("--name", default="HALO", help="Bluetooth name to look for (default HALO)")
    p.add_argument("--frames", type=int, default=3, help="live 320x240 frames to grab (default 3)")
    p.add_argument("--sharp", action="store_true", help="also grab one sharp 800x600 frame")
    p.add_argument("--text", help="text to show on the board's display")
    p.add_argument("--listen", type=float, default=0, help="seconds to print events (touch pad, fall, sleep)")
    p.add_argument("--stream", type=float, default=0, help="seconds of video speed test (frames per second)")
    p.add_argument("--size", type=int, choices=[1, 2, 3],
                   help="live picture: 1 = fast (400x300 on the GC2145 board, 320x240 on others), "
                        "2 = detailed (800x600 / 480x320), 3 = largest (800x600 / 640x480)")
    p.add_argument("--out", default="halo-frames", help="folder for the JPEGs (default ./halo-frames)")
    sys.exit(asyncio.run(main(p.parse_args())))
