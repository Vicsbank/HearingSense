#!/usr/bin/env python3
"""Makes SYNTHETIC cafe babble for the summary benchmark: four macOS voices that do not speak in the
benchmark dialogs read unrelated small talk, offset in time, summed and normalized.
Output: data/test_signals/noise/babble4.wav (16 kHz mono, not committed). Mixed in with
`hs-speech-eval transcribe-list --mix file:data/test_signals/noise/babble4.wav --snr 10`."""
import array, os, subprocess, tempfile, wave

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT = os.path.join(ROOT, "data/test_signals/noise/babble4.wav")
TALK = {
    "Eddy (English (US))": "So we finally tried that new bakery near the station and honestly the bread was amazing. "
        "My cousin keeps telling me to go hiking with her but I always find an excuse. Did you watch the game last night? "
        "I think the referee missed at least three calls. Anyway the kids are doing well and school is keeping them busy.",
    "Flo (English (US))": "I told him the garden needs more sun but he planted the tomatoes by the fence anyway. "
        "We should really repaint the kitchen this summer, the color is starting to look tired. "
        "Have you heard from your sister lately? She sounded happy on the phone last week.",
    "Sandy (English (US))": "The coffee here used to be better, they changed the beans or something. "
        "My manager wants everyone back in the office but nobody is excited about the commute. "
        "We watched a documentary about whales and it was surprisingly moving. You would love it.",
    "Aman (English (India))": "The traffic this morning was terrible, everyone was honking for no reason. "
        "I am thinking about learning the guitar again, I stopped years ago. "
        "My neighbor has a new puppy and it barks at every single bicycle that goes past.",
}
RATE = 16000


def render(voice, text, folder):
    aiff, wav = os.path.join(folder, "v.aiff"), os.path.join(folder, "v.wav")
    subprocess.run(["say", "-v", voice, "-o", aiff, text + " " + text], check=True)
    subprocess.run(["afconvert", "-f", "WAVE", "-d", f"LEI16@{RATE}", "-c", "1", aiff, wav], check=True)
    with wave.open(wav) as handle:
        return array.array("h", handle.readframes(handle.getnframes()))


def main():
    with tempfile.TemporaryDirectory() as folder:
        tracks = [render(v, t, folder) for v, t in TALK.items()]
    length = min(len(t) for t in tracks)
    mixed = [0.0] * length
    for n, track in enumerate(tracks):
        shift = n * RATE * 3  # each voice starts at a different point of its text
        for i in range(length):
            mixed[i] += track[(i + shift) % len(track)]
    peak = max(abs(x) for x in mixed) or 1.0
    out = array.array("h", (int(x / peak * 20000) for x in mixed))
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with wave.open(OUT, "wb") as handle:
        handle.setnchannels(1); handle.setsampwidth(2); handle.setframerate(RATE); handle.writeframes(out.tobytes())
    print(f"wrote {OUT}: {length / RATE:.0f} s")


if __name__ == "__main__":
    main()
