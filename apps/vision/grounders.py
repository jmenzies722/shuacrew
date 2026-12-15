"""Local GUI grounding models on Apple Silicon (MLX), one interface for all of them.

Each model gets a screenshot and a description of one control ("Send button", "the gear icon") and answers with a
click point. Prompts and coordinate spaces are the ones the model makers publish:
- Holo2 (H Company cookbook): JSON {"x","y"} in 0-1000, thinking turned off in the chat template.
- UI-Venus (inclusionAI grounding code): "[x,y]" in 0-1000.
Nothing leaves the Mac: weights come from the Hugging Face cache, pictures arrive in memory.
"""
from __future__ import annotations

import json
import re
import time
from dataclasses import dataclass

from PIL import Image

HOLO_SCHEMA = {
    "properties": {
        "x": {"description": "The x coordinate, normalized between 0 and 1000.", "maximum": 1000, "minimum": 0, "title": "X", "type": "integer"},
        "y": {"description": "The y coordinate, normalized between 0 and 1000.", "maximum": 1000, "minimum": 0, "title": "Y", "type": "integer"},
    },
    "required": ["x", "y"],
    "title": "ClickCoordinates",
    "type": "object",
}
HOLO_PROMPT = (
    "Localize an element on the GUI image according to the provided target and output a click position.\n"
    f"     * You must output a valid JSON following the format: {HOLO_SCHEMA}\n"
    "     Your target is:"
)
VENUS_PROMPT = (
    "Output the center point of the position corresponding to the following instruction: \n"
    "{instruction}. \n\n"
    "The output should just be the coordinates of a point, in the format [x,y]. "
    "Additionally, if the task is infeasible (e.g., the task is not related to the image), "
    "the output should be [-1,-1]."
)

MODELS = {
    "holo2-4b": {"repo": "mlx-community/Holo2-4B-4bit", "style": "holo"},
    "venus-2b": {"repo": "mlx-community/UI-Venus-1.5-2B-6bit", "style": "venus"},
    "venus-8b": {"repo": "mlx-community/UI-Venus-1.5-8B-4bit", "style": "venus"},
}


@dataclass
class Point:
    x: float  # 0..1 of the image
    y: float
    raw: str
    ms: int


def parse(style: str, text: str) -> tuple[float, float] | None:
    """The click point in 0..1, or None when the model found nothing or answered off-format."""
    body = text.split("</think>")[-1]
    if style == "holo":
        m = re.search(r'"?x"?\s*:\s*(-?\d+(?:\.\d+)?)\s*,\s*"?y"?\s*:\s*(-?\d+(?:\.\d+)?)', body)
    else:
        m = re.search(r"\[\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)\s*\]", body)
    if not m:
        return None
    x, y = float(m.group(1)), float(m.group(2))
    if x < 0 or y < 0:
        return None
    return min(x, 1000) / 1000, min(y, 1000) / 1000


class Grounder:
    def __init__(self, name: str):
        from mlx_vlm import load

        spec = MODELS[name]
        self.name, self.style = name, spec["style"]
        t = time.time()
        self.model, self.processor = load(spec["repo"])
        self.load_ms = int((time.time() - t) * 1000)

    def _prompt(self, target: str) -> str:
        if self.style == "holo":
            text = f"{HOLO_PROMPT}\n{target}"
        else:
            text = VENUS_PROMPT.replace("{instruction}", target)
        messages = [{"role": "user", "content": [{"type": "image"}, {"type": "text", "text": text}]}]
        tpl = getattr(self.processor, "apply_chat_template", None) or self.processor.tokenizer.apply_chat_template
        # Holo2 is a thinking model: localisation runs with thinking off (the cookbook does the same).
        return tpl(messages, tokenize=False, add_generation_prompt=True, thinking=False, enable_thinking=False)

    def ground(self, image: Image.Image, target: str, long_side: int | None = None, cache=None) -> Point:
        """`cache`: a PromptCacheState for THIS picture only. The picture's tokens are placeholders, so a cache
        made for another picture of the same size would be reused silently: start a new one per frame."""
        from mlx_vlm import generate

        if long_side and max(image.size) > long_side:
            scale = long_side / max(image.size)
            image = image.resize((round(image.width * scale), round(image.height * scale)), Image.Resampling.LANCZOS)
        t = time.time()
        extra = {"prompt_cache_state": cache} if cache is not None else {}
        out = generate(self.model, self.processor, self._prompt(target), image=[image], max_tokens=24, temperature=0.0, verbose=False, **extra)
        ms = int((time.time() - t) * 1000)
        text = out.text if hasattr(out, "text") else str(out)
        p = parse(self.style, text)
        return Point(p[0], p[1], text, ms) if p else Point(-1, -1, text, ms)


def hit(point: Point, box: list[float], width: float, height: float, slack: float = 0) -> bool:
    x, y = point.x * width, point.y * height
    bx, by, bw, bh = box
    return bx - slack <= x <= bx + bw + slack and by - slack <= y <= by + bh + slack


def targets(elements: list[dict]) -> list[dict]:
    """Controls worth asking for: named, not duplicated, not page-sized."""
    names: dict[str, int] = {}
    for e in elements:
        names[e["name"].lower()] = names.get(e["name"].lower(), 0) + 1
    out = []
    for e in elements:
        n = e["name"]
        if not n or "unlabelled" in n or n.lower().startswith("this button") or names[n.lower()] > 1:
            continue
        if e["box"][2] * e["box"][3] > 200_000:  # half a screen: anything would hit it
            continue
        out.append(e)
    return out


def describe(e: dict) -> str:
    role = {"dockitem": "in the Dock", "menuextra": "icon in the menu bar", "menubaritem": "menu in the menu bar"}.get(e["role"], e["role"])
    return f"{e['name']} ({role})"


if __name__ == "__main__":
    print(json.dumps(list(MODELS)))
