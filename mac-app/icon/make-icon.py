"""Makes AppIcon.icns from AppIcon.svg. Only needed after changing the drawing. Needs rsvg-convert."""
import struct
import subprocess
from pathlib import Path

here = Path(__file__).parent
parts = b""
for kind, size in [(b"icp4", 16), (b"icp5", 32), (b"ic11", 32), (b"ic12", 64), (b"ic07", 128), (b"ic13", 256), (b"ic08", 256), (b"ic14", 512), (b"ic09", 512), (b"ic10", 1024)]:
    png = subprocess.run(["rsvg-convert", "-w", str(size), "-h", str(size), str(here / "AppIcon.svg")], check=True, capture_output=True).stdout
    parts += kind + struct.pack(">I", len(png) + 8) + png
(here / "AppIcon.icns").write_bytes(b"icns" + struct.pack(">I", len(parts) + 8) + parts)
