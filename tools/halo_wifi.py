"""
Put HALO on Wi-Fi for live video. Plug the glasses into this computer by USB first.

  pip install pyserial
  python tools/halo_wifi.py              # asks for the Wi-Fi name and password, then shows the video address
  python tools/halo_wifi.py --status     # show the video address again
  python tools/halo_wifi.py --new-key    # make a new viewing key (old addresses stop working)
  python tools/halo_wifi.py --forget     # take HALO off Wi-Fi

The password is typed without being shown, sent to the glasses over the USB cable and saved on them.
It isn't stored on this computer. The glasses only use 2.4 GHz Wi-Fi: for an iPhone Personal Hotspot,
turn on "Maximize Compatibility".
"""

import argparse
import getpass
import sys
import time

try:
    import serial
    from serial.tools import list_ports
except ImportError:
    sys.exit("This needs the pyserial library:  pip install pyserial")

USB_IDS = {0x1A86, 0x10C4, 0x303A, 0x0403}      # CH340, CP210x, Espressif USB, FTDI


def find_port():
    ports = [p for p in list_ports.comports() if p.vid in USB_IDS]
    if not ports:
        sys.exit("Couldn't find the glasses. Plug them in by USB, or name the port: --port COM3")
    if len(ports) > 1:
        print("Several boards found, using", ports[0].device, "(pick another with --port)")
    return ports[0].device


def talk(port, line, wait, done_words):
    s = serial.Serial()
    s.port, s.baudrate, s.timeout = port, 115200, 0.2
    s.dtr = s.rts = False                        # don't reset the glasses when the port opens
    try:
        s.open()
    except serial.SerialException as e:
        sys.exit(f"Couldn't open {port}: {e}\nClose the Arduino Serial Monitor or anything else using it.")
    with s:
        time.sleep(0.3)
        s.reset_input_buffer()
        s.write((line + "\n").encode("utf-8"))
        end, buf, shown = time.time() + wait, b"", False
        while time.time() < end:
            buf += s.read(512)
            while b"\n" in buf:
                raw, buf = buf.split(b"\n", 1)
                text = raw.decode("utf-8", "replace").strip()
                if text.startswith("Wi-Fi:"):
                    print(" ", text[6:].strip()); shown = True
                    if any(w in text for w in done_words):
                        return True
        if not shown:
            print("  No answer from the glasses. Are they running the latest halo_stage1 firmware?")
        return False


def main():
    p = argparse.ArgumentParser(description="Put HALO on Wi-Fi for live video.")
    p.add_argument("--port", help="serial port, e.g. COM3 or /dev/ttyUSB0 (found automatically)")
    g = p.add_mutually_exclusive_group()
    g.add_argument("--status", action="store_true", help="show the video address")
    g.add_argument("--new-key", action="store_true", help="make a new viewing key")
    g.add_argument("--forget", action="store_true", help="take HALO off Wi-Fi")
    a = p.parse_args()
    port = a.port or find_port()

    if a.status:
        talk(port, "WIFI?", 3, ["watch live video", "not set up", "not connected"])
        return
    if a.new_key:
        talk(port, "WIFI NEWKEY", 3, ["watch live video", "not set up", "not connected"])
        return
    if a.forget:
        talk(port, "WIFI OFF", 3, ["forgotten"])
        return

    print("HALO Wi-Fi setup (2.4 GHz networks only)")
    name = input("  Wi-Fi name: ").strip()
    password = getpass.getpass("  Wi-Fi password (not shown): ")
    if not name or any(c in name + password for c in "\t\r\n"):
        sys.exit("The name can't be empty, and neither can contain tabs or line breaks.")
    print("Sending to the glasses and joining...")
    ok = talk(port, f"WIFI {name}\t{password}", 45, ["watch live video", "can't join"])
    password = None
    if ok:
        print("\nOpen that address on your phone (same Wi-Fi). Keep the key private: anyone with it can see the camera.")


if __name__ == "__main__":
    main()
