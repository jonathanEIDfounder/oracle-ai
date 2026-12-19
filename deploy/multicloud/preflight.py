#!/usr/bin/env python3
"""Validate an OCSO 3.0 manifest and print a plan without contacting clouds."""
from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path
from typing import Any
from urllib.parse import urlsplit

CLOUDS = ("aws", "gcp", "azure", "oci")
ARTIFACT_ID = re.compile(r"^[a-z][a-z0-9-]{0,62}$")
IMAGE_DIGEST = re.compile(r"^.+@sha256:[a-f0-9]{64}$")
COMMIT = re.compile(r"^(?:[a-f0-9]{40}|[a-f0-9]{64})$")
GCP_PROJECT = re.compile(r"^[a-z][a-z0-9-]{4,28}[a-z0-9]$")
AZURE_SUBSCRIPTION = re.compile(
    r"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-"
    r"[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"
)


def _require(condition: bool, message: str) -> None:
    if not condition:
        raise ValueError(message)


def _positive_number(value: Any) -> bool:
    return isinstance(value, (int, float)) and not isinstance(value, bool) and value > 0


def _validate_artifact(artifact: Any, *, addon: bool) -> None:
    _require(isinstance(artifact, dict), "artifact entries must be objects")
    for key in ("id", "image", "signature_ref", "signer_subject", "approval_ref"):
        _require(isinstance(artifact.get(key), str) and artifact[key].strip(), f"artifact {key} is required")
    _require(bool(ARTIFACT_ID.fullmatch(artifact["id"])), "artifact id format is invalid")
    _require(bool(IMAGE_DIGEST.fullmatch(artifact["image"])), "artifact image must be pinned by SHA-256 digest")
    _require(artifact["signer_subject"] == "Sentient", "artifact signer subject must be Sentient")
    if addon:
        _require(artifact.get("scope") == "sentient:jobs:manage", "add-on requires owner job-management scope")
        _require(artifact.get("network_access") == "deny_by_default", "add-on network access must default to deny")
        _require(artifact.get("read_only_filesystem") is True, "add-on filesystem must be read-only")
        _require(
            type(artifact.get("cpu_millicores")) is int and 100 <= artifact["cpu_millicores"] <= 2000,
            "add-on CPU limit must be between 100 and 2000 millicores",
        )
        _require(
            type(artifact.get("memory_mib")) is int and 128 <= artifact["memory_mib"] <= 2048,
            "add-on memory limit must be between 128 and 2048 MiB",
        )
        _require(
            type(artifact.get("timeout_seconds")) is int and 1 <= artifact["timeout_seconds"] <= 3600,
            "add-on timeout must be between 1 and 3600 seconds",
        )


def validate_manifest(manifest: Any) -> list[tuple[str, str, str, int]]:
    _require(isinstance(manifest, dict), "manifest root must be an object")
    _require(manifest.get("schema_version") == "sentient.ocso/v3", "unsupported OCSO schema version")
    _require(
        manifest.get("identity") == {
            "subject": "Sentient",
            "authentication": "verified-jwt-sub",
        },
        "manifest identity must be the verified Sentient subject",
    )
    _require(manifest.get("rollout_order") == list(CLOUDS), "rollout order must be AWS, GCP, Azure, then OCI")

    release = manifest.get("release")
    _require(isinstance(release, dict), "release section is required")
    _require(isinstance(release.get("commit_sha"), str) and COMMIT.fullmatch(release["commit_sha"]), "release commit SHA is invalid")
    _require(isinstance(release.get("image"), str) and IMAGE_DIGEST.fullmatch(release["image"]), "release image must be pinned by SHA-256 digest")

    budget = manifest.get("budget")
    _require(isinstance(budget, dict) and _positive_number(budget.get("total_monthly_usd")), "total monthly budget must be positive")

    clouds = manifest.get("clouds")
    _require(isinstance(clouds, dict) and set(clouds) == set(CLOUDS), "all four cloud targets are required")
    id_fields = {
        "aws": ("account_id", re.compile(r"^[0-9]{12}$")),
        "gcp": ("project_id", GCP_PROJECT),
        "azure": ("subscription_id", AZURE_SUBSCRIPTION),
        "oci": ("tenancy_ocid", re.compile(r"^ocid1\.tenancy\..+$")),
    }

    plan: list[tuple[str, str, str, int]] = []
    allocated_budget = 0.0
    for cloud in CLOUDS:
        target = clouds[cloud]
        _require(isinstance(target, dict), f"{cloud} target must be an object")
        id_field, id_pattern = id_fields[cloud]
        _require(
            isinstance(target.get(id_field), str) and id_pattern.fullmatch(target[id_field]),
            f"{cloud} {id_field} is invalid",
        )
        for field in ("region", "machine_type", "provider_identity_ref"):
            _require(isinstance(target.get(field), str) and target[field].strip(), f"{cloud} {field} is required")
        replicas = target.get("replicas")
        _require(type(replicas) is int and 2 <= replicas <= 4, f"{cloud} replicas must be between 2 and 4")
        _require(target.get("private_network") is True, f"{cloud} must use a private network")
        _require(target.get("public_ssh") is False, f"{cloud} public SSH must be disabled")
        _require(_positive_number(target.get("monthly_budget_usd")), f"{cloud} monthly budget must be positive")
        allocated_budget += target["monthly_budget_usd"]
        plan.append((cloud, target["region"], target["machine_type"], replicas))

    _require(
        allocated_budget <= budget["total_monthly_usd"],
        "per-cloud budgets exceed the total monthly budget",
    )

    for key in ("config_mappers", "addons"):
        entries = manifest.get(key)
        _require(isinstance(entries, list), f"{key} must be a list")
        for entry in entries:
            _validate_artifact(entry, addon=key == "addons")

    approval = manifest.get("approval")
    _require(isinstance(approval, dict), "approval section is required")
    for key in ("owner_approval_ref", "ci_run_url", "independent_receipt_ref"):
        _require(isinstance(approval.get(key), str) and approval[key].strip(), f"approval {key} is required")
    ci_url = urlsplit(approval["ci_run_url"])
    _require(ci_url.scheme == "https" and bool(ci_url.hostname), "CI run URL must use HTTPS")

    return plan


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    args = parser.parse_args()
    try:
        manifest = json.loads(args.manifest.read_text(encoding="utf-8"))
        plan = validate_manifest(manifest)
    except (OSError, json.JSONDecodeError, ValueError) as exc:
        print(f"preflight denied: {exc}", file=sys.stderr)
        return 2

    print("OCSO 3.0 preflight passed. This is a plan only; no cloud APIs were called.")
    for index, (cloud, region, machine_type, replicas) in enumerate(plan, start=1):
        print(f"{index}. {cloud}: {region}, {machine_type}, {replicas} private VMs")
    print("Before any apply, independently verify artifact signatures and approvals.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
