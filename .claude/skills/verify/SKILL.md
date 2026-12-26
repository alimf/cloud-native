---
name: verify
description: Run this repository's pre-commit checks (Terraform, node bootstrap scripts, GitOps, workflows, docs). Use before every commit or PR, or when asked to verify, lint or test a change.
---

# Verify

The commands are in the "Verify" section of `CLAUDE.md`. This skill covers which to run and how to run them cleanly.

## Pick the checks

| Changed | Run |
|---|---|
| `terraform/**` | All Terraform checks |
| `terraform/modules/kubernetes/aws/templates/**` | All Terraform checks, including shellcheck on the rendered scripts |
| `terraform/modules/kubernetes/aws/variables.tf` | Also `gitops_render.py` (ArgoCD version parity; `gitops-ci` does not run for this path) |
| `gitops/**`, `scripts/gitops_render.py` | All GitOps checks |
| `scripts/*.sh` | shellcheck |
| `.github/**` | yamllint and actionlint |
| `*.md` | Check that relative links and anchors resolve |

If paths moved, run everything.

## Run them

1. **Tools:** use the versions pinned in `.github/workflows/`. Download missing ones into a scratch directory and verify their checksums. `gitops_render.py` needs PyYAML, so use a virtual environment there.
2. **Terraform:** run `init`, `validate` and `test` on a scratch copy of the working tree, so no `.terraform/` directories are left in the repository. Always use `init -backend=false`.
3. **tflint:** `--init` can hit GitHub's anonymous API rate limit. If it does, download the AWS ruleset release with `gh`, verify its checksum, and unpack it under `$TFLINT_PLUGIN_DIR/github.com/terraform-linters/tflint-ruleset-aws/<version>/`.
4. **Speed:** run independent checks in parallel, but no more than three Terraform processes at once.

## Report

List each check as passed, failed or skipped, with the output of any failure. Never report a skipped check as passed. These checks do not contact AWS, so say that the change is untested on live infrastructure.
