# Pitch replay

`omnituner-replay` runs recorded clips through the tuner's input stage (`PitchFrontEnd`) and `PitchEngine`, the same code the app runs on the phone, and scores what the tuner would have shown. Use it to check that a detection change helps on real recordings before it ships.

## Run it

```bash
cd ios/Packages/OmniTunerCore
swift run -c release omnituner-replay Replay/clips --timeline
```

Options:

- `--timeline` prints what the tuner showed over time for each clip.
- `--lowest HZ` sets the tuning's lowest string. The default is 82.41 (guitar low E), which matches Auto mode in standard tuning.
- `--json FILE` writes the scores.
- `--baseline FILE` compares against earlier scores and exits 1 if any clip got worse.

To check a change, save the scores before it and compare after it:

```bash
swift run -c release omnituner-replay Replay/clips --json Replay/baseline.json
# change the engine
swift run -c release omnituner-replay Replay/clips --baseline Replay/baseline.json
```

## Name the clips

The part of the file name before the first `_` says what the tuner should show:

| File name | Expected |
| --- | --- |
| `E2_soft.m4a` | E2 |
| `G3-B3_fast.m4a` | G3, then B3 |
| `voice_hum.m4a`, `talk_near.m4a`, `room_quiet.m4a` | nothing (also `noise`, `silence`, `none`) |

A note scores as correct within 150 cents of the label, so a string that's a little out of tune still counts. Label it with the string you meant to play. A clip with any other label is replayed but not scored.

## Record the clips

Record on the iPhone with Voice Memos. Set Settings → Apps → Voice Memos → Audio Quality to Lossless first. Hold the phone the way you would while tuning. Keep each clip short: start recording, play, stop. AirDrop the files to the Mac and put them in `Replay/clips/`.

Voice Memos is close to what the app hears but not identical. The app records in measurement mode, which turns off the iPhone's own voice processing and gain.

A useful first set:

- Each open string, plucked normally: `E2_normal`, `A2_normal`, `D3_normal`, `G3_normal`, `B3_normal`, `E4_normal`.
- Each open string, plucked softly, unplugged if it's an electric: `E2_soft` through `E4_soft`.
- A string still ringing when the next is plucked: `G3-B3_fast`, `D3-G3_fast`, `B3-E4_fast`.
- Your voice with no guitar: `voice_hum`, `voice_ah`, `talk_near`.
- A string played while you talk: `A2_withtalk`.
- The room with nothing playing: `room_quiet`.

## Read the scores

| Column | Meaning |
| --- | --- |
| lock ms | Time until the tuner first locked on the right note. |
| correct | Share of shown frames on the right note. |
| octave | Frames shown an octave or another harmonic away (x2, x3, x4 or /2, /3, /4). |
| wrong | Frames shown on some other note. |
| held ms | Longest unbroken run on the right note. |
| changes | How often the shown note changed. One note should give 0. |
| false ms | For voice and room clips: how long the tuner showed any note. |
| order | For two-note clips: whether both notes appeared in order. |

## Other tunings

`shift_clips.py` pitch-shifts every labelled clip by whole semitones and renames it with the
shifted notes, so the same real recordings test drop D, D standard, baritone and so on. Write
the output outside the repo (the clips contain voices), then score each shift with the lowest
string of that tuning:

```
python3 Replay/shift_clips.py Replay/clips /tmp/shifted -5,-2,2
.build/release/omnituner-replay /tmp/shifted/k-2 --lowest 73.42
```

Shifting also moves the guitar body's resonances, so treat a shifted clip as a stress test,
not a recording of a retuned string.
