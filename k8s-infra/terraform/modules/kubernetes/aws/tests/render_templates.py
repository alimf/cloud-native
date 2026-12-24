#!/usr/bin/env python3
"""Render the node bootstrap templates with sample values for static analysis.

Mimics Terraform templatefile(): ${var} is substituted, $${...} becomes a
literal ${...}. Fails if a template references a variable not passed by
nodes.tf, or uses %{ } directives (unsupported here). Also extracts the
quoted <<'SCRIPT' heredocs so shellcheck can lint the embedded scripts.

    python3 render_templates.py <out-dir> && shellcheck -S warning <out-dir>/*.sh
"""
import pathlib
import re
import sys

HERE = pathlib.Path(__file__).resolve().parent
TEMPLATES = HERE.parent / "templates"

SAMPLE = {
    "cluster_name": "prod-k8s",
    "kubernetes_version": "1.37.4",
    "calico_version": "3.33.1",
    "api_server_endpoint": "internal-prod-k8s-api-0000.elb.us-east-1.amazonaws.com",
    "pod_cidr": "192.168.0.0/16",
    "service_cidr": "10.96.0.0/12",
    "aws_region": "us-east-1",
    "ssm_join_command_path": "/k8s/prod-k8s/worker-join-command",
    "ssm_encryption_key_path": "/k8s/prod-k8s/secrets-encryption-key",
    "etcd_backup_bucket": "prod-k8s-etcd-backup-000000000000-us-east-1",
    "etcd_version": "3.6.18",
    "backup_kms_key_arn": "",
    "gitops_repo_url": "https://github.com/alimf/cloud-native.git",
    "gitops_revision": "main",
    "argocd_chart_version": "10.20.14",
    "helm_version": "4.3.3",
    "helm_sha256": "6cdf79e68da335e67f615c89c9ff090ff4733dbfef5ee8fd5f93ffbdd7460656",
}


def render(text: str, name: str) -> str:
    if "%{" in text:
        sys.exit(f"{name}: template directives are not supported by this renderer")
    text = text.replace("$${", "\0")
    missing = set(re.findall(r"\$\{([a-z0-9_]+)\}", text)) - SAMPLE.keys()
    if missing:
        sys.exit(f"{name}: unknown template variables {sorted(missing)}")
    text = re.sub(r"\$\{([a-z0-9_]+)\}", lambda m: SAMPLE[m.group(1)], text)
    return text.replace("\0", "${")


def main() -> None:
    out = pathlib.Path(sys.argv[1])
    out.mkdir(parents=True, exist_ok=True)
    for tpl in sorted(TEMPLATES.glob("*.sh.tftpl")):
        rendered = render(tpl.read_text(), tpl.name)
        stem = tpl.name.removesuffix(".tftpl").removesuffix(".sh")
        (out / f"{stem}.sh").write_text(rendered)
        for i, body in enumerate(re.findall(r"<<'SCRIPT'\n(.*?)\nSCRIPT\n", rendered, re.S)):
            (out / f"{stem}-embedded-{i}.sh").write_text("#!/bin/bash\n" + body + "\n")
        print(f"rendered {tpl.name}")


if __name__ == "__main__":
    main()
