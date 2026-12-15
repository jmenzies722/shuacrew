"""How well and how fast each local grounding model finds controls on THIS Mac's screen.

Answer key: `SHUACREW_GROUND_SET=<dir>` in a staged drive rehearsal writes a screenshot and the Mac's own list of
controls with their exact boxes (Accessibility). Each model is asked for each control by name; a hit is a point
inside the real box. Usage:
  python ground_bench.py <dir> holo2-4b venus-2b [--side 1568,1024] [--limit 40]
"""
from __future__ import annotations

import argparse
import glob
import json
import statistics
import time

from PIL import Image

from mlx_vlm.generate.common import PromptCacheState

from grounders import Grounder, describe, hit, targets


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("dir")
    ap.add_argument("models", nargs="+")
    ap.add_argument("--side", default="1568", help="long side(s) to resize to, comma separated")
    ap.add_argument("--limit", type=int, default=40)
    a = ap.parse_args()
    sets = [json.load(open(p)) for p in sorted(glob.glob(f"{a.dir}/*.json"))]
    for name in a.models:
        g = Grounder(name)
        print(f"== {name}: loaded in {g.load_ms} ms")
        for side in [int(s) for s in a.side.split(",")]:
            hits = near = asked = 0
            times: list[int] = []
            colds: list[int] = []
            misses: list[str] = []
            for s in sets:
                image = Image.open(s["image"]).convert("RGB")
                # The first question on a picture reads the picture (cold); the rest reuse that read.
                cache = PromptCacheState()
                colds.append(g.ground(image, "the Apple menu", long_side=side, cache=cache).ms)
                for e in targets(s["elements"])[: a.limit]:
                    p = g.ground(image, describe(e), long_side=side, cache=cache)
                    asked += 1
                    times.append(p.ms)
                    if p.x >= 0 and hit(p, e["box"], s["width"], s["height"]):
                        hits += 1
                    elif p.x >= 0 and hit(p, e["box"], s["width"], s["height"], slack=12):
                        near += 1
                    else:
                        misses.append(f"{e['name'][:30]} -> {p.raw.strip()[-40:]!r}")
            t = sorted(times)
            print(f"   side {side}: {hits}/{asked} hit ({100 * hits / max(asked, 1):.0f}%), +{near} within 12 px · "
                  f"first read {statistics.median(colds)} ms, then median {statistics.median(t)} ms, p90 {t[int(len(t) * 0.9) - 1]} ms")
            for m in misses[:8]:
                print("     miss:", m)
        del g


if __name__ == "__main__":
    t = time.time()
    main()
    print(f"total {time.time() - t:.0f} s")
