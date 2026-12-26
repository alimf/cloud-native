# Runbook: restore the control plane from an etcd backup

Use this when the single control plane is lost or its data is corrupted. Workers keep running pods while the API is down, but nothing can be scheduled or changed.

## What a backup contains

The control plane writes these to `s3://<etcd_backup_bucket>/<cluster>/` every 6h (`etcd-backup.timer`):

| Object | Why it is needed |
|---|---|
| `etcd-<ts>.db` | Cluster state |
| `pki-<ts>.tgz` | Cluster CA, SA signing keys, etcd CA, and `enc/` (the encryption config). Without the same CA, existing kubeconfigs and workers stop trusting the API. |

The secrets-encryption key is also kept in SSM (`terraform output ssm_encryption_key_path`). A rebuilt control plane **reuses** it automatically.

## Procedure

1. **Pick a backup**

   ```bash
   aws s3 ls s3://$BUCKET/prod-k8s/ | sort | tail
   ```

2. **Replace the instance.** This re-runs bootstrap and creates a fresh, empty cluster with new PKI.

   ```bash
   terraform -chdir=terraform/environments/prod/aws/k8s apply -replace='module.kubernetes.aws_instance.control_plane[0]'
   ```

3. **Open a shell on the new control plane**

   ```bash
   aws ssm start-session --target <new-instance-id>
   sudo -i
   ```

4. **Stop the static pods and keep the fresh state aside**

   ```bash
   mkdir -p /root/fresh && mv /etc/kubernetes/manifests/*.yaml /root/fresh/
   sleep 20   # kubelet stops etcd/apiserver
   mv /var/lib/etcd /var/lib/etcd.fresh
   ```

5. **Restore PKI and the encryption config, then etcd**

   ```bash
   source /etc/default/k8s-maintenance
   aws s3 cp s3://$ETCD_BACKUP_BUCKET/$CLUSTER_NAME/pki-<ts>.tgz /tmp/
   aws s3 cp s3://$ETCD_BACKUP_BUCKET/$CLUSTER_NAME/etcd-<ts>.db /tmp/
   tar -C /etc/kubernetes -xzf /tmp/pki-<ts>.tgz        # overwrites pki/ and enc/

   NODE=$(hostname); IP=$(hostname -I | awk '{print $1}')
   etcdutl snapshot restore /tmp/etcd-<ts>.db \
     --data-dir /var/lib/etcd \
     --name "$NODE" \
     --initial-cluster "$NODE=https://$IP:2380" \
     --initial-advertise-peer-urls "https://$IP:2380"
   ```

   `etcdutl` ships in the same etcd tarball as `etcdctl`. Install it the same way the bootstrap installs etcdctl.

6. **Regenerate certificates for the new node IP and kubeconfigs, then start**

   ```bash
   # Serving certs carry the old node IP; leaf certs are re-issued from the restored CA.
   rm /etc/kubernetes/pki/apiserver.{crt,key} /etc/kubernetes/pki/etcd/{server,peer}.{crt,key}
   kubeadm init phase certs all --config /etc/kubeadm-config.yaml

   # Bootstrap kubeconfigs embed the *fresh* CA; kubeadm refuses to overwrite a
   # kubeconfig whose CA differs, so remove them first.
   rm -f /etc/kubernetes/{admin,super-admin,controller-manager,scheduler,kubelet}.conf
   kubeadm init phase kubeconfig all --config /etc/kubeadm-config.yaml
   cp /etc/kubernetes/admin.conf /root/.kube/config

   mv /root/fresh/*.yaml /etc/kubernetes/manifests/
   systemctl restart kubelet
   kubectl --kubeconfig /etc/kubernetes/admin.conf get nodes
   ```

   Refresh your local kubeconfig afterwards (`scripts/kubeconfig.sh … fetch`): the admin credential changed.

   The old control-plane Node object shows `NotReady`, and the janitor deletes it within 10 minutes.

7. **Workers.** They trust the restored CA again. Restart kubelet on any that stay `NotReady`, or start an ASG instance refresh.

## Verify

- `kubectl get nodes`: all Ready
- `kubectl get secrets -A`: secrets are readable, which proves the encryption key matches
- ArgoCD applications are Synced and Healthy

## Drill

Run this procedure against the dev stack every quarter. A backup that has never been restored is not a backup.
