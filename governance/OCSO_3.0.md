# OCSO 3.0

**Status:** project-specific draft. This document is not an external standard,
certification, trust anchor, or proof of commissioning. It must not be used to
claim that any cloud account or service is authorized, verified, or deployed.

## Purpose and authority

OCSO 3.0 defines a fail-closed operating profile for the proposed SENTIENT
multi-cloud compute cells. The SENTIENT Neural Network and config mappers may
propose validated configuration; they do not receive provider credentials or
authority to approve, provision, or promote their own output. A change to this
profile requires an independently authenticated owner action and review.

## Identity and authorization

- Protected API and job-management actions accept only tokens whose verified,
  case-sensitive `sub` claim equals `Sentient`.
- The identity provider must sign that subject. Display names, repository
  metadata, model output, and caller-supplied identity strings are not proof.
- Add-on submission additionally requires the `sentient:jobs:manage` scope.
- Missing, invalid, expired, or unverifiable identity or approval evidence
  denies the action. No fallback identity or shared account is allowed.

## Cloud cell isolation

- The target cells are AWS, GCP, Azure, and Oracle Cloud Infrastructure (OCI),
  rolled out in that order. Each cell has its own provider identity, network,
  VM group, secrets references, logs, and rollback path.
- Provider credentials must not be copied between cells or embedded in images,
  manifests, source, or logs. Use provider workload identity and short-lived
  credentials wherever supported.
- Each cell uses private networking, no public SSH, non-root containers, and
  explicit egress policy. Provider-specific ingress must terminate TLS at an
  independently managed gateway.
- Initial redundancy is at least two VM instances per cell. A cell must pass
  health and policy checks before the next provider rollout begins.
- AI output cannot change instance size, replica count, network exposure,
  identity policy, or budget limits without a new owner-approved manifest.
- Resource creation requires explicit regions, machine types, account
  references, per-cloud budget ceilings, and approval evidence. No defaults
  silently select a region or authorize spending.

## Config mappers and job add-ons

- Config mappers emit declarative data only. Their output must validate against
  `deploy/ocso3-multicloud.schema.json`; it is never evaluated as code.
- The optional Kimi bridge is an advisory-only model boundary. It receives only
  allowlisted, minimized metadata, and its responses are untrusted proposals for
  owner review; they cannot authorize or initiate financial actions, alter
  governance, approve providers, or change deployment policy.
- Kimi bridge credentials remain in the deployment secret store. Raw
  statements, account identifiers, credentials, transaction amounts, and
  payment instructions must not be sent to the model.
- A job add-on must be an immutable container image pinned by SHA-256 digest,
  with an independently verifiable signature, approval reference, and signer
  subject `Sentient`. Arbitrary scripts, shell fragments, mutable tags, and
  unsigned artifacts are denied.
- Add-ons run as isolated, non-root jobs with read-only filesystems, no host
  mounts, dropped Linux capabilities, explicit CPU/memory/runtime limits, and
  network access denied unless an owner-approved allowlist is present.
- Installation and activation are separate steps. New add-ons remain disabled
  until signature, digest, scope, policy, budget, and owner-approval checks pass.
- Add-ons cannot access financial credentials, initiate financial actions,
  modify governance, approve providers, or alter their own isolation settings.

## Release, rollout, and recovery

- A deployment must reference a tested commit and immutable container digest,
  green CI and container-build results, an owner approval reference, and an
  independently verifiable release receipt.
- Roll out one provider cell at a time in the declared order. Stop on any failed
  health, signature, authorization, budget, or policy check. Do not retry a
  denied step by weakening the policy.
- Rollback is limited to the last verified image and manifest for that cell.
  Cross-cloud failover and automatic scaling remain disabled until separately
  designed, budgeted, tested, and approved.
- Audit records contain decision IDs, artifact digests, provider cell, and
  outcome only; never tokens, private keys, raw financial data, or add-on
  contents.

## Commissioning boundary

This draft and its schema do not provision resources. The repository currently
has no G Host MCP transport, provider account bindings, verified release
receipt, or cloud-specific deployment adapter. Live apply must remain disabled
until those integrations and independent approvals exist.
