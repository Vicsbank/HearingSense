"""Reference transcript of AMI meetings from the manual annotations (NXT words + segments).
Usage: ami_reference.py <annotations dir> <out dir> MEETING..."""
import sys, re, json, html, glob, os
ann, out = sys.argv[1], sys.argv[2]
for m in sys.argv[3:]:
    lines = []
    for wf in sorted(glob.glob(f"{ann}/words/{m}.*.words.xml")):
        spk = os.path.basename(wf).split(".")[1]
        words = {}
        order = []
        for tag, body in re.findall(r"<w ([^>]*)>([^<]*)</w>", open(wf, encoding="latin-1").read()):
            a = dict(re.findall(r'([\w:]+)="([^"]*)"', tag))
            i = int(a["nite:id"].rsplit("words", 1)[1])
            words[i] = (html.unescape(body), a.get("punc") == "true", float(a.get("starttime", "nan")), float(a.get("endtime", "nan")))
        seg = open(f"{ann}/segments/{m}.{spk}.segments.xml", encoding="latin-1").read()
        for s, e, href in re.findall(r'transcriber_start="([\d.]+)" transcriber_end="([\d.]+)">\s*<nite:child href="([^"]*)"', seg):
            ids = [int(x) for x in re.findall(r"words(\d+)\)", href)]
            lo, hi = ids[0], ids[-1]
            text = ""
            for i in range(lo, hi + 1):
                if i not in words: continue
                w, p = words[i][0], words[i][1]
                text += w if (p or not text) else " " + w
            if text.strip():
                lines.append({"speaker": spk, "start": float(s), "end": float(e), "text": text.strip()})
    lines.sort(key=lambda l: l["start"])
    json.dump(lines, open(f"{out}/{m}.reference.json", "w"), indent=1)
    n = sum(len(l["text"].split()) for l in lines)
    print(m, "segments", len(lines), "words", n, "end %.0fs" % max(l["end"] for l in lines))
