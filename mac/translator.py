"""Optional OpenAI-compatible HTTP translator for live speech captions (stdlib only)."""
import json
from urllib.error import URLError
from urllib.request import Request, urlopen


class LiveTranslator:
    """Translate short speech captions into concise Simplified Chinese without blocking ASR."""

    def __init__(self, base_url, model, api_key="", timeout=2.5):
        base = (base_url or "").strip().rstrip("/")
        if not base:
            raise ValueError("翻译接口地址不能为空")
        if not (model or "").strip():
            raise ValueError("翻译模型名称不能为空")
        if base.endswith("/chat/completions"):
            self.endpoint = base
        else:
            self.endpoint = base + "/chat/completions"
        self.model = model.strip()
        self.api_key = (api_key or "").strip()
        self.timeout = float(timeout)

    def translate(self, text):
        cleaned = (text or "").strip()
        if not cleaned:
            return ""
        payload = {
            "model": self.model,
            "temperature": 0.1,
            "max_tokens": 180,
            "messages": [
                {
                    "role": "system",
                    "content": "You translate game dialogue and radio speech into concise, natural Simplified Chinese subtitles. Output only the Chinese translation with no notes.",
                },
                {"role": "user", "content": cleaned},
            ],
        }
        headers = {"Content-Type": "application/json"}
        if self.api_key:
            headers["Authorization"] = f"Bearer {self.api_key}"
        req = Request(self.endpoint, data=json.dumps(payload).encode("utf-8"), headers=headers, method="POST")
        try:
            with urlopen(req, timeout=self.timeout) as resp:
                data = json.loads(resp.read().decode("utf-8", errors="replace"))
            choices = data.get("choices") or []
            if not choices:
                return ""
            message = choices[0].get("message") or {}
            content = message.get("content") or ""
            return content.strip()
        except (OSError, URLError, ValueError, KeyError, TypeError, TimeoutError):
            return ""
