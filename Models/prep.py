import csv, sys, re, random, json, collections
raw, out = sys.argv[1], sys.argv[2]
YES = {"swda": {"qy_qr","qw","qo","qrr","qw^d","qy^d","ad"}, "mrda": {"q"}, "dyda": {"question","directive"}}
NO = {"swda": {"sd","sv_fx","b","aa","ba_fe","ny","nn","bk","h","fc","fp","ft","fa","na","ng","no","ar","oo_co_cc"},
      "mrda": {"s","b","f"}, "dyda": {"inform","commissive"}}

def norm(t):
    t = t.lower().replace("’", "'")
    t = re.sub(r"\s+(n't|'s|'re|'ve|'ll|'d|'m)\b", r"\1", t)
    t = re.sub(r"[^a-z0-9' ]+", " ", t)
    t = re.sub(r"\s+", " ", t).strip()
    return t

random.seed(7)
splits = {}
for split in ["train", "dev", "test"]:
    rows = []
    for ds in ["swda", "mrda", "dyda"]:
        for r in csv.DictReader(open(f"{raw}/{ds}-{split}.csv", encoding="utf-8")):
            lab = r["Dialogue_Act"]
            y = "answer" if lab in YES[ds] else "skip" if lab in NO[ds] else None
            if y is None: continue
            t = norm(r["Utterance"])
            if len(t.split()) < 2: continue
            rows.append((t, y, ds))
    # Keep every positive; cap negatives at 2x positives per source so no source drowns the rest.
    by = collections.defaultdict(list)
    for t, y, ds in rows: by[(ds, y)].append((t, y))
    keep = []
    for ds in ["swda", "mrda", "dyda"]:
        pos, neg = by[(ds, "answer")], by[(ds, "skip")]
        random.shuffle(neg)
        keep += pos + neg[: 2 * len(pos)]
    random.shuffle(keep)
    # Dedupe exact text, keep first label.
    seen, uniq = set(), []
    for t, y in keep:
        if t in seen: continue
        seen.add(t); uniq.append({"text": t, "label": y})
    json.dump(uniq, open(f"{out}/{split}.json", "w"))
    c = collections.Counter(r["label"] for r in uniq)
    print(split, len(uniq), dict(c))
