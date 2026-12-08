# proxmox-infrastructure

Bootstrap, manage proxmox host and the VMs.

---

## Requirements

Install the required Ansible collections before running any playbook:

```bash
ansible-galaxy collection install community.general ansible.posix
```

---

## Inventory

Edit `inventory/hosts.yaml` to reflect your actual hostnames and IPs before running anything.

```
inventory/
├── hosts.yaml               # Host definitions grouped by rocky_vms / proxmox_hosts
└── group_vars/all/vars.yaml # Shared variables (e.g. timezone)
```

---

## Roles

| Role | Target OS | Description |
|---|---|---|
| `bootstrap_rocky` | Rocky Linux 9 | Common packages, security patching, kernel hardening, SELinux, SSH, timezone, Docker (`docker_enabled`) |
| `bootstrap_proxmox` | Proxmox VE (Debian) | Common packages, lid switch, beep suppression |
| `bootstrap_k3s` | Rocky Linux 9 | HA k3s (3 × server, embedded etcd) + Garage S3, all over Tailscale |

---

## Usage

Bootstrap all Rocky Linux VMs:
```bash
ansible-playbook playbooks/bootstrap-rocky.yaml
```

Bootstrap all Proxmox hosts:
```bash
ansible-playbook playbooks/bootstrap-proxmox.yaml
```

Run everything at once:
```bash
ansible-playbook site.yaml
```

Target a specific host:
```bash
ansible-playbook playbooks/bootstrap-rocky.yaml --limit rocky-node-01
```

Dry run (check mode):
```bash
ansible-playbook site.yaml --check
```

## k3s cluster (`bootstrap_k3s`)

Hosts in the `k3s_cluster` group. Names must resolve from the workstation and nodes must share a
tailnet; IPs are discovered at runtime. Not part of `site.yaml`.

The inventory here is an example. Keep your real one (hosts, `group_vars/k3s_cluster/vars.yaml`,
encrypted `vault.yaml`) outside this repo and pass it with `-i`; `group_vars` next to it are picked up.

```bash
# Secrets: start from the example, fill in (openssl rand -hex 32), encrypt
cp inventory/group_vars/k3s_cluster/vault.yaml.example <inventory>/group_vars/k3s_cluster/vault.yaml
ansible-vault encrypt <inventory>/group_vars/k3s_cluster/vault.yaml

export ANSIBLE_VAULT_PASSWORD_FILE=<path/to/vault_pass>
INV=<path/to/inventory>

# Full run (idempotent: a re-run shows changed=0 and doubles as a drift check)
ansible-playbook -i $INV playbooks/bootstrap-k3s.yaml

# Preview: what would change, with diffs (the install-script download always shows "changed" here)
ansible-playbook -i $INV playbooks/bootstrap-k3s.yaml --check --diff

# One part only: prep | garage | k3s | kubeconfig
ansible-playbook -i $INV playbooks/bootstrap-k3s.yaml --tags garage        # e.g. after adding to garage_buckets
ansible-playbook -i $INV playbooks/bootstrap-k3s.yaml --tags k3s           # config change → rolling restart
ansible-playbook -i $INV playbooks/bootstrap-k3s.yaml --tags k3s --limit k3s-node-02
ansible-playbook -i $INV playbooks/bootstrap-k3s.yaml --tags kubeconfig    # refresh local kubeconfig

ansible-vault view $INV/group_vars/k3s_cluster/vault.yaml
ansible-vault edit $INV/group_vars/k3s_cluster/vault.yaml
```

- The run stops before changing anything if a secret is missing or still `CHANGE_ME`.
- Servers join one at a time in **reverse inventory order**: list `k3s_init_node` last, `docker_legacy` hosts first.
- `docker_legacy: true` hosts keep Docker; their containers are snapshotted before/after joining and the run fails on any difference.
- The admin kubeconfig is written next to the inventory (`k3s_kubeconfig_dest`). Versions and tuning:
  `roles/bootstrap_k3s/defaults/main.yaml`.

## Kubernetes manifests (`kubernetes/`)

```
kubernetes/
├── infrastructure/   # cluster-wide: traefik (k3s HelmChart), cloudflared (tunnel connectors)
└── apps/             # workloads: podinfo
```

Examples with `example.com` hostnames. Applied with plain `kubectl` for now (Flux later), on any server node:

```bash
ssh root@k3s-node-03 kubectl apply -f - < kubernetes/apps/podinfo/podinfo.yaml
ssh root@k3s-node-03 kubectl get pods -A -o wide

# cloudflared tunnel token (not in git)
ssh root@k3s-node-03 kubectl -n cloudflared create secret generic tunnel-token --from-file=token=/dev/stdin < token.txt
```

- Public hostnames are added per app on the Cloudflare tunnel (no wildcard), pointing at
  `http://traefik.kube-system.svc.cluster.local:80`; the app's Ingress does the rest.

## Security hardening (Rocky)

The `bootstrap_rocky` role keeps hosts patched against the growing stream of
kernel CVEs and shrinks the kernel attack surface. All of it is toggle-able via
variables in `roles/bootstrap_rocky/defaults/main.yaml`.

| Variable | Default | Purpose |
|---|---|---|
| `security_auto_updates` | `true` | Install and enable `dnf-automatic` (unattended patching) |
| `security_upgrade_type` | `security` | `security` or `default` (full upgrade) |
| `security_auto_reboot` | `never` | `never` or `when-needed` (reboot to activate new kernels) |
| `security_baseline_upgrade` | `true` | Apply a security upgrade during bootstrap |
| `kernel_hardening` | `true` | Deploy hardening sysctls + blacklist rarely-used modules |
| `kernel_blacklist_modules` | see defaults | Modules blocked from loading (uncommon FS/net protocols) |

Notes:
- Kernel CVE fixes only take effect after a reboot. `security_auto_reboot` is
  `never` by default so reboots stay in your control — reboot in a maintenance
  window, or set it to `when-needed`.
- Module blacklisting fully applies after the next reboot.
- SELinux is intentionally left disabled, as before.

## A la carte tasks
### swap
```bash
ansible-playbook site.yaml --tags swap --limit proxmox_hosts
ansible-playbook site.yaml --tags swap --limit pve-node-01
ansible-playbook site.yaml --tags swap --limit pve-node-01 -e "swap_size=16G"
```

### battery
```bash
ansible-playbook site.yaml --tags battery --limit proxmox_hosts
ansible-playbook site.yaml --tags battery --limit pve-node-01
ansible-playbook site.yaml --tags battery --limit pve-node-01 -e "charging_limit_low=50 charging_limit_high=80"
```

### security
Apply security patching and kernel hardening to already-running Rocky VMs
without re-running the full bootstrap:
```bash
ansible-playbook site.yaml --tags security --limit rocky_vms
ansible-playbook site.yaml --tags security --limit rocky-node-01
```
Run just one half with the granular tags:
```bash
ansible-playbook site.yaml --tags patching --limit rocky_vms
ansible-playbook site.yaml --tags hardening --limit rocky_vms
```
