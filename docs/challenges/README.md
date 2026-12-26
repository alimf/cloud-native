# Engineering challenge log

Problems hit while building the platform, each with its symptom, root cause and fix. Entries describe the code at the time; later changes may have replaced a fix.

| # | Problem | Area | Root cause |
|---|---|---|---|
| [001](001-terraform-escaping.md) | Bootstrap scripts received no Terraform variables | Terraform | `${…}` and `$${…}` escaping reversed in templates |
| [002](002-double-base64-userdata.md) | `user_data` exceeded the 16 KB limit | AWS | Double base64 encoding, plus an oversized script |
| [003](003-kubeadm-v1beta4-schema.md) | `kubeadm init` rejected the kubelet config | Kubernetes | `v1beta4` changed `extraArgs` from a map to a list |
| [004](004-private-subnet-timeouts.md) | Package downloads timed out in private subnets | AWS networking | Nodes booted before the NAT route was usable |
| [005](005-containerd-systemdcgroup.md) | containerd did not enable `SystemdCgroup` | Container runtime | Exact-match `sed` broke on a config format change |
| [006](006-node-bootstrap-race-condition.md) | Workers failed to join the cluster | Bootstrap | Workers started before the control plane was ready |

To add an entry, create `NNN-short-title.md` with the sections Symptom, Root cause and Fix, then add a row here.
