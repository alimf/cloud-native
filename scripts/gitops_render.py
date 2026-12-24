#!/usr/bin/env python3
"""Validate the GitOps tree the way ArgoCD will see it, then render it.

For every Application under gitops/apps/:
  * its AppProject exists, allows its source repos and destination namespace
    (ArgoCD would otherwise refuse to sync it);
  * every `$values/...` file it references exists in this repo;
  * Helm sources are rendered with `helm template` (chart pinned, real values)
    into <out>/<app>.yaml for kubeconform.

    python3 scripts/gitops_render.py <out-dir> [--kube-version 1.37.4] [--no-render]
"""
import argparse
import fnmatch
import pathlib
import re
import subprocess
import sys

import yaml

ROOT = pathlib.Path(__file__).resolve().parent.parent
APPS_DIR = ROOT / "gitops" / "apps"
THIS_REPO = "https://github.com/alimf/cloud-native.git"


def load_docs():
    for path in sorted(APPS_DIR.rglob("*.yaml")):
        for doc in yaml.safe_load_all(path.read_text()):
            if doc:
                yield path, doc


def allowed(patterns, value):
    return any(fnmatch.fnmatch(value, p) for p in patterns)


def check_external_secrets(errors):
    """ExternalSecrets must reference an existing ClusterSecretStore that admits their namespace."""
    manifests = ROOT / "gitops" / "manifests"
    docs = []
    for path in sorted(manifests.rglob("*.yaml")):
        docs += [(path, d) for d in yaml.safe_load_all(path.read_text()) if d]
    stores = {d["metadata"]["name"]: d["spec"] for _, d in docs if d.get("kind") == "ClusterSecretStore"}
    for path, es in docs:
        if es.get("kind") != "ExternalSecret":
            continue
        rel = path.relative_to(ROOT)
        ns = es["metadata"].get("namespace")
        ref = es["spec"]["secretStoreRef"]
        if ref.get("kind") != "ClusterSecretStore":
            continue  # namespaced SecretStores are validated by the cluster
        store = stores.get(ref["name"])
        if store is None:
            errors.append(f"{rel}: ClusterSecretStore '{ref['name']}' not defined under gitops/manifests")
            continue
        conditions = store.get("conditions")
        if conditions and not any(ns in c.get("namespaces", []) for c in conditions):
            errors.append(f"{rel}: store '{ref['name']}' conditions do not admit namespace '{ns}'")


def check_argocd_pin(apps, errors):
    """Bootstrap (Terraform) and self-management (GitOps) must install the same chart."""
    tf_vars = ROOT / "k8s-infra/terraform/modules/kubernetes/aws/variables.tf"
    m = re.search(r'variable "argocd_chart_version" \{.*?default\s*=\s*"([^"]+)"', tf_vars.read_text(), re.S)
    if not m:
        errors.append(f"{tf_vars.relative_to(ROOT)}: argocd_chart_version default not found")
        return
    for path, app in apps:
        for src in app["spec"].get("sources", []):
            if src.get("chart") == "argo-cd" and str(src["targetRevision"]) != m.group(1):
                errors.append(
                    f"{path.relative_to(ROOT)}: argo-cd {src['targetRevision']} != Terraform "
                    f"argocd_chart_version {m.group(1)} (bootstrap and self-management would diverge)"
                )


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("out")
    ap.add_argument("--kube-version", default="1.37.4")
    ap.add_argument("--no-render", action="store_true")
    args = ap.parse_args()
    out = pathlib.Path(args.out)
    out.mkdir(parents=True, exist_ok=True)

    docs = list(load_docs())
    projects = {d["metadata"]["name"]: d["spec"] for _, d in docs if d.get("kind") == "AppProject"}
    apps = [(p, d) for p, d in docs if d.get("kind") == "Application"]
    errors = []
    check_argocd_pin(apps, errors)

    for path, app in apps:
        errors_before = len(errors)
        name = app["metadata"]["name"]
        spec = app["spec"]
        rel = path.relative_to(ROOT)
        sources = spec.get("sources") or [spec["source"]]
        dest_ns = spec["destination"].get("namespace", "")

        if app["metadata"].get("namespace") != "argocd":
            errors.append(f"{rel}: Application must live in the argocd namespace")

        project = projects.get(spec["project"])
        if project is None:
            errors.append(f"{rel}: unknown AppProject '{spec['project']}'")
        else:
            for src in sources:
                if not allowed(project.get("sourceRepos", []), src["repoURL"]):
                    errors.append(f"{rel}: repo {src['repoURL']} not allowed by project {spec['project']}")
            if not any(allowed([d.get("namespace", "*")], dest_ns) for d in project.get("destinations", [])):
                errors.append(f"{rel}: namespace '{dest_ns}' not allowed by project {spec['project']}")

        refs = {s["ref"]: s for s in sources if "ref" in s}
        for ref, src in refs.items():
            if src["repoURL"] != THIS_REPO:
                errors.append(f"{rel}: ref '{ref}' points outside this repo; cannot validate values")

        # Plain-manifest (directory) sources from this repo must exist.
        for src in sources:
            if "path" in src and src["repoURL"] == THIS_REPO:
                d = ROOT / src["path"]
                if not d.is_dir() or not any(d.rglob("*.yaml")):
                    errors.append(f"{rel}: path {src['path']} missing or has no manifests")

        for src in sources:
            if "chart" not in src:
                continue
            value_files = []
            for vf in src.get("helm", {}).get("valueFiles", []):
                if vf.startswith("$"):
                    ref, _, sub = vf[1:].partition("/")
                    if ref not in refs:
                        errors.append(f"{rel}: valueFile {vf} uses unknown ref '{ref}'")
                        continue
                    local = ROOT / sub
                else:
                    errors.append(f"{rel}: relative valueFiles are not supported for remote charts ({vf})")
                    continue
                if not local.exists():
                    errors.append(f"{rel}: values file {sub} does not exist")
                value_files.append(local)

            if args.no_render or len(errors) > errors_before:
                continue  # this app is already invalid; keep checking the others
            release = src.get("helm", {}).get("releaseName", name)
            cmd = [
                "helm", "template", release, src["chart"],
                "--repo", src["repoURL"],
                "--version", str(src["targetRevision"]),
                "--namespace", dest_ns,
                "--kube-version", args.kube_version,
                "--include-crds",
            ]
            for vf in value_files:
                cmd += ["--values", str(vf)]
            print(f"render {name}: {src['chart']}@{src['targetRevision']}", flush=True)
            res = subprocess.run(cmd, capture_output=True, text=True)
            if res.returncode != 0:
                errors.append(f"{rel}: helm template failed:\n{res.stderr.strip()}")
                continue
            (out / f"{name}.yaml").write_text(res.stdout)

    check_external_secrets(errors)

    print(f"checked {len(apps)} Applications, {len(projects)} AppProjects")
    for e in errors:
        print(f"ERROR: {e}", file=sys.stderr)
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
