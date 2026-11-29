"""Exercise the private speech adapter without contacting Microsoft."""
import importlib.util
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from aiohttp.test_utils import TestClient, TestServer

ROOT = Path(__file__).resolve().parents[1]
SERVER = ROOT / 'apps/home-services/ha-tts/server.py'


class SpeechAdapterTest(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.token_path = Path(temporary.name) / 'TTS_API_KEY'
        self.token_path.write_text('test-upstream-key')
        environment = patch.dict(os.environ, {'TTS_API_KEY_FILE': str(self.token_path)})
        environment.start()
        self.addCleanup(environment.stop)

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

        with patch.object(module.edge_tts, 'Communicate', Speech):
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

        with patch.object(module.edge_tts, 'Communicate', BrokenSpeech):
            async with TestClient(TestServer(module.create_app())) as client:
                response = await client.post('/v1/audio/speech', json={'input': 'Teste.'}, headers={'Authorization': 'Bearer test-upstream-key'})
                self.assertEqual(response.status, 502)
                self.assertNotIn('private-upstream-details', await response.text())

    async def test_requested_speed_scales_from_default_cadence(self):
        spec = importlib.util.spec_from_file_location('ha_tts_adapter', SERVER)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        rates = []

        class Speech:
            def __init__(self, text, **kwargs):
                rates.append(kwargs['rate'])

            async def stream(self):
                yield {'type': 'audio', 'data': b'ID3test-mp3'}

        with patch.object(module.edge_tts, 'Communicate', Speech):
            async with TestClient(TestServer(module.create_app())) as client:
                for speed in (1.0, 1.1):
                    response = await client.post('/v1/audio/speech', json={'input': 'Teste.', 'speed': speed}, headers={'Authorization': 'Bearer test-upstream-key'})
                    self.assertEqual(response.status, 200)
                self.assertEqual(rates, ['+25%', '+38%'])

    async def test_rotated_secret_rejects_retired_key_without_restart(self):
        spec = importlib.util.spec_from_file_location('ha_tts_adapter', SERVER)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)

        class Speech:
            def __init__(self, *args, **kwargs):
                pass

            async def stream(self):
                yield {'type': 'audio', 'data': b'ID3test-mp3'}

        with patch.object(module.edge_tts, 'Communicate', Speech):
            async with TestClient(TestServer(module.create_app())) as client:
                self.token_path.write_text('replacement-backend-key')
                for token, expected in [('test-upstream-key', 401), ('replacement-backend-key', 200)]:
                    response = await client.post('/v1/audio/speech', json={'input': 'Teste.'}, headers={'Authorization': 'Bearer ' + token})
                    self.assertEqual(response.status, expected)


if __name__ == '__main__':
    unittest.main()
