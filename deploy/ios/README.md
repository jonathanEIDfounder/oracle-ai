# Apple-signed iOS OTA preparation

`prepare_ota.sh` is a macOS-only host-side helper. It verifies an already
Apple-signed, ad-hoc IPA before producing a new manifest. It does not sign,
upload, install, or launch the app.

The IPA must be signed with an Apple development/distribution certificate and
an unexpired provisioning profile containing the target device UDID. The
profile's Team ID, app bundle identifier, and code signature must match the
provided values. Obtain the IPA and profile through Apple's approved developer
workflow; never put signing private keys or profiles into this repository.

Example:

```sh
OTA_BASE_URL=https://apps.example.invalid/sentient \
TARGET_UDID='<registered-device-udid>' \
APPLE_TEAM_ID='<10-character-team-id>' \
./deploy/ios/prepare_ota.sh \
  ./SovereignGateApp.ipa \
  ./manifest-template.plist \
  ./icon.png \
  ./manifest.generated.plist
```

The output is written to a new file and refuses to overwrite an existing
manifest. The source template is never edited. The generated `itms-services`
link uses the unescaped `&` separators required in a shell/browser URL; the
plist serializer handles XML escaping. The helper does not print the device
UDID or any payment/banking metadata.

This helper is separate from the OCSO multi-cloud VM rollout contract. It does
not provision cloud hosts; that still requires provider-specific deployment
adapters and account authorization.

## Multi-cloud VM preflight

`python3 deploy/multicloud/preflight.py <manifest.json>` checks the OCSO
manifest's owner, rollout order, private-network settings, replica bounds,
budgets, immutable images, and approval references. It prints an ordered plan
only; it does not verify signatures cryptographically, contact a cloud API, or
provision VMs.
