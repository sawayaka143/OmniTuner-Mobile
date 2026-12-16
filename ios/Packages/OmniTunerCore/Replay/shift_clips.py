# Pitch-shift labelled clips by k semitones (decode, relabel the sample rate, resample to 48 kHz)
# and rename them with the shifted notes, to check the tuner on other tunings with real recordings.
# usage: python3 shift_clips.py <clips dir> <out dir> -12,-5,-2,2,5
# Score each k with --lowest set to the shifted tuning: 82.41 * 2^(k/12) for guitar.
import os, re, struct, subprocess, sys
src, out, ks = sys.argv[1], sys.argv[2], [int(k) for k in sys.argv[3].split(",")]
NAMES = ["C","C#","D","D#","E","F","F#","G","G#","A","A#","B"]
def shift_note(tok, k):
    m = re.fullmatch(r"([A-G])(#|b)?(-?\d)", tok)
    if not m: return None
    n = NAMES.index(m.group(1)) + (1 if m.group(2) == "#" else -1 if m.group(2) == "b" else 0)
    midi = (int(m.group(3)) + 1) * 12 + n + k
    return f"{NAMES[midi % 12]}{midi // 12 - 1}"
def relabel(stem, k):
    label, _, rest = stem.partition("_")
    if label.lower() in {"voice","talk","room","noise","silence","none"}: return stem
    notes = [shift_note(t, k) for t in label.split("-")]
    if None in notes: return None
    return "-".join(notes) + "_" + rest
def patch_rate(path, factor):
    d = bytearray(open(path, "rb").read()); i = 12
    while i < len(d):
        cid, size = d[i:i+4], struct.unpack("<I", d[i+4:i+8])[0]
        if cid == b"fmt ":
            sr = struct.unpack("<I", d[i+12:i+16])[0]; br = struct.unpack("<I", d[i+16:i+20])[0]
            struct.pack_into("<I", d, i+12, round(sr * factor)); struct.pack_into("<I", d, i+16, round(br * factor))
            open(path, "wb").write(d); return sr
        i += 8 + size + (size & 1)
    raise SystemExit("no fmt chunk in " + path)
for f in sorted(os.listdir(src)):
    stem, ext = os.path.splitext(f)
    if ext.lower() not in (".m4a", ".wav", ".caf") or stem.startswith(("live_", "phone-session")): continue
    for k in ks:
        name = relabel(stem, k)
        if not name: continue
        d = os.path.join(out, f"k{k:+d}"); os.makedirs(d, exist_ok=True)
        tmp = os.path.join(d, ".tmp.wav"); dst = os.path.join(d, name + ".wav")
        subprocess.run(["afconvert", "-f", "WAVE", "-d", "LEF32", "-c", "1", os.path.join(src, f), tmp], check=True)
        patch_rate(tmp, 2 ** (k / 12))
        subprocess.run(["afconvert", "-f", "WAVE", "-d", "LEF32@48000", "-c", "1", tmp, dst], check=True)
        os.remove(tmp)
print("done")
