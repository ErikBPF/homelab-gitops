"""Exercise the private speech adapter without contacting Microsoft."""
import importlib.util
import json
import os
from pathlib import Path
import unittest
from unittest.mock import patch

from aiohttp.test_utils import TestClient, TestServer

ROOT = Path(__file__).resolve().parents[1]
SERVER = ROOT / 'apps/home-services/ha-tts/server.py'


class SpeechAdapterTest(unittest.IsolatedAsyncioTestCase):
    async def test_authenticated_mp3_and_input_boundaries(self):
        self.assertTrue(SERVER.is_file(), 'The configured HA Thalita backend is missing')
        spec = importlib.util.spec_from_file_location('ha_tts_adapter', SERVER)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        seen = []

        class Speech:
            def __init__(self, text, **kwargs):
                seen.append((text, kwargs))

            async def stream(self):
                yield {'type': 'audio', 'data': b'ID3test-mp3'}

        with patch.dict(os.environ, {'TTS_API_KEY': 'test-upstream-key'}), patch.object(module.edge_tts, 'Communicate', Speech):
            async with TestClient(TestServer(module.create_app())) as client:
                payload = {'model': 'tts-1', 'input': 'Teste de voz.', 'voice': 'pt-BR-ThalitaMultilingualNeural', 'response_format': 'mp3', 'speed': 1.0}
                response = await client.post('/v1/audio/speech', json=payload)
                self.assertEqual(response.status, 401)
                self.assertFalse(seen)
                headers = {'Authorization': 'Bearer test-upstream-key'}
                response = await client.post('/v1/audio/speech', json=payload, headers=headers)
                self.assertEqual(response.status, 200)
                self.assertEqual(response.content_type, 'audio/mpeg')
                self.assertEqual(await response.read(), b'ID3test-mp3')
                self.assertEqual(seen, [('Teste de voz.', {'voice': payload['voice'], 'rate': '+25%'})])
                for change in [{'input': ''}, {'input': 'x' * 4097}, {'response_format': 'wav'}, {'speed': 0}, {'speed': 10 ** 400}, {'voice': 'other'}, {'model': 'other'}]:
                    with self.subTest(change=next(iter(change))):
                        response = await client.post('/v1/audio/speech', json={**payload, **change}, headers=headers)
                        self.assertEqual(response.status, 400)
                self.assertEqual(len(seen), 1)

    async def test_upstream_failure_does_not_echo_private_details(self):
        self.assertTrue(SERVER.is_file(), 'The configured HA Thalita backend is missing')
        spec = importlib.util.spec_from_file_location('ha_tts_adapter', SERVER)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)

        class BrokenSpeech:
            def __init__(self, *args, **kwargs):
                pass

            async def stream(self):
                raise RuntimeError('private-upstream-details')
                yield

        with patch.dict(os.environ, {'TTS_API_KEY': 'test-upstream-key'}), patch.object(module.edge_tts, 'Communicate', BrokenSpeech):
            async with TestClient(TestServer(module.create_app())) as client:
                response = await client.post('/v1/audio/speech', json={'input': 'Teste.'}, headers={'Authorization': 'Bearer test-upstream-key'})
                self.assertEqual(response.status, 502)
                self.assertNotIn('private-upstream-details', await response.text())


if __name__ == '__main__':
    unittest.main()
