"""Authenticated OpenAI speech endpoint for HA's existing Thalita voice."""
import asyncio
import hmac
import json
import os
from pathlib import Path

from aiohttp import web
import edge_tts

VOICE = "pt-BR-ThalitaMultilingualNeural"


def create_app():
    token_path = Path(os.environ["TTS_API_KEY_FILE"])
    if not token_path.read_bytes().strip():
        raise ValueError("A backend credential is required")
    slots = asyncio.Semaphore(2)

    async def speech(request):
        try:
            token = token_path.read_bytes().strip()
        except OSError:
            raise web.HTTPServiceUnavailable(text="Speech authentication unavailable") from None
        if not token:
            raise web.HTTPServiceUnavailable(text="Speech authentication unavailable")
        if not hmac.compare_digest(request.headers.get("Authorization", "").encode(), b"Bearer " + token):
            raise web.HTTPUnauthorized()
        try:
            body = await request.json()
        except (json.JSONDecodeError, UnicodeDecodeError):
            raise web.HTTPBadRequest(text="Invalid JSON") from None
        if not isinstance(body, dict):
            raise web.HTTPBadRequest(text="Expected an object")
        text = body.get("input")
        speed = body.get("speed", 1.0)
        if (
            not isinstance(text, str) or not text.strip() or len(text) > 4096
            or body.get("model", "tts-1") not in ("tts-1", "tts-pt-br")
            or body.get("voice", VOICE) != VOICE
            or body.get("response_format", "mp3") != "mp3"
            or isinstance(speed, bool) or not isinstance(speed, (int, float))
            or not 0.25 <= speed <= 4
        ):
            raise web.HTTPBadRequest(text="Unsupported speech parameters")
        # Preserve the previous Thalita cadence at HA's default speed.
        rate = f"{round((1.25 * speed - 1) * 100):+d}%"
        audio = bytearray()
        try:
            async with asyncio.timeout(30), slots:
                async for chunk in edge_tts.Communicate(text, voice=VOICE, rate=rate).stream():
                    if chunk["type"] == "audio":
                        audio.extend(chunk["data"])
                        if len(audio) > 2_000_000:
                            raise ValueError("Speech response too large")
                if not audio:
                    raise ValueError("Empty speech response")
        except Exception:
            raise web.HTTPBadGateway(text="Speech synthesis unavailable") from None
        return web.Response(body=bytes(audio), content_type="audio/mpeg")

    async def health(request):
        return web.json_response({"status": "ok"})

    app = web.Application(client_max_size=32768)
    app.router.add_post("/v1/audio/speech", speech)
    app.router.add_get("/health", health)
    return app


if __name__ == "__main__":
    web.run_app(create_app(), host="0.0.0.0", port=8080, access_log=None)
