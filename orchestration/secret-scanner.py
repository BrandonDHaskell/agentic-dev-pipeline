"""Outbound secret scanner. Blocks credential-shaped material leaving the 
network. A 403 here surfaces to `run-task.sh`, which exits 43, which HALTS the
night."""
import json, re
from typing import Any, Literal
from fastapi import HTTPException
from litellm.integrations.custom_logger import CustomLogger

PATTERNS = [
    ("openssh_private_key", re.compile(r"BEGIN\s+(OPENSSH|RSA|EC|DSA|PGP)\s+PRIVATE KEY")),
    ("aws_access_key", re.compile(r"\bAKIA[0-9A-Z]{16}\b")),
    ("anthropic_key", re.compile(r"\bsk-ant-[A-Za-z0-9_\-]{20,}")),
    ("openai_key", re.compile(r"\bsk-(?:proj-)?[A-Za-z0-9]{40,}")),
    ("github_pat", re.compile(r"\bgh[pousr]_[A-Za-z0-9]{36,}")),
    ("google_api_key", re.compile(r"\bAIza[0-9A-Za-z_\-]{35}\b")),
    ("private_key_file", re.compile(r"\bid_(rsa|ed25519|ecdsa)\b\s*[:=]")),
    ("litellm_master", re.compile(r"\bsk-master-")),
]

class SecretScanner(CustomLogger):
    async def async_pre_call_hook(self, user_api_key_dict: Any, cache: Any, data: dict,
                                  call_type: Literal["completion","text_completion","embeddings",
                                  "image_generation","moderation","audio_transcription"]):
        try:
            blob = json.dumps(data.get("messages", []), default=str)
        except Exception:
            return data
        for name, rx in PATTERNS:
            if rx.search(blob):
                raise HTTPException(status_code=403, detail=f"secret_scanner: {name}")
        return data

scanner = SecretScanner()