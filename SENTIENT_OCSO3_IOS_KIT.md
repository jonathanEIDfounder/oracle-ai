# Sentient OCSO 3.0 iOS kit

This Oracle/Kimi copy contains the rebuilt, non-provisioning OCSO 3.0 and Apple
OTA artifacts.

## Integration boundary

Kimi remains a generation/advice provider. It does not receive repository,
GitHub, provider, financial, device, or signing credentials. Generated content
passes the existing Sentient intake filter before it is returned.

The Sentient M2M hub is owner-gated. Peer registration requires
`SENTIENT_HUB_REGISTRATION_SECRET`; without it, registration, M2M broadcast, and
stream-side effects remain unavailable. The Kimi/Sentient response directive
is advisory and non-executing.

## Files

- `deploy/ios/prepare_ota.sh`
- `deploy/ios/README.md`
- `deploy/multicloud/preflight.py`
- `deploy/ocso3-multicloud.schema.json`
- `governance/OCSO_3.0.md`

The scripts verify or preflight existing artifacts only. They do not sign,
upload, provision, or execute live deployment actions.
