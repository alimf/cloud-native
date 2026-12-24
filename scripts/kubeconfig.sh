#!/usr/bin/env bash
#
# Access an internal-only cluster through AWS SSM — no bastion, VPN or
# open ports. Requires: aws CLI v2, session-manager-plugin, kubectl.
#
#   scripts/kubeconfig.sh <cluster> [region] fetch     # write ~/.kube/<cluster>.conf
#   scripts/kubeconfig.sh <cluster> [region] tunnel    # API  → https://127.0.0.1:16443
#   scripts/kubeconfig.sh <cluster> [region] ingress   # ingress NLB → http://127.0.0.1:8080, https://127.0.0.1:8443
#
#   export KUBECONFIG=~/.kube/<cluster>.conf   (keep `tunnel` running in another shell)
#
# The kubeconfig is streamed over an interactive SSM session (not
# send-command), so the credential is never stored in SSM command history.

set -euo pipefail

CLUSTER="${1:?usage: $0 <cluster> [region] fetch|tunnel|ingress}"
REGION="${2:-${AWS_REGION:-us-east-1}}"
ACTION="${3:-fetch}"

API_LOCAL_PORT="${API_LOCAL_PORT:-16443}"
INGRESS_HTTP_LOCAL_PORT="${INGRESS_HTTP_LOCAL_PORT:-8080}"
INGRESS_HTTPS_LOCAL_PORT="${INGRESS_HTTPS_LOCAL_PORT:-8443}"
KUBECONFIG_OUT="${KUBECONFIG_OUT:-$HOME/.kube/${CLUSTER}.conf}"

die() { echo "error: $*" >&2; exit 1; }

for bin in aws session-manager-plugin; do
    command -v "$bin" >/dev/null || die "$bin not found in PATH"
done

control_plane_id() {
    local id
    id=$(aws ec2 describe-instances --region "$REGION" \
        --filters "Name=tag:Name,Values=${CLUSTER}-control-plane-1" "Name=instance-state-name,Values=running" \
        --query 'Reservations[0].Instances[0].InstanceId' --output text)
    [[ -n "$id" && "$id" != "None" ]] || die "no running control plane found for cluster '$CLUSTER' in $REGION"
    echo "$id"
}

nlb_dns() {
    local dns
    dns=$(aws elbv2 describe-load-balancers --region "$REGION" --names "$1" \
        --query 'LoadBalancers[0].DNSName' --output text 2>/dev/null) || die "load balancer '$1' not found"
    echo "$dns"
}

forward() { # <target> <remote-host> <remote-port> <local-port>
    aws ssm start-session --region "$REGION" --target "$1" \
        --document-name AWS-StartPortForwardingSessionToRemoteHost \
        --parameters "host=$2,portNumber=$3,localPortNumber=$4"
}

case "$ACTION" in
fetch)
    command -v kubectl >/dev/null || die "kubectl not found in PATH"
    target=$(control_plane_id)
    echo "fetching admin kubeconfig from $target ..." >&2

    raw=$(aws ssm start-session --region "$REGION" --target "$target" \
        --document-name AWS-StartInteractiveCommand \
        --parameters 'command=["sudo base64 -w0 /etc/kubernetes/admin.conf; echo"]')

    # Session output wraps the payload in banners/CRLFs; take the longest base64 run.
    b64=$(tr -d '\r' <<<"$raw" | grep -Eo '[A-Za-z0-9+/=]{200,}' | awk '{ print length, $0 }' | sort -rn | head -1 | cut -d' ' -f2)
    [[ -n "$b64" ]] || die "could not read kubeconfig from session output"

    mkdir -p "$(dirname "$KUBECONFIG_OUT")"
    umask 077
    base64 --decode <<<"$b64" >"$KUBECONFIG_OUT" 2>/dev/null || base64 -D <<<"$b64" >"$KUBECONFIG_OUT"

    # API server cert includes 127.0.0.1 in its SANs → TLS still fully verified.
    cluster_entry=$(kubectl --kubeconfig "$KUBECONFIG_OUT" config view -o jsonpath='{.clusters[0].name}')
    kubectl --kubeconfig "$KUBECONFIG_OUT" config set-cluster "$cluster_entry" \
        --server "https://127.0.0.1:${API_LOCAL_PORT}" >/dev/null

    echo "wrote $KUBECONFIG_OUT" >&2
    echo "next: '$0 $CLUSTER $REGION tunnel' in another shell, then: export KUBECONFIG=$KUBECONFIG_OUT" >&2
    ;;
tunnel)
    target=$(control_plane_id)
    api=$(nlb_dns "${CLUSTER}-api")
    echo "API tunnel: https://127.0.0.1:${API_LOCAL_PORT} → ${api}:6443 (via $target)" >&2
    forward "$target" "$api" 6443 "$API_LOCAL_PORT"
    ;;
ingress)
    target=$(control_plane_id)
    ing=$(nlb_dns "${CLUSTER}-ingress")
    echo "ingress tunnels: http://127.0.0.1:${INGRESS_HTTP_LOCAL_PORT}, https://127.0.0.1:${INGRESS_HTTPS_LOCAL_PORT} → ${ing}" >&2
    forward "$target" "$ing" 80 "$INGRESS_HTTP_LOCAL_PORT" &
    http_pid=$!
    trap 'kill "$http_pid" 2>/dev/null || true' EXIT
    forward "$target" "$ing" 443 "$INGRESS_HTTPS_LOCAL_PORT"
    ;;
*)
    die "unknown action '$ACTION' (fetch|tunnel|ingress)"
    ;;
esac
