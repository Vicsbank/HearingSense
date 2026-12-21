"""wer.py <tag>...: word error rate of each excerpt transcript against the human reference (whole excerpt, time order)."""
import sys, json, re, os
H = os.path.expanduser("~/.cache/hearingsense/ami")
NUM = {"zero":"0","one":"1","two":"2","three":"3","four":"4","five":"5","six":"6","seven":"7","eight":"8","nine":"9","ten":"10","okay":"ok","mm-hmm":"","mm":"","hmm":"","uh":"","um":"","uh-huh":"","mm-kay":"ok","yeah":"yeah","'kay":"ok"}
def norm(t):
    t = t.lower().replace("-", " ")
    return [NUM.get(w, w) for w in re.sub(r"[^a-z0-9' ]", " ", t).split() if NUM.get(w, w)]
def errs(r, h):
    d = list(range(len(h) + 1))
    for i in range(1, len(r) + 1):
        p, d[0] = d[0], i
        for j in range(1, len(h) + 1):
            p, d[j] = d[j], min(d[j] + 1, d[j - 1] + 1, p + (r[i - 1] != h[j - 1]))
    return d[-1]
man = json.load(open(f"{H}/manifest_x_ref.json"))
for tag in sys.argv[1:]:
    E = N = 0
    for it in man:
        r = norm(" ".join(l["text"] for l in json.load(open(it["script"]))))
        h = norm(" ".join(l["text"] for l in json.load(open(f"{H}/scripts/{it['name']}.{tag}.script.json"))))
        E += errs(r, h); N += len(r)
    print(tag, "WER %.3f" % (E / N), "ref words", N)
