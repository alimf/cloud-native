# 004 — Package downloads timed out in private subnets

**Category:** AWS networking

## Symptom

Node bootstrap failed in private subnets while `apt` and `curl` were downloading packages, with `i/o timeout` and `Network is unreachable` errors.

## Root cause

- **Route timing:** an instance can boot before its NAT gateway route is usable, so the first outbound requests fail.
- **IPv6 probing:** `apt` also tried IPv6 addresses, which are unreachable from these IPv4-only subnets.

## Fix

Both bootstrap templates now do the following before installing anything:

- Poll for outbound connectivity up to 30 times, 5 seconds apart, and fail with a clear error if it never arrives.
- Force `apt` to use IPv4 through `/etc/apt/apt.conf.d/99force-ipv4`.

See the network readiness sections in `terraform/modules/kubernetes/aws/templates/`.
