"""Shua's voice: Kokoro-82M on this Mac (MLX), nothing leaves the machine.

Protocol, one JSON object per line. In:  {"id", "text", "speaker", "speed"}  (speaker like "am_michael").
Out: {"type": "ready"} once warm, then per request {"id", "type": "audio", "data": <base64 WAV>} for each sentence and
{"id", "type": "done"}, or {"id", "type": "error"}. stdout carries only the protocol; everything else goes to stderr.
"""
import base64
import contextlib
import io
import json
import re
import sys
from pathlib import Path

SENTENCES = r"(?<=[.!?])\s+|\n+"


def main(models: Path) -> None:
    out = sys.stdout

    def send(value):
        out.write(json.dumps(value) + "\n")
        out.flush()

    kokoro = models / "kokoro"
    with contextlib.redirect_stdout(sys.stderr):
        import numpy as np
        import soundfile as sf
        from mlx_audio.tts.utils import load_model

        model = load_model(str(kokoro))

        def voice(speaker: str) -> str:
            if not re.fullmatch(r"[ab][fm]_[a-z]+", speaker or ""):
                speaker = "am_michael"
            return str(kokoro / "voices" / f"{speaker}.safetensors")

        # The first sentence builds the phoneme pipeline (seconds): do it now, into nothing.
        for _ in model.generate("Ready.", voice=voice("am_michael"), speed=1, lang_code="a", split_pattern=SENTENCES):
            pass
    send({"type": "ready"})

    for line in sys.stdin:
        request_id = None
        try:
            raw = json.loads(line)
            request_id = str(raw.get("id", ""))[:40]
            text = str(raw.get("text", "")).strip()[:800]
            if not text:
                send({"id": request_id, "type": "done"})
                continue
            speaker = str(raw.get("speaker", "am_michael"))
            speed = min(1.3, max(0.8, float(raw.get("speed", 1.05))))
            with contextlib.redirect_stdout(sys.stderr):
                for result in model.generate(text, voice=voice(speaker), speed=speed, lang_code="b" if speaker.startswith("b") else "a", split_pattern=SENTENCES):
                    audio = np.asarray(result.audio).reshape(-1)
                    wav = io.BytesIO()
                    sf.write(wav, audio, getattr(result, "sample_rate", 24000), format="WAV", subtype="PCM_16")
                    send({"id": request_id, "type": "audio", "data": base64.b64encode(wav.getvalue()).decode("ascii")})
            send({"id": request_id, "type": "done"})
        except Exception as error:  # noqa: BLE001 - report and keep serving
            print(f"speech error: {type(error).__name__}", file=sys.stderr)
            send({"id": request_id, "type": "error"})


if __name__ == "__main__":
    main(Path(sys.argv[1]))
