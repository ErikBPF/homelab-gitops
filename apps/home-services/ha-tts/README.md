# Home Assistant speech

This service restores the existing `pt-BR-ThalitaMultilingualNeural` voice for
Home Assistant. LiteLLM calls its authenticated `/v1/audio/speech` endpoint at
`https://ha-tts.k8s.pastelariadev.com/v1`; HA continues using `tts-pt-br` through
the gateway. The existing wildcard Kubernetes proxy provides TLS.

OpenBao's dedicated `home-services/ha-tts:TTS_API_KEY` credential is projected by
ESO. The pod reads the projected Secret on each request, so credential refresh
does not require a restart. It is independent of HA inference and actuation credentials. The owning
`homelab-iac` unit also supplies it to the gateway as a sensitive model override.
Neither the key nor request text is logged. `/health` checks process readiness,
not Microsoft's availability.

Only MP3, this voice, and bounded OpenAI speech requests are supported. Default
speed retains the previous Thalita cadence of +25%. The dependency lock is
frozen; a new pod needs HTTPS access to PyPI to populate its temporary environment.
Synthesis sends text to Microsoft's online service and is not confidential local
inference. Existing retired Kepler AI services and Orion activation are unchanged.

Run `uv run --project apps/home-services/ha-tts --frozen python -m unittest discover
-s tests -p test_ha_tts.py` from the repository root. These tests mock only the
speech provider; deployed gateway and HA Assist checks are separate.

Provision the IaC secret first, deploy this app and the ESO namespace grant, then
apply the gateway route and HA key grant. Refresh HA's existing TTS parent through
its supported configuration flow after the gateway returns valid MP3. Roll back
the HA pipeline selection before removing a speech route it still uses.

For a credential rotation, apply the IaC secret update, force an ESO refresh,
verify the replacement key succeeds and the retired key returns 401, then apply
the gateway credential update and verify gateway MP3. This coordinated maintenance
sequence can briefly interrupt speech between the backend and gateway updates.
