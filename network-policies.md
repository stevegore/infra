# Network policies and Pod Security

`apps/network-policies` makes every app namespace default-deny, in and out, and
sets its Pod Security level. The table in its `values.yaml` is the list of who
may talk to whom. Cilium enforces it (live since 2026-12-26).

## Adding an app, or a new connection

1. Add or change the namespace's entry in `values.yaml`. The *receiving* side
   needs the rule; pods may always connect out to other pods and to DNS, and the
   destination decides.
2. Internet access is `egress: { internet: true }`. It excludes private ranges.
   MySQL, the Kubernetes API, kubelets and instance metadata each have a flag.
3. A new port on pico goes in the matching `pico-for-*` entry, as well as in the
   app's `pico` Service.
4. Add the namespace to `podSecurity`. Aim for `restricted`.

A namespace with no entry is open, so do this in the same commit as the app.

**Use exec probes.** The kubelet's HTTP probes arrive from the node's bridge
address, which Cilium treats as CIDR traffic, so default-deny drops them. If the
image has no shell or HTTP client, or the probe belongs to a vendored chart, add
`{ kubelet: true, ports: [...] }`. Other pods can't use that rule: they match by
identity, not by address (tested from both nodes).

## Finding a blocked connection

```bash
kubectl exec -n kube-system ds/cilium -c cilium-agent -- \
  hubble observe --verdict DROPPED --since 10m
```

Run it against the agent on each node, or use <https://hubble.stevegore.au>.
ICMP redirects from `10.244.0.1` and `10.244.0.129` are dropped and harmless.

## Exceptions

| Namespace | Exception | Why |
| --- | --- | --- |
| `ttyd` | Own policy; Pod Security only warns | Tighter egress than the shared template; `NET_ADMIN` init container |
| `argocd` | Vendor's policies, plus a deny on the server | Ships one per component; egress is open |
| `tailscale-operator` | Egress open; Pod Security only warns | WireGuard peers can be anywhere; proxies are privileged |
| `kube-system` | Only Hubble UI and relay are covered | Never risk CoreDNS or the CNI |
| `vault` | May reach instance metadata | Unseals and stores data as the node's identity |

The chart also labels namespaces. It carries `Prune=false,Delete=false` on each,
so removing the chart can't delete an app's namespace.
