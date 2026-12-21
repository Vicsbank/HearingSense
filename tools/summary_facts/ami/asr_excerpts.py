"""Cut the fact-list excerpts out of the AMI headset mixes and transcribe each whole excerpt.
asr_excerpts.py cut | whisper <repo> <tag> | parakeet <repo> <tag>"""
import sys, json, glob, os, wave, re, subprocess, time
H = os.path.expanduser("~/.cache/hearingsense/ami")
def excerpts():
    for f in sorted(glob.glob(f"{H}/facts/*_x[12].facts.json")):
        d = json.load(open(f)); yield d["dialog"], d["dialog"].split("_")[0], d["start"], d["end"], f
def cut():
    os.makedirs(f"{H}/clips", exist_ok=True); rows = ["id\tspeaker\ttext"]; man = []
    for name, m, s, e, f in excerpts():
        ref = [l for l in json.load(open(f"{H}/ref/{m}.reference.json")) if l["start"] >= s - 0.01 and l["end"] <= e + 0.01]
        with wave.open(f"{H}/audio/{m}.Mix-Headset.wav") as a:
            r = a.getframerate(); a.setpos(int(max(0, s - 0.2) * r))
            with wave.open(f"{H}/clips/{name}.wav", "wb") as c:
                c.setparams(a.getparams()); c.writeframes(a.readframes(int((e - s + 0.4) * r)))
        subprocess.run(["afconvert", "-f", "AIFF", "-d", "BEI16", f"{H}/clips/{name}.wav", f"{H}/clips/{name}.aiff"], check=True)
        rows.append(f"{name}\t1\t" + " ".join(l["text"] for l in ref).replace("\t", " "))
        json.dump([{"speaker": "ABCD".index(l["speaker"]) + 1, "start": l["start"] - s, "end": l["end"] - s, "text": l["text"]} for l in ref],
                  open(f"{H}/scripts/{name}.ref.script.json", "w"), indent=1)
        man.append({"name": name, "script": f"{H}/scripts/{name}.ref.script.json", "facts": f})
        print(name, len(ref), "segments", "%.0f s" % (e - s))
    open(f"{H}/clips/lines.tsv", "w").write("\n".join(rows) + "\n")
    json.dump(man, open(f"{H}/manifest_x_ref.json", "w"), indent=1)
def write(tag, segs):
    man = []
    for name, m, s, e, f in excerpts():
        json.dump([{"speaker": 1, "start": a, "end": b, "text": t.strip()} for a, b, t in segs[name] if t.strip()], open(f"{H}/scripts/{name}.{tag}.script.json", "w"), indent=1)
        man.append({"name": name, "script": f"{H}/scripts/{name}.{tag}.script.json", "facts": f})
    json.dump(man, open(f"{H}/manifest_x_{tag}.json", "w"), indent=1)
if sys.argv[1] == "cut": cut()
elif sys.argv[1] == "whisper":
    import mlx_whisper
    segs, t0 = {}, time.time()
    for name, *_ in excerpts():
        o = mlx_whisper.transcribe(f"{H}/clips/{name}.wav", path_or_hf_repo=sys.argv[2], language="en", temperature=0.0, condition_on_previous_text=False)
        segs[name] = [(x["start"], x["end"], x["text"]) for x in o["segments"]]
    print("seconds %.0f" % (time.time() - t0)); write(sys.argv[3], segs)
elif sys.argv[1] == "parakeet":
    from parakeet_mlx import from_pretrained
    model = from_pretrained(sys.argv[2]); segs, t0 = {}, time.time()
    for name, *_ in excerpts():
        o = model.transcribe(f"{H}/clips/{name}.wav", chunk_duration=120, overlap_duration=15)
        segs[name] = [(x.start, x.end, x.text) for x in o.sentences]
    print("seconds %.0f" % (time.time() - t0)); write(sys.argv[3], segs)
