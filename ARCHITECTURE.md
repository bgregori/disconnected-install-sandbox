# Disconnected OpenShift AWS Sandbox — Architecture Blueprint

## 0. Operator Environment

You need an AWS account with permissions to create VPC, EC2, Route53, and security group
resources, plus a Route53 hosted zone for your domain.

| Credential                | Example Value                | Handling                         |
|---------------------------|------------------------------|----------------------------------|
| `AWS_ACCESS_KEY_ID`       | `AKIA...`                    | Export as env var, NEVER commit  |
| `AWS_SECRET_ACCESS_KEY`   | `wJalr...`                   | Export as env var, NEVER commit  |
| Route53 hosted zone       | `example.com`                | Required variable: `sandbox_domain` |
| AWS Region                | User's choice (no default)   | Required variable: `aws_region`  |

**Required user-provided variables (no defaults — playbook fails fast if missing):**

```bash
export AWS_ACCESS_KEY_ID="AKIA..."
export AWS_SECRET_ACCESS_KEY="wJalr..."

ansible-playbook playbooks/site.yml \
  -e aws_region=us-east-2 \
  -e sandbox_domain=example.com \
  -e admin_cidr=$(curl -s ifconfig.me)/32
```

The `sandbox_domain` is the Route53 hosted zone where DNS records will be created.
All records are created under `ocp.{{ sandbox_domain }}` (e.g., `api.ocp.example.com`).

> **Red Hat OpenShift Solutions Architects:** The **Open AWS Environment** catalog item in
> the [Red Hat Demo Platform](https://demo.redhat.com) provides an ephemeral AWS account
> with a delegated Route53 domain — ideal for sandbox use without touching personal or
> customer AWS accounts.

---

## 1. Repository Structure

```
disconnected-openshift-aws-sandbox/
├── README.md                               # Project overview and quickstart
├── CLAUDE.md                               # Dev guidelines, lint rules, execution commands
├── ansible.cfg                             # Ansible configuration
├── requirements.yml                        # Galaxy collection & role dependencies
│
├── inventory/
│   ├── group_vars/
│   │   ├── all.yml                         # Global: networking, IPs, instance types, hardening, SSH, PKI
│   │   ├── role_bastion.yml                # Direct SSH — no ProxyCommand
│   │   ├── role_services.yml               # Commentary only — chrony_ntp_allow_subnet derives from all.yml
│   │   ├── role_registry.yml               # Infrastructure-only marker (mirror-registry is separate)
│   │   └── private_hosts.yml               # ProxyCommand SSH args for bastion tunnel
│   └── aws_ec2.yml                         # amazon.aws.aws_ec2 dynamic inventory plugin config
│
├── playbooks/
│   ├── site.yml                            # Master orchestrator (imports phase1 + phase2)
│   ├── phase1_provision.yml                # AWS infrastructure (runs on localhost)
│   ├── phase2_configure.yml                # RHEL 9 services (runs via bastion proxy)
│   ├── teardown.yml                        # Idempotent destroy of all tagged resources
│   ├── teardown_eni_cleanup.yml            # Included by teardown — ENIs, VPC endpoints, NAT gateways
│   └── validate.yml                        # End-to-end smoke tests
│
├── roles/
│   ├── infra_vpc/                          # VPC, subnets, IGW, route tables
│   │   ├── tasks/main.yml
│   │   ├── defaults/main.yml
│   │   └── meta/main.yml
│   │
│   ├── infra_security_groups/              # All SG definitions with cross-references
│   │   ├── tasks/main.yml
│   │   ├── defaults/main.yml
│   │   └── meta/main.yml
│   │
│   ├── infra_ec2/                          # EC2 instances (bastion, services, registry, kvm) + EIP
│   │   ├── tasks/main.yml
│   │   ├── tasks/bastion.yml
│   │   ├── tasks/private_hosts.yml         # Services + registry only (OCP nodes via IPI)
│   │   ├── tasks/kvm.yml                   # KVM host (m5.metal) + secondary IPs + src/dst check
│   │   ├── defaults/main.yml
│   │   ├── handlers/main.yml
│   │   └── meta/main.yml
│   │
│   ├── infra_ssh_config/                   # Generate ~/.ssh/config stanza + ProxyCommand
│   │   ├── tasks/main.yml
│   │   ├── templates/ssh_config.j2
│   │   ├── defaults/main.yml
│   │   └── meta/main.yml
│   │
│   ├── infra_route53/                      # Route53 A records in existing hosted zone
│   │   ├── tasks/main.yml
│   │   ├── defaults/main.yml
│   │   └── meta/main.yml
│   │
│   ├── pki/                                # Sandbox root CA + leaf certificate issuance
│   │   ├── tasks/main.yml                  # Ensure the CA exists, then trust it on this host
│   │   ├── tasks/ca.yml                    # Create the root CA — controller only, run_once
│   │   ├── tasks/trust.yml                 # Install the anchor + update-ca-trust + verify
│   │   ├── tasks/issue.yml                 # Issue a leaf: key on the host, CSR signed on the controller
│   │   ├── tasks/issue_local.yml           # Issue a leaf entirely on the controller (handoff artifacts)
│   │   ├── tasks/cluster_artifacts.yml     # registry/api/ingress certs + additionalTrustBundle fragment
│   │   ├── templates/cluster-artifacts-README.md.j2
│   │   ├── defaults/main.yml
│   │   └── meta/main.yml
│   │
│   ├── data_volume/                        # Format + mount an EBS data volume, pinned by UUID
│   │   ├── tasks/main.yml                  # Shared by the registry (/data) and the KVM host
│   │   ├── defaults/main.yml
│   │   └── meta/main.yml
│   │
│   ├── bastion_repo/                       # Local yum repo on bastion for air-gapped hosts
│   │   ├── tasks/main.yml
│   │   ├── tasks/tls.yml                   # Repo serving certificate (IP SAN — used before DNS exists)
│   │   ├── tasks/container_images.yml      # Pull + podman save RHBK images for the air-gapped host
│   │   ├── templates/repo-httpd.conf.j2
│   │   ├── defaults/main.yml
│   │   ├── handlers/main.yml
│   │   └── meta/main.yml
│   │
│   ├── rhel_hardening/                     # FIPS 140-3 enablement + DISA STIG application
│   │   ├── tasks/main.yml
│   │   ├── tasks/fips.yml                  # fips-mode-setup + reboot + verify
│   │   ├── tasks/stig.yml                  # OpenSCAP STIG remediation + sudo restore + firewall reopen
│   │   ├── tasks/oci_runtime.yml           # fapolicyd allowances for the OCI runtime, post-STIG
│   │   ├── defaults/main.yml
│   │   ├── handlers/main.yml
│   │   └── meta/main.yml
│   │
│   ├── bastion_haproxy/                    # HAProxy reverse proxy for OCP API + apps ingress
│   │   ├── tasks/main.yml
│   │   ├── templates/haproxy.cfg.j2
│   │   ├── defaults/main.yml
│   │   ├── handlers/main.yml
│   │   └── meta/main.yml
│   │
│   ├── bind_dns/                           # BIND9 authoritative DNS
│   │   ├── tasks/main.yml
│   │   ├── templates/named.conf.j2
│   │   ├── templates/db.forward.j2
│   │   ├── templates/db.reverse.j2
│   │   ├── defaults/main.yml
│   │   ├── handlers/main.yml
│   │   └── meta/main.yml
│   │
│   ├── chrony_ntp/                         # Chrony NTP server (stratum 10 local clock)
│   │   ├── tasks/main.yml
│   │   ├── templates/chrony-server.conf.j2
│   │   ├── defaults/main.yml
│   │   ├── handlers/main.yml
│   │   └── meta/main.yml
│   │
│   ├── common_client/                      # DNS + NTP client config for all private hosts
│   │   ├── tasks/main.yml
│   │   ├── templates/resolv.conf.j2
│   │   ├── templates/chrony-client.conf.j2
│   │   ├── defaults/main.yml
│   │   ├── handlers/main.yml
│   │   └── meta/main.yml
│   │
│   ├── keycloak_idp/                       # Red Hat build of Keycloak as an OIDC issuer
│   │   ├── tasks/main.yml
│   │   ├── tasks/prepare.yml               # podman, directories, container user
│   │   ├── tasks/images.yml                # fetch + podman load the relayed image archives
│   │   ├── tasks/secrets.yml               # generate-if-absent passwords and client secret
│   │   ├── tasks/tls.yml                   # serving certificate from the environment CA
│   │   ├── tasks/realm.yml                 # render the realm import JSON
│   │   ├── tasks/containers.yml            # Quadlet units, start, firewall
│   │   ├── tasks/verify.yml                # readiness, discovery document, summary
│   │   ├── templates/keycloak.network.j2
│   │   ├── templates/keycloak-postgres.container.j2
│   │   ├── templates/keycloak.container.j2
│   │   ├── templates/openshift-realm.json.j2
│   │   ├── defaults/main.yml
│   │   ├── handlers/main.yml
│   │   └── meta/main.yml
│   │
│   ├── kvm_host/                           # KVM/libvirt host with OCP node VMs (optional)
│   │   ├── tasks/main.yml
│   │   ├── templates/vm-domain.xml.j2
│   │   ├── defaults/main.yml
│   │   ├── handlers/main.yml
│   │   └── meta/main.yml
│   │
│   ├── redfish_bmc/                        # sushy-emulator Redfish BMC (optional)
│   │   ├── tasks/main.yml
│   │   ├── tasks/tls.yml                   # BMC serving certificate from the environment CA
│   │   ├── templates/sushy-emulator.conf.j2
│   │   ├── templates/sushy-emulator.service.j2
│   │   ├── defaults/main.yml
│   │   ├── handlers/main.yml
│   │   └── meta/main.yml
│   │
│   └── ocp_node_prep/                      # OCP node prerequisites (validation role)
│       ├── tasks/main.yml                  # Validate DNS, NTP, FIPS
│       ├── defaults/main.yml               # NOT wired into any playbook — see note below
│       └── meta/main.yml
│
├── artifacts/                              # Generated, gitignored, controller-side
│   └── pki/
│       ├── sandbox-ca.{key,csr,crt}        # The environment root CA — key never leaves here
│       └── cluster/                        # Pre-issued handoff certs + README (see §8)
│
├── files/
│   └── rpms/                               # Staging dir for offline RPM bundles (gitignored)
│
├── scripts/
│   └── download_rpms.sh                    # Pre-fetch RPMs on internet-connected machine
│
├── docs/                                   # GitHub Pages site (Jekyll)
│   ├── index.md                            # Landing page — what gets built, getting started
│   ├── agent-based-install.md              # ISO generation, Redfish boot, install troubleshooting
│   ├── _config.yml, _layouts/, assets/
│
├── .ansible-lint                           # ansible-lint configuration
├── .yamllint                               # yamllint configuration
├── .gitignore
└── .github/
    └── workflows/
        └── lint.yml                        # CI: ansible-lint + yamllint
```

### Key Design Decisions

**Why `aws_ec2.yml` dynamic inventory instead of a custom plugin:**
The `amazon.aws.aws_ec2` inventory plugin is production-grade, supports tag-based grouping,
and eliminates custom code. Instances are tagged with `sandbox_role: bastion|services|registry`
and the plugin auto-populates groups. A `private_hosts` group is derived via expression to
apply ProxyCommand SSH args automatically. The `hostvars_prefix: aws_` avoids collision with
Ansible's reserved `tags` variable.

**Why separate `infra_*` roles instead of one monolith:**
Each infrastructure role maps to a distinct AWS resource lifecycle. `infra_vpc` must complete
before `infra_security_groups` (SGs reference VPC ID), which must complete before `infra_ec2`
(instances reference SG IDs). Separation makes teardown ordering trivial and enables selective reprovisioning.

**Why OCP nodes are not EC2 instances:**
With `enable_kvm_host: true` (the default) the nodes are KVM VMs on the m5.metal host, which is
what makes the Agent-Based Installer — the standard disconnected bare-metal method — work at all.
With it false, no nodes exist and the IPI installer would create its own EC2 instances at install
time. Either way this repo provisions the surrounding infrastructure: VPC, subnets, `sg-ocp-nodes`,
DNS records, HAProxy backends. `ocp_nodes` in `all.yml` is pre-defined so BIND9 zones, HAProxy
config, and the ENI secondary IPs are ready before the installer runs.

**Why `ocp_node_prep` is not in any playbook:**
It validates DNS, NTP and FIPS *from a node*, and the nodes only exist once OpenShift is installed.
No phase applies it. Run it by hand against the cluster nodes if you want that check; it is kept
because the checks are the right ones, not because anything calls it.

**Why one CA, and why it lives on the controller:**
Every TLS endpoint in the sandbox chains to a single root created by `roles/pki`. Before it there
were two unrelated private CAs and two plaintext services, and each consumer needed its own trust
step. The CA private key is generated on the operator's workstation under `artifacts/pki/` and
never copied to a sandbox host: hosts generate their own leaf keys and send only a CSR to be
signed. The role is deliberately dependency-free (a file copy plus `update-ca-trust`) because it
has to run before the bastion package repo — itself a TLS endpoint — is usable. See §8.

**Why one `data_volume` role for two very different hosts:**
The registry's `/data` and the KVM host's `/var/lib/libvirt/images` are both EBS volumes on hosts
that reboot for FIPS and again for STIG. AWS assigns NVMe names in attach order, so a device path
written to `fstab` can point at the root disk after a reboot — observed on 2026-10-12. The role
detects the device at run time, resolves its UUID with `blkid -c /dev/null` after `mkfs`, and mounts
by UUID only. `nofail` keeps a missing volume from wedging the boot, which also means it fails
silently, so `validate.yml` checks both mounts are real and UUID-pinned.

**Why `common_client` role:**
Every private host (services, registry) needs identical DNS resolver and NTP client
configuration. Factoring this out prevents drift and deduplicates identical task lists.

**Package installation strategy (air-gap):**
Private subnet hosts have zero internet access. The bastion runs httpd on port 8080, serving
a local yum repo built by `bastion_repo` role. During Phase 2, private hosts are configured
to use `http://10.0.1.10:8080/rhel9-local/` after RHUI repos are disabled. Packages are
downloaded with `dnf download --resolve --alldeps` on the bastion (which has internet) and
served via createrepo metadata.

**Why Route53 runs in Phase 1:**
Route53 needs the bastion EIP, which is a `set_fact` from `infra_ec2`. Running Route53 in
Phase 2 would require cross-play variable passing through hostvars, which is fragile — Jinja2
eagerly evaluates `default()` arguments, so `groups['role_bastion'][0]` errors when the
dynamic inventory has no running hosts. Phase 1 avoids this entirely since `set_fact` values
persist within the same play.

---

## 2. AWS Resource Mapping

### 2.1 Networking Resources

| Resource              | Name / Tag                        | Configuration                                    |
|-----------------------|-----------------------------------|--------------------------------------------------|
| VPC                   | `disconnected-sandbox-vpc`        | CIDR: `10.0.0.0/16`, DNS hostnames enabled       |
| Internet Gateway      | `disconnected-sandbox-igw`        | Attached to VPC                                  |
| Public Subnet         | `disconnected-sandbox-public`     | CIDR: `10.0.1.0/24`, AZ: `{region}a`, auto-assign public IP |
| Private Subnet        | `disconnected-sandbox-private`    | CIDR: `10.0.2.0/24`, AZ: `{region}a`, NO auto-assign public IP |
| Public Route Table    | `disconnected-sandbox-public-rt`  | Routes: `10.0.0.0/16 → local`, `0.0.0.0/0 → IGW` |
| Private Route Table   | `disconnected-sandbox-private-rt` | Routes: `10.0.0.0/16 → local` ONLY (air-gapped) |
| Elastic IP            | `disconnected-sandbox-bastion-eip`| Associated with bastion ENI                      |
| Route53 A Record      | `api.ocp.{{ sandbox_domain }}`    | → Bastion EIP (HAProxy → OCP nodes :6443)        |
| Route53 A Record      | `*.apps.ocp.{{ sandbox_domain }}` | → Bastion EIP (HAProxy → OCP nodes :443)          |
| Route53 A Record      | `keycloak.ocp.{{ sandbox_domain }}` | → Bastion EIP (HAProxy → services :8443). Only when `enable_keycloak_idp` |

**Route53 note:** Records are created in an existing hosted zone for `{{ sandbox_domain }}`
— no new zone is created. Route53 records are created in Phase 1 (alongside EC2 provisioning)
using the bastion EIP from `infra_ec2`. The bastion EIP is the public entry point; HAProxy
on the bastion L4-forwards to the keepalived VIPs on the private subnet.

### 2.2 EC2 Instances

| Host               | Subnet  | Instance Type | Private IP     | Security Group(s)        | Root Vol | Additional Vol |
|--------------------|---------|---------------|----------------|--------------------------|----------|----------------|
| bastion            | Public  | t3.xlarge     | 10.0.1.10      | sg-bastion               | 500 GiB  | —              |
| services           | Private | t3.medium, t3.large w/ IdP | 10.0.2.10      | sg-services              | 50 GiB   | —              |
| registry           | Private | t3.large      | 10.0.2.20      | sg-registry              | 200 GiB  | 500 GiB → `/data` |
| kvm (optional)     | Private | m5.metal      | 10.0.2.30      | sg-kvm-host + sg-ocp-nodes | 200 GiB  | per topology → `/var/lib/libvirt/images` |

Both data volumes are formatted and mounted in Phase 2 by the shared `data_volume` role, by UUID
and never by device path — see §1 Key Design Decisions and §4.3.

**KVM host** (when `enable_kvm_host: true`, default): An m5.metal bare metal instance running
libvirt/KVM with the OCP node VMs for the selected `ocp_topology` using a Linux bridge (`virbr1`)
with proxy ARP. OCP node IPs (starting at 10.0.2.100) and VIPs (immediately after the last
node) are assigned as secondary private IPs on the KVM host's ENI, and source/destination
check is disabled.
The host gets dual security groups: sg-kvm-host for host traffic (SSH, Redfish) and sg-ocp-nodes
for VM traffic. sushy-emulator provides a Redfish BMC API on port 8000, enabling the Agent-Based
Installer (ABI) to mount ISOs and power-cycle VMs as if they were real bare metal servers.

**OCP nodes** are simulated as KVM VMs when the KVM host is enabled, or provisioned by the
OpenShift IPI installer when it is disabled. Cluster shape is controlled by a single variable,
`ocp_topology` (`sno`, `compact` — the default, or `standard`). The preset expands in `all.yml`
into `ocp_nodes`, the single source of truth for libvirt domains, DNS records, SSH config
entries, and the secondary IPs on the KVM host ENI. Masters come first, then workers, on
sequential IPs from `ocp_node_ip_start` (default 100), with VIPs positioned after the last node.
Per-VM sizing and `kvm_data_volume_size` also come from the preset, and each derived value
stays individually overridable (`ocp_worker_count`, `ocp_master_vcpu`, …). DNS records, HAProxy
backends, and VM definitions adapt automatically.

**Registry host note:** The registry host is provisioned as infrastructure only (EC2 instance, security group,
DNS record, 500 GiB data volume mounted at `/data`, and a `quay-app` systemd user override that re-fixes
`/data/quay` permissions against the STIG umask). Registry software configuration is handled by a separate
project using Red Hat's `mirror-registry` binary and `oc mirror v2` — its serving certificate is pre-issued
by `roles/pki` and waiting in `artifacts/pki/cluster/` (§8).

**AMI:** RHEL 9 latest (`ami-xxxxxxxxx` — resolved at runtime via `amazon.aws.ec2_ami_info` filter on `owner: 309956199498`, `name: RHEL-9*`).

**Key Pair:** `disconnected-sandbox-key` — generated locally by `community.crypto.openssh_keypair` in `infra_ec2` role, public key imported to AWS via `ec2_key` `key_material`. Private key at `~/.ssh/disconnected-sandbox.pem`. Teardown keeps it by default (`sandbox_preserve_ssh_key`), so the fingerprint is stable across rebuilds and cached copies — the ssh-agent entry above all — stay valid.

**Host keys:** sandbox host keys go to `~/.ssh/known_hosts.disconnected-sandbox`, not the operator's real
`known_hosts`. The static private IPs are recycled on every rebuild, and enabling FIPS changes each host's
key algorithm (ed25519 is not FIPS 140-3 approved), so churn here is expected and is kept contained.

All instances tagged: `Project: disconnected-sandbox`, `Environment: sandbox`, `sandbox_role: <role>`.

### 2.3 Resource Dependency Graph

```
VPC
 ├── Internet Gateway
 ├── Public Subnet ──► Public Route Table (0.0.0.0/0 → IGW)
 │    └── Bastion EC2 ──► Elastic IP ──► Route53 A records
 │         └── sg-bastion
 ├── Private Subnet ──► Private Route Table (local only, NO default route)
 │    ├── Services EC2
 │    │    └── sg-services
 │    ├── Registry EC2
 │    │    └── sg-registry
 │    └── KVM EC2 (m5.metal, optional)
 │         ├── sg-kvm-host + sg-ocp-nodes (dual SG)
 │         ├── Secondary IPs: ocp_node_ips + VIPs on ENI (derived from ocp_topology)
 │         ├── Source/dest check disabled
 │         └── VMs: ocp-master-{0..M-1}, ocp-worker-{0..W-1} via bridge virbr1 + proxy ARP
 └── Security Groups (all reference VPC ID)
      ├── sg-ocp-nodes (for KVM VMs or IPI installer)
      └── sg-kvm-host (optional, when enable_kvm_host)
```

---

## 3. Security Group Matrix

All security groups are **stateful** — return traffic for allowed inbound rules is automatically permitted.

### 3.1 sg-bastion (Bastion Host + HAProxy Ingress + Local Repo)

| Direction | Protocol | Port(s)    | Source / Destination     | Purpose                           |
|-----------|----------|------------|--------------------------|-----------------------------------|
| Ingress   | TCP      | 22         | `{admin_cidr}`           | SSH from operator workstation     |
| Ingress   | TCP      | 443        | `0.0.0.0/0`              | HAProxy → OCP apps ingress        |
| Ingress   | TCP      | 6443       | `0.0.0.0/0`              | HAProxy → OCP Kubernetes API      |
| Ingress   | TCP      | 80         | `0.0.0.0/0`              | HAProxy → OCP HTTP redirect       |
| Ingress   | TCP      | 8080       | `10.0.2.0/24`            | Local yum repo (HTTPS — see §8)   |
| Ingress   | TCP      | 8443       | `{admin_cidr}`           | Keycloak issuer + admin console, passed through by HAProxy. Not `0.0.0.0/0` — unlike the cluster ports, nothing has to federate to it from anywhere |
| Ingress   | TCP      | 27199      | OCP node IPs (`/32` each) | AAP Automation Mesh Receptor listener — only with `enable_aap_mesh_node` (§3.7) |
| Egress    | TCP      | 22         | `10.0.2.0/24`            | SSH to all private subnet hosts   |
| Egress    | TCP      | 443        | `0.0.0.0/0`              | HTTPS — download content/packages |
| Egress    | TCP      | 80         | `0.0.0.0/0`              | HTTP — download content/packages  |
| Egress    | TCP      | 6443       | `10.0.2.0/24`            | HAProxy backend → OCP API nodes   |
| Egress    | TCP      | 53         | `10.0.2.10/32`           | DNS queries to services host      |
| Egress    | UDP      | 53         | `10.0.2.10/32`           | DNS queries to services host      |
| Egress    | TCP      | 8443       | `10.0.2.20/32`           | Registry HTTPS — oc mirror push   |
| Egress    | TCP      | 8000       | `10.0.2.30/32`           | Redfish BMC on KVM host (when enabled) |
| Egress    | TCP      | 8443       | `10.0.2.10/32`           | HAProxy backend → Keycloak issuer |

### 3.2 sg-services (DNS + NTP + Keycloak OIDC Host)

| Direction | Protocol | Port(s)    | Source / Destination     | Purpose                           |
|-----------|----------|------------|--------------------------|-----------------------------------|
| Ingress   | TCP      | 22         | `sg-bastion`             | SSH from bastion only             |
| Ingress   | TCP      | 53         | `10.0.0.0/16`            | DNS (TCP) from entire VPC         |
| Ingress   | UDP      | 53         | `10.0.0.0/16`            | DNS (UDP) from entire VPC         |
| Ingress   | UDP      | 123        | `10.0.2.0/24`            | NTP from private subnet hosts     |
| Ingress   | TCP      | 8443       | `10.0.2.0/24`            | Keycloak OIDC issuer from private subnet |
| Ingress   | TCP      | 8443       | `sg-bastion`             | Keycloak admin console from bastion (public subnet, so not covered above) |
| Egress    | ALL      | ALL        | `10.0.0.0/16`            | VPC-internal only (NO internet)   |

### 3.3 sg-registry (Mirror Registry Host)

| Direction | Protocol | Port(s)    | Source / Destination     | Purpose                           |
|-----------|----------|------------|--------------------------|-----------------------------------|
| Ingress   | TCP      | 22         | `sg-bastion`             | SSH from bastion only             |
| Ingress   | TCP      | 5000       | `10.0.2.0/24`            | Container registry (HTTP)         |
| Ingress   | TCP      | 8443       | `10.0.2.0/24`            | Container registry (HTTPS) from private subnet |
| Ingress   | TCP      | 8443       | `sg-bastion`             | Container registry (HTTPS) from bastion — oc mirror push |
| Egress    | TCP      | 53         | `10.0.2.10/32`           | DNS to services host              |
| Egress    | UDP      | 53         | `10.0.2.10/32`           | DNS to services host              |
| Egress    | UDP      | 123        | `10.0.2.10/32`           | NTP to services host              |
| Egress    | TCP      | 8080       | `10.0.1.10/32`           | Bastion local yum repo            |
| Egress    | TCP      | 6443       | `{api_vip}/32`           | Kubernetes API — `oc` from the registry host |
| Egress    | TCP      | 443        | `{ingress_vip}/32`       | HTTPS routes to the cluster       |

### 3.4 sg-ocp-nodes (OpenShift 4 Cluster — all masters and workers)

When `enable_kvm_host` is true this group is attached to the KVM host alongside `sg-kvm-host`, so
the bridged VM traffic is governed by these rules. When it is false, no instance carries it and the
group simply waits for the IPI installer to assign it to the nodes it creates.

#### External-facing ingress (from VPC)

| Direction | Protocol | Port(s)       | Source / Destination     | Purpose                           |
|-----------|----------|---------------|--------------------------|-----------------------------------|
| Ingress   | TCP      | 22            | `sg-bastion`             | SSH from bastion only             |
| Ingress   | TCP      | 80            | `10.0.0.0/16`            | HTTP routes — from the whole VPC because HAProxy is on the public subnet |
| Ingress   | TCP      | 443           | `10.0.0.0/16`            | HTTPS routes — same reason        |
| Ingress   | TCP      | 6443          | `10.0.0.0/16`            | Kubernetes API server             |
| Ingress   | TCP      | 22623         | `10.0.2.0/24`            | Machine Config Server             |

#### Inter-node ingress (control plane + OVN-Kubernetes)

| Direction | Protocol | Port(s)       | Source / Destination     | Purpose                           |
|-----------|----------|---------------|--------------------------|-----------------------------------|
| Ingress   | TCP      | 2379–2380     | `sg-ocp-nodes`           | etcd server + peer                |
| Ingress   | TCP      | 9000–9999     | `sg-ocp-nodes`           | Host-level services (node-exporter, etc.) |
| Ingress   | TCP      | 10250         | `sg-ocp-nodes`           | Kubelet API                       |
| Ingress   | TCP      | 10257         | `sg-ocp-nodes`           | kube-controller-manager           |
| Ingress   | TCP      | 10259         | `sg-ocp-nodes`           | kube-scheduler                    |
| Ingress   | UDP      | 4789          | `sg-ocp-nodes`           | VXLAN (OVN-Kubernetes)            |
| Ingress   | UDP      | 6081          | `sg-ocp-nodes`           | Geneve (OVN-Kubernetes)           |
| Ingress   | UDP      | 500           | `sg-ocp-nodes`           | IPsec IKE (if enabled)            |
| Ingress   | UDP      | 4500          | `sg-ocp-nodes`           | IPsec NAT-T (if enabled)          |
| Ingress   | TCP      | 30000–32767   | `10.0.2.0/24`            | NodePort services                 |
| Ingress   | UDP      | 30000–32767   | `10.0.2.0/24`            | NodePort services                 |

#### Egress (VPC-internal only — NO internet)

| Direction | Protocol | Port(s)       | Source / Destination     | Purpose                           |
|-----------|----------|---------------|--------------------------|-----------------------------------|
| Egress    | TCP      | 53            | `10.0.2.10/32`           | DNS to services host              |
| Egress    | UDP      | 53            | `10.0.2.10/32`           | DNS to services host              |
| Egress    | UDP      | 123           | `10.0.2.10/32`           | NTP to services host              |
| Egress    | TCP      | 8443          | `10.0.2.10/32`           | Keycloak OIDC issuer — the oauth stack fetches the discovery document and JWKS on every token validation |
| Egress    | TCP      | 5000          | `10.0.2.20/32`           | Registry (HTTP)                   |
| Egress    | TCP      | 8443          | `10.0.2.20/32`           | Registry (HTTPS)                  |
| Egress    | TCP      | 8080          | `10.0.1.10/32`           | Bastion local yum repo            |
| Egress    | TCP      | 2379–2380     | `sg-ocp-nodes`           | etcd                              |
| Egress    | TCP      | 6443          | `sg-ocp-nodes`           | Kubernetes API                    |
| Egress    | TCP      | 10250         | `sg-ocp-nodes`           | Kubelet                           |
| Egress    | UDP      | 4789          | `sg-ocp-nodes`           | VXLAN                             |
| Egress    | UDP      | 6081          | `sg-ocp-nodes`           | Geneve                            |
| Egress    | TCP      | 9000–9999     | `sg-ocp-nodes`           | Host services                     |
| Egress    | TCP      | 22623         | `sg-ocp-nodes`           | Machine Config Server             |
| Egress    | TCP      | 27199         | `10.0.1.10/32`           | AAP Automation Controller → bastion execution node (Receptor) — only with `enable_aap_mesh_node` (§3.7) |

### 3.5 sg-kvm-host (KVM Bare Metal Host — Optional)

Created when `enable_kvm_host: true`. The KVM host also gets `sg-ocp-nodes` assigned so VM traffic bridged through `virbr1` passes through the OCP nodes rules.

| Direction | Protocol | Port(s)    | Source / Destination     | Purpose                           |
|-----------|----------|------------|--------------------------|-----------------------------------|
| Ingress   | TCP      | 22         | `sg-bastion`             | SSH from bastion only             |
| Ingress   | TCP      | 8000       | `sg-bastion`             | Redfish BMC API from bastion      |
| Egress    | TCP      | 53         | `10.0.2.10/32`           | DNS to services host              |
| Egress    | UDP      | 53         | `10.0.2.10/32`           | DNS to services host              |
| Egress    | UDP      | 123        | `10.0.2.10/32`           | NTP to services host              |
| Egress    | TCP      | 8080       | `10.0.1.10/32`           | Bastion local yum repo            |
| Egress    | TCP      | 8443       | `10.0.2.20/32`           | Registry HTTPS                    |

### 3.6 Security Group Cross-Reference Diagram

```
  Route53: api.ocp.{domain}    ──┐
  Route53: *.apps.ocp.{domain} ──┤
                                  ▼
                 ┌─────────────────────────────────────────────────────────┐
                 │                    VPC 10.0.0.0/16                      │
  INTERNET       │                                                         │
  ────────►IGW───┤  ┌──────────── Public Subnet 10.0.1.0/24 ──────────┐   │
  admin_cidr:22  │  │                                                   │   │
  :443/:6443/:80 │  │  BASTION (sg-bastion) + HAProxy + yum repo :8080  │   │
  ◄──────────────│──│──► 10.0.1.10 + EIP                                │   │
                 │  │      │  SSH:22 (ProxyCommand)                     │   │
                 │  │      │  :6443 → OCP nodes (API)                   │   │
                 │  │      │  :443  → OCP nodes (apps)                  │   │
                 │  └──────│────────────────────────────────────────────┘   │
                 │         │
                 │  ┌──────▼──── Private Subnet 10.0.2.0/24 ──────────┐   │
                 │  │                                                   │   │
                 │  │  SERVICES (sg-services)   ◄── DNS:53/NTP:123 ──┐ │   │
                 │  │    10.0.2.10                                    │ │   │
                 │  │                                                  │ │   │
                 │  │  REGISTRY (sg-registry)   ──► 5000/8443         │ │   │
                 │  │    10.0.2.20                                    │ │   │
                 │  │                                                  │ │   │
                 │  │  KVM HOST (sg-kvm-host + sg-ocp-nodes) [optional]│ │   │
                 │  │    10.0.2.30 (m5.metal)                        │ │   │
                 │  │    └── ocp-{master,worker}-N VMs (bridge+pxy ARP)│ │   │
                 │  │    sushy-emulator :8000 (Redfish BMC) ─────────┘ │   │
                 │  │                                                   │   │
                 │  │  *** NO route to IGW — NO NAT Gateway ***         │   │
                 │  └───────────────────────────────────────────────────┘   │
                 └─────────────────────────────────────────────────────────┘
```

---

### 3.7 Optional: Automation Mesh execution node on the bastion

`enable_aap_mesh_node` (default `false`) opens one path for an Ansible Automation Platform
Automation Controller running in the air-gapped cluster to hand jobs to an execution node on
the bastion — the only host with an internet path — for work such as cloud API automation:

| Group | Direction | Port | Peer | Note |
|---|---|---|---|---|
| `sg-ocp-nodes` | Egress | TCP `aap_mesh_receptor_port` (27199) | `10.0.1.10/32` | The controller dials out to the node; pods leave SNATed to their node IP |
| `sg-bastion` | Ingress | TCP 27199 | each OCP node IP `/32` | `cidr_ip`, not the group id: `sg-bastion` is created first, and the node IPs are the narrowest source |
| bastion firewalld | — | `27199/tcp` | — | Added to the bastion STIG play's port list |

Nothing is added to the private route table and no `0.0.0.0/0` rule appears on any private
group, so the air gap is unchanged. Both rule sets live in the same rule list as the fixed rules,
so turning the toggle off purges them on the next Phase 1 run (the firewalld port, like every
port the STIG play opens, stays open). Receptor itself is installed later by AAP's own install
bundle; until then nothing listens on the port. `validate.yml` checks both groups against the
toggle, and the bastion firewalld port when it is on.

Pass the same `-e enable_aap_mesh_node` to Phase 1, Phase 2 and `validate.yml` — like the
per-value topology overrides, it is not recorded on the instances.

## 4. Execution Workflow Strategy

### 4.1 Prerequisites (Operator Workstation)

- Ansible >= 2.15, Python >= 3.9, `boto3` >= 1.28.0
- `amazon.aws` collection >= 9.0.0
- `community.crypto` collection >= 2.0.0 — SSH key generation *and* the whole PKI. Every `pki`
  task is delegated to localhost, so `cryptography` only has to exist on the controller
- `ansible.posix` >= 1.6.0 (firewalld, authorized_key), `community.general` >= 8.0.0 (nmcli, filesystem)
- AWS credentials exported as env vars (`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`)
- Route53 hosted zone for your domain
- Operator's public IP known (`admin_cidr` variable)

### 4.2 Phase 1 — Provision AWS Infrastructure

**Runs on:** `localhost` (operator workstation)
**Connection:** `local` (AWS API calls via boto3)
**Playbook:** `playbooks/phase1_provision.yml`

```
Step 1.1: infra_vpc role
  ├── Create VPC (10.0.0.0/16)
  ├── Create Internet Gateway, attach to VPC
  ├── Create Public Subnet (10.0.1.0/24)
  ├── Create Private Subnet (10.0.2.0/24)
  ├── Create Public Route Table (0.0.0.0/0 → IGW), associate
  └── Create Private Route Table (local only), associate
      └── VALIDATION: Assert private RT has NO 0.0.0.0/0 route

Step 1.2: infra_security_groups role
  ├── Create sg-bastion (rules per §3.1, includes Redfish egress when KVM enabled)
  ├── Create sg-services (rules per §3.2)
  ├── Create sg-registry (rules per §3.3)
  ├── Create sg-kvm-host (rules per §3.5) — when enable_kvm_host
  └── Create sg-ocp-nodes (rules per §3.4) — for KVM VMs or IPI installer
      └── VALIDATION: Assert sg-ocp-nodes egress has NO 0.0.0.0/0 rule

Step 1.3: infra_ec2 role
  ├── Resolve latest RHEL 9 AMI ID via ec2_ami_info
  ├── Create/import EC2 key pair
  ├── Launch bastion (public subnet, static private IP 10.0.1.10)
  ├── Allocate Elastic IP, associate with bastion
  ├── Launch services host (private subnet, 10.0.2.10)
  ├── Launch registry host (private subnet, 10.0.2.20, +500GiB EBS)
  ├── (When KVM enabled) Launch KVM host (m5.metal, 10.0.2.30, +500GiB EBS)
  │     ├── Assign secondary IPs (ocp_node_ips + 2 VIPs, derived from ocp_topology) on ENI
  │     └── Disable source/destination check on ENI
  └── Wait for all instances to reach "running" state

Step 1.4: infra_ssh_config role
  ├── Generate SSH config block with ProxyCommand for all private hosts
  └── Register dynamic inventory refresh

Step 1.5: infra_route53 role
  ├── Look up existing hosted zone for {{ sandbox_domain }}
  ├── Create A record: api.ocp.{{ sandbox_domain }} → {{ bastion_eip }}
  ├── Create A record: *.apps.ocp.{{ sandbox_domain }} → {{ bastion_eip }}
  ├── Create A record: keycloak.ocp.{{ sandbox_domain }} → {{ bastion_eip }}
  │     (only when enable_keycloak_idp — HAProxy passes 8443 through to services)
  └── Uses infra_ec2_bastion_eip set_fact from Step 1.3
```

**Generated SSH Config (`~/.ssh/config.d/disconnected-sandbox`):** the `sandbox` in the file name,
in every `Host` alias and in the known_hosts name is `sandbox_ssh_alias` (default `sandbox`), so
several sandboxes can coexist on one workstation. `playbooks/ssh_config.yml` regenerates the file
for an existing sandbox from its bastion Elastic IP.

```
Host bastion-sandbox
    HostName <bastion_eip>
    User ec2-user
    IdentityFile ~/.ssh/disconnected-sandbox.pem
    UserKnownHostsFile ~/.ssh/known_hosts.disconnected-sandbox
    StrictHostKeyChecking accept-new

Host services-sandbox
    HostName 10.0.2.10
    ... as above, plus:
    ProxyCommand ssh -W %h:%p bastion-sandbox

Host registry-sandbox            # 10.0.2.20
Host kvm-sandbox                 # 10.0.2.30 — only when enable_kvm_host
Host ocp-master-0-sandbox        # one entry per node in ocp_nodes, at its ip
Host ocp-master-1-sandbox        #   (so the aliases follow the topology)
...
```

Every entry pins `UserKnownHostsFile` to the sandbox-scoped file, for the reason in §2.2.
Node entries are generated from `ocp_nodes`, so they exist before the VMs do and change shape
with `ocp_topology`.

### 4.3 Phase 2 — Configure RHEL 9 Services

**Runs on:** Remote hosts (via SSH through bastion ProxyCommand)
**Connection:** `ssh` with `ansible_ssh_common_args` for ProxyCommand
**Playbook:** `playbooks/phase2_configure.yml`
**Inventory:** `inventory/aws_ec2.yml` (dynamic, tag-based grouping)

```
Hostnames: set short hostnames on all hosts (bastion, services, registry, kvm)

Step 2.0.0: pki role (bastion, services, registry, kvm)
  ├── (controller, run_once) Create artifacts/pki/sandbox-ca.{key,csr,crt}
  │     RSA 3072 / SHA-256, CA:TRUE, 10-year root. Idempotent — reused if present.
  ├── Copy the certificate to /etc/pki/ca-trust/source/anchors/sandbox-ca.crt
  ├── update-ca-trust extract
  └── ASSERT: openssl verify against the compiled bundle succeeds
      ORDERING NOTE: FIRST, and load-bearing. Every TLS endpoint below chains
            to this root, including the bastion package repo — and a host
            cannot install packages over a connection it does not yet trust.
            The role is dependency-free for exactly this reason: the CA is
            made on the controller, and trusting it is a copy plus
            update-ca-trust, both of which work on a base image with no repo.

Step 2.0.0b: pki role, cluster_artifacts.yml (localhost)
  ├── Issue registry.crt/.key   — SANs registry.ocp.<domain>, registry IP
  ├── Issue api.crt/.key        — SANs api, api-int, api_vip
  ├── Issue ingress.crt/.key    — SANs *.apps, ingress_vip
  ├── Write install-config-additionalTrustBundle.yaml (correctly indented)
  └── Write artifacts/pki/cluster/README.md with the consuming commands
      WHY NOW: the registry and the cluster are configured by other work.
            Issuing up front removes the step where someone reaches that
            point, finds no certificate, and self-signs one — which is how
            the sandbox previously ended up with three unrelated roots.

Step 2.0: bastion_repo role (bastion)
  ├── Install httpd, createrepo, yum-utils on bastion (has internet)
  ├── Download all RPMs + dependencies for private hosts:
  │     openscap-scanner, scap-security-guide, libxslt, bind, bind-utils,
  │     chrony, tmux, tcpdump, nmap-ncat, fapolicyd, firewalld, aide,
  │     rsyslog, audit, policycoreutils-python-utils, nmstate, podman,
  │     python3-cryptography
  ├── Mirror the whole rpm/rpm-libs sibling set as a unit — they carry exact-NEVR
  │     Requires on each other, so pulling one at a newer release is unsolvable
  │     on an air-gapped host (and breaks STIG's fapolicyd controls)
  ├── (when KVM) Download qemu-kvm, libvirt, virt-install, python3-libvirt,
  │     python3-pip, plus sushy-tools pip wheels into /pip-wheels
  ├── (when Keycloak) Pull RHBK + PostgreSQL images and podman save them into
  │     /container-images — the bastion is the only host with internet AND
  │     registry credentials
  ├── Run createrepo to build yum repo metadata
  ├── Restore SELinux contexts on repo directory
  ├── Disable httpd default Listen 80 (conflicts with HAProxy)
  ├── Issue the repo serving certificate from the environment CA (tasks/tls.yml)
  │     SANs include the bastion IP: private hosts reach the repo before BIND9
  │     exists, so they connect by address, not by name
  ├── Configure httpd VirtualHost on port 8080 → /var/www/html/repos/
  ├── Configure SELinux for custom port, open firewalld
  └── Start httpd — repo available at https://10.0.1.10:8080/rhel9-local/
      One port carries TLS rather than adding a second listener, which would
      mean widening the bastion security group. Set bastion_repo_tls=false
      to fall back to plain HTTP if a certificate ever strands the hosts.

Step 2.0.1: Disable RHUI + configure bastion repo (services, registry, kvm)
  ├── dnf config-manager --disable '*rhui*'
  └── Add yum_repository: bastion-local → {{ bastion_repo_url }}/rhel9-local
      NOTE: Private hosts have no internet. RHUI repos fail immediately and
            must be disabled before any dnf operations.

Step 2.0.2: Registry data volume (registry)
  ├── Create /data owned root:root, before the mount, so the directory exists
  │     with sane ownership even if the volume never attaches
  ├── data_volume role → detect device, mkfs.xfs, resolve UUID, mount by UUID
  │     with defaults,nofail,nodev
  ├── chown ec2-user /data AFTER the mount, so it lands on the volume's
  │     filesystem root rather than the directory it now hides
  └── Write a quay-app systemd user override that re-fixes /data/quay
        permissions on start — the STIG umask otherwise leaves quay's config
        and rootCA unreadable

Step 2.1: rhel_hardening role — FIPS pass (bastion, then private hosts)
  ├── fips-mode-setup --enable
  ├── Reboot (Ansible waits for SSH reconnection; timeout 1200s)
  ├── Verify: fips-mode-setup --check → "FIPS mode is enabled"
  └── Verify: /proc/sys/crypto/fips_enabled == 1
      NOTE: FIPS is applied BEFORE service configuration so all
            crypto operations (TLS certs, SSH, DNS) use FIPS-approved algorithms.

      HOST KEY NOTE: FIPS stops sshd offering ed25519, so every host comes
            back from its reboot presenting a DIFFERENT key algorithm. To ssh
            that is a CHANGED key, which it will not ride out even with
            StrictHostKeyChecking=no — it logs in but refuses to forward, and
            the ProxyCommand is `ssh -W`, i.e. forwarding. So the playbook
            deletes sandbox_known_hosts after the bastion reboot and again
            after the private hosts reboot.

      TUNNEL NOTE: the private-host play resets connections and waits for the
            tunnel to rebuild first. ControlPersist=60s sockets from earlier
            plays still point through a bastion that has since rebooted, and
            reusing one fails in a way that reads as the private host being
            down when it is the jump host that moved.

Step 2.2: bind_dns role (services host)
  ├── Install bind, bind-utils via dnf (from bastion-local repo)
  ├── Generate /etc/named.conf from template
  │     ├── listen-on: 10.0.2.10
  │     ├── allow-query: 10.0.0.0/16
  │     ├── forwarders: (none — authoritative only, air-gapped)
  │     └── recursion: no
  ├── Generate forward zone: ocp.{{ sandbox_domain }}
  │     ├── api.ocp.{{ sandbox_domain }}      → api_vip (default 10.0.2.103)
  │     ├── api-int.ocp.{{ sandbox_domain }}  → api_vip
  │     ├── *.apps.ocp.{{ sandbox_domain }}   → ingress_vip (default 10.0.2.104)
  │     ├── services.ocp.{{ sandbox_domain }} → 10.0.2.10
  │     ├── keycloak.ocp.{{ sandbox_domain }} → 10.0.2.10 (OIDC issuer)
  │     ├── registry.ocp.{{ sandbox_domain }} → 10.0.2.20
  │     ├── bastion.ocp.{{ sandbox_domain }}  → 10.0.1.10
  │     ├── kvm.ocp.{{ sandbox_domain }}      → 10.0.2.30
  │     └── master-{0..M-1}/worker-{0..W-1}.ocp.{{ sandbox_domain }} → ocp_node_ips (from ocp_topology)
  ├── Generate reverse zone: 2.0.10.in-addr.arpa
  ├── Enable and start named.service
  └── VALIDATION: dig @10.0.2.10 api.ocp.{{ sandbox_domain }} (from bastion)

Step 2.3: chrony_ntp role (services host)
  ├── Configure /etc/chrony.conf
  │     ├── local stratum 10 (orphan mode — no upstream, air-gapped)
  │     ├── allow 10.0.2.0/24
  │     └── driftfile /var/lib/chrony/drift
  ├── Enable and start chronyd.service
  └── VALIDATION: chronyc sources (from services host)

Step 2.4: common_client role (services, registry, kvm)
  ├── Set resolv.conf nameserver to 10.0.2.10
  ├── Configure chrony client to NTP server 10.0.2.10
  └── VALIDATION: dig, chronyc tracking from each host

Step 2.4.1: Bastion DNS client (bastion)
  ├── NetworkManager dns=none, so it stops rewriting resolv.conf
  └── resolv.conf: search ocp.<domain>, nameserver 10.0.2.10, then 10.0.0.2
      The AWS resolver stays as a second entry — unlike the private hosts,
      the bastion still has to resolve the internet to fetch packages.

Step 2.4.2: Bastion-to-private SSH key (bastion, then private hosts)
  ├── Generate /home/ec2-user/.ssh/bastion-internal (ecdsa-521, FIPS-safe)
  ├── Write a bastion ~/.ssh/config with short aliases: services, registry, kvm
  └── Authorize the public key on every private host
      This is for the OPERATOR working from the bastion — oc mirror, scp of
      the agent ISO — and is separate from the controller's ProxyCommand path.

NOTE: The registry host (10.0.2.20) is provisioned as infrastructure only.
      Registry configuration (mirror-registry binary + oc mirror v2) is handled
      by a separate project. The host, DNS record, security group, and 500 GiB
      data volume are ready for that project to consume.

Step 2.5: bastion_haproxy role (bastion)
  ├── Install haproxy via dnf (bastion has internet)
  ├── Generate /etc/haproxy/haproxy.cfg from template
  │     ├── frontend api :6443 → backend ocp-api (TCP mode)
  │     ├── frontend apps :443 → backend ocp-apps (TCP mode)
  │     ├── frontend apps-http :80 → backend ocp-apps-http (TCP mode)
  │     ├── frontend keycloak :8443 → services host (when enable_keycloak_idp)
  │     └── stats socket for monitoring
  ├── Configure SELinux for HAProxy port bindings
  ├── Open the fronted ports in firewalld — derived from the frontend list, not
  │     hardcoded, because adding the keycloak frontend once left the port
  │     bound and allowed by the SG but silently dropped by firewalld
  ├── Enable and start haproxy.service
  └── VALIDATION: curl -k https://api.ocp.{{ sandbox_domain }}:6443/version
      (expect connection refused until OCP is installed)

Step 2.6: kvm_host role (kvm host) — when enable_kvm_host
  ├── ASSERT: total VM vCPU/RAM fits this host minus kvm_reserved_{vcpu,memory_mb}
  ├── Install qemu-kvm, libvirt, virt-install from bastion-local repo
  ├── data_volume role → mount the data volume at /var/lib/libvirt/images BY UUID
  │     (never by device path — see §1 Key Design Decisions)
  ├── Mask the modular libvirt daemons, disable libvirtd's auto-exit timeout
  ├── Enable and start libvirtd; define + autostart the `default` storage pool
  │     for virtual media
  ├── Destroy and undefine the default NAT network (bridge replaces it)
  ├── Disable nm-cloud-setup so DHCP cannot claim the ENI's secondary IPs,
  │     and pin eth0 to its static address
  ├── Create Linux bridge virbr1 with a /32 address plus an explicit /32 route
  │     per node IP and per VIP, enable proxy ARP, ip_forward, rp_filter=0
  ├── Install a kvm-networking.service that re-applies the sysctls and the
  │     proxy-ARP neighbour entry at boot (and after the STIG reboot)
  ├── Create qcow2 disk images (per-node disk_gb, plus storage_disk_gb where enabled)
  ├── Define VM domains from XML template (one per entry in ocp_nodes):
  │     ├── ocp-master-{0..M-1}, ocp-worker-{0..W-1}: vCPU/RAM from the topology preset
  │     ├── Network: bridge virbr1 with proxy ARP (VMs on private subnet)
  │     ├── Disk: vda virtio qcow2 (boot), vdb virtio qcow2 (storage, for LVM Storage)
  │     ├── CDROM: empty (ISO mounted via Redfish)
  │     └── CPU: host-passthrough
  ├── Back the domain XML up onto the data volume, and restore from it when
  │     the definitions are missing but the disks are not — so a rebuilt host
  │     reattaching an existing data volume gets its VMs back
  ├── Serve the data volume over HTTP on :8888 (python3 -m http.server) so the
  │     Redfish InsertMedia call has a URL for the agent ISO
  └── VMs are defined but NOT started (ABI will power them on)

Step 2.7: redfish_bmc role (kvm host) — when enable_kvm_host
  ├── Install python3-pip from bastion-local repo
  ├── Install sushy-tools from pip wheels (offline):
  │     pip install --no-index --find-links {{ bastion_repo_url }}/pip-wheels sushy-tools
  ├── Issue the BMC serving certificate from the environment CA (tasks/tls.yml)
  │     SANs: the KVM private IP and kvm.ocp.<domain>, because the installer's
  │     BMC address may be written either way. sushy terminates TLS itself.
  ├── Deploy /etc/sushy/sushy-emulator.conf (libvirt URI, listen IP/port, TLS)
  ├── Deploy systemd unit: sushy-emulator.service
  ├── Enable and start sushy-emulator
  └── VALIDATION: Redfish API responds at https://10.0.2.30:8000/redfish/v1/Systems/
      (lists one VM UUID per entry in ocp_nodes)
      This endpoint drives power and virtual media for every node, so it is
      worth protecting: anyone who reaches it can boot a node off media of
      their choosing. redfish_bmc_tls=false reverts to plain HTTP.

      NOTE: When KVM is enabled, bastion_repo (Step 2.0) also downloads KVM
            packages (qemu-kvm, libvirt, etc.) and pip wheels for sushy-tools
            so they are available offline to the KVM host.

Step 2.8: rhel_hardening role — STIG pass (private hosts FIRST, then bastion)
  ├── Install openscap-scanner, scap-security-guide
  │     Private hosts: from bastion local repo
  │     Bastion: direct dnf install
  ├── Apply STIG remediation + restore sudo NOPASSWD in single shell command:
  │     oscap xccdf eval --remediate ... ; echo 'ec2-user ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/99-ansible-user
  ├── oscap exit code 2 is expected (some controls need manual remediation)
  ├── Raise the audit backlog limit and tune auditd for heavy workloads — the
  │     STIG defaults are small enough that a libvirt host starts losing events
  ├── Install tmux and configure it to survive the STIG shell timeout
  ├── Re-open each host's ports in firewalld (rhel_hardening_firewall_ports):
  │     registry 8443; kvm 8000 + 8888; services 53/tcp, 53/udp, 123/udp;
  │     bastion 8080, 6443, 443. The Keycloak port is deliberately NOT here —
  │     keycloak_idp opens it itself, so that role also works run on its own
  ├── Enable the persistent journal, then reboot (timeout 1200s)
  ├── Write Red Hat's fapolicyd allowances for the OCI runtime (oci_runtime.yml).
  │     fapolicyd does not understand containers; without these the runtime
  │     cannot load its own shared libraries and every container start dies.
  │     It lives with the hardening, not in keycloak_idp, because any container
  │     workload on a STIG'd host needs it
  └── Report: /var/log/openscap/stig-remediation.html

Step 2.9: Restore KVM networking after the STIG reboot (kvm host)
  └── systemctl restart kvm-networking — re-applies the bridge sysctls and the
      proxy-ARP entry that the reboot cleared

      ORDERING NOTE: Private hosts STIG before bastion. STIG's httpd
      remediation can break the bastion repo — running private hosts first
      ensures they can still download openscap packages from the repo.

      SUDO NOTE: STIG's sudo_remove_nopasswd control removes ALL NOPASSWD
      entries including from /etc/sudoers.d/. The remediation and sudo
      restoration must run in a single shell command (as root) to prevent
      Ansible lockout.

Step 2.8.1: keycloak_idp role (services host)
  ├── Install podman from bastion-local repo; assert >= 4.4 (Quadlet)
  ├── Fetch rhbk-keycloak.tar + rhbk-postgres.tar from the bastion repo and
  │     podman load them
  ├── Generate passwords and the OIDC client secret if absent, 0600 root
  ├── Issue a serving certificate for keycloak.ocp.<domain> from the
  │     ENVIRONMENT CA (this role used to run a private CA of its own, which
  │     left the sandbox with two unrelated roots and made the cluster trust a
  │     CA that signed exactly one certificate). A copy of the root is
  │     published at keycloak_ca_cert_path so that path stays meaningful —
  │     it is now the environment root, not an issuer-specific CA
  ├── Render the openshift realm: admin + user1..user5, group cluster-admins
  │     with user1, CONFIGURE_TOTP as a default required action, pbkdf2-sha512
  │     password policy, and a confidential OIDC client with claim mappers for
  │     preferred_username / email / name / groups
  ├── Deploy Quadlet units (keycloak.network, keycloak-postgres.container,
  │     keycloak.container), daemon-reload, start PostgreSQL, wait for
  │     pg_isready, start Keycloak with `start --import-realm`
  ├── Open 8443/tcp in firewalld
  └── VALIDATION: GET /health/ready on loopback :9000, then the OIDC discovery
      document over HTTPS validated against the environment root CA

      ORDERING NOTE: after the private-host STIG pass, before the bastion's.
      After, so the IdP is stood up on the hardened host it has to live on
      (fapolicyd, SELinux enforcing, firewalld closed) rather than being
      configured first and broken by the STIG reboot. Before the bastion's,
      because the container images arrive from the bastion repo and STIG's
      httpd remediation can take that repo down.

      IMPORT NOTE: `--import-realm` is create-once — RHBK skips a realm that
      already exists and there is no override for the startup path. Editing
      the realm template and re-running changes only the file on disk.
```

### 4.4 Ansible Connection Model

```
┌──────────────┐     SSH:22      ┌──────────┐   SSH:22 (tunnel)   ┌─────────────┐
│   Operator   │ ──────────────► │ Bastion  │ ──────────────────► │ Private     │
│  Workstation │  (EIP, direct)  │ 10.0.1.10│  (ProxyCommand)     │ Hosts       │
│              │                 │          │                      │ 10.0.2.x    │
└──────────────┘                 └──────────┘                      └─────────────┘

ansible.cfg:
  [ssh_connection]
  ssh_args = -o ControlMaster=auto -o ControlPersist=60s
             (UserKnownHostsFile comes from ansible_ssh_extra_args, per sandbox)
  pipelining = true

  [defaults]
  host_key_checking = false

group_vars/private_hosts.yml:
  ansible_ssh_common_args: >-
    -o ProxyCommand="ssh -W %h:%p -i {{ ssh_key_path }}
    -o UserKnownHostsFile={{ sandbox_known_hosts }}
    -o StrictHostKeyChecking=no
    ec2-user@{{ hostvars[groups['role_bastion'][0]].ansible_host }}"

group_vars/all.yml:
  ansible_user: ec2-user
  ansible_ssh_private_key_file: {{ ssh_key_path }}
```

The bastion group (`role_bastion.yml`) overrides `ansible_ssh_common_args` to empty (direct
connection). The `private_hosts` group is auto-populated by the dynamic inventory for all
non-bastion hosts.

The known-hosts options are repeated inside the `ProxyCommand` on purpose. That spawns a *second*
ssh process which inherits nothing from `[ssh_connection]`, so without them the inner hop falls
back to the operator's real `~/.ssh/known_hosts` — and `host_key_checking = false` on the outer
connection does nothing for it. The inner hop cannot prompt either, so a key it does not like
surfaces as `Connection closed by UNKNOWN port 65535`: a host-key failure wearing the costume of a
network one. `accept-new` is not sufficient because the FIPS reboot *changes* the bastion's key
algorithm rather than introducing a new host; see the host key note in §4.3 Step 2.1.

`ansible.cfg` repeats the known_hosts path literally because an ini file cannot template.
`sandbox_known_hosts` in `all.yml` is the same path — change both together.

### 4.5 Dynamic Inventory Configuration

**`inventory/aws_ec2.yml`:**
```yaml
plugin: amazon.aws.aws_ec2
regions:
  - "{{ lookup('env', 'AWS_REGION') | default('us-east-2', true) }}"
filters:
  tag:Project: disconnected-sandbox
  instance-state-name: running
hostvars_prefix: aws_
keyed_groups:
  - key: aws_tags.sandbox_role
    prefix: role
    separator: "_"
groups:
  private_hosts: aws_tags.sandbox_role != 'bastion'
hostnames:
  - private-ip-address
compose:
  ansible_host: aws_public_ip_address | default(aws_private_ip_address)
```

This produces groups: `role_bastion`, `role_services`, `role_registry`, `role_kvm` (when KVM enabled), `private_hosts`.

Key details:
- `hostvars_prefix: aws_` prevents collision with Ansible's reserved `tags` variable
- `private_hosts` group auto-applies ProxyCommand SSH args via `group_vars/private_hosts.yml`
- `compose.ansible_host` uses public IP for bastion (EIP), private IP for everyone else
- Hostnames use private IP addresses as the inventory hostname

### 4.6 Teardown Strategy

**Playbook:** `playbooks/teardown.yml`

Reverse-order destruction, all filtered by `tag:Project=disconnected-sandbox`:

1. Terminate all EC2 instances, waiting `instance_wait_timeout` (1800 s, not the module's
   600 s default — see below)
2. Disassociate and release Elastic IPs
3. Delete key pair
4. Remove Route53 A records (`api.ocp.*`, `*.apps.ocp.*`, `keycloak.ocp.*`)
5. `teardown_eni_cleanup.yml`: terminate any instance still in the VPC that the tag filter
   missed, delete VPC endpoints and NAT gateways, wait for attached ENIs to clear, force-detach
   what is left, then delete the ENIs
6. Revoke all ingress then all egress rules on non-default SGs — they cross-reference each
   other, so neither side can be deleted while the rule between them exists — then delete the SGs
7. Delete subnets
8. Detach and delete Internet Gateway
9. Delete route tables (non-main)
10. Report anything still standing, then delete the VPC
11. Local cleanup: drop the key from `ssh-agent`, remove the SSH config stanza and the sandbox
    `known_hosts`. The key pair itself is **kept** unless `sandbox_preserve_ssh_key=false`

All resources are discovered by tag, making teardown idempotent and safe against partial
provisioning failures. Step 5 handles lingering interfaces from recently terminated instances
that would otherwise cause `DependencyViolation` errors on subnet/VPC deletion.

**Why the wait timeout is 1800 s:** bare metal is slow to start and much slower to stop. An
m5.metal was measured taking over 15 minutes to reach `terminated`, so the module gave up, teardown
moved on to the VPC, and the subnet delete failed on an ENI still attached to the dying instance.
The symptom was a teardown that always needed running twice.

**What teardown does not remove:** `artifacts/pki/`. The root CA and the issued cluster
certificates survive a teardown by design, for the same reason the SSH key does — anything taught
to trust this sandbox once keeps working after a reprovision. Delete the directory by hand for a
fresh root.

### 4.7 Validation

`playbooks/validate.yml` is the gate before installing OpenShift. It applies no roles — every
value it needs is read from `all.yml`, which is why things like `bastion_repo_url` and
`redfish_url` are defined there rather than in the owning role. It checks:

| Check | What it asserts |
|---|---|
| FIPS | `fips-mode-setup --check` on every host |
| Air gap | No internet reachable from the private hosts |
| Data volumes | Each `nofail` mount is mounted, is **not** backed by the root disk, and is pinned in `fstab` by UUID |
| PKI anchor | The root CA is in the compiled trust bundle on every host |
| TLS endpoints | The bastion repo, Keycloak issuer, and Redfish BMC each present a chain that verifies — the enabled subset, so the loop follows the feature flags |
| DNS | `api`, `*.apps`, and `registry` resolve in the internal view; `api` and `*.apps` resolve via Route53 |
| NTP | Chrony is synchronised |
| HAProxy | Stats respond and the fronted ports are bound |
| KVM + Redfish | libvirtd up, one domain defined per `ocp_nodes` entry, the Redfish API lists them |
| Keycloak | The discovery document is served and its `issuer` matches `keycloak_issuer_url` exactly, and the port is reachable from the cluster subnet |

---

## 5. Variable Hierarchy

```
inventory/group_vars/all.yml          # Lowest precedence — global defaults
  │
  │ REQUIRED (no defaults — must be provided at runtime):
  ├── aws_region: (none)              # e.g., us-east-2
  ├── sandbox_domain: (none)          # e.g., example.com
  ├── admin_cidr: (none)              # e.g., 203.0.113.42/32
  │
  │ NETWORKING:
  ├── vpc_cidr: 10.0.0.0/16
  ├── public_subnet_cidr: 10.0.1.0/24
  ├── private_subnet_cidr: 10.0.2.0/24
  │
  │ DOMAIN:
  ├── cluster_name: ocp              # subdomain prefix → ocp.{{ sandbox_domain }}
  ├── cluster_domain: {{ cluster_name }}.{{ sandbox_domain }}  # derived
  │
  │ TAGGING & SSH:
  ├── project_tag: disconnected-sandbox
  ├── ssh_key_name: {{ project_tag }}-key
  ├── ssh_key_path: ~/.ssh/{{ project_tag }}.pem
  ├── sandbox_preserve_ssh_key: true   # teardown keeps the key pair
  ├── sandbox_ssh_alias: sandbox       # ssh aliases bastion-<alias>, ...
  ├── sandbox_known_hosts: ~/.ssh/known_hosts.disconnected-{{ sandbox_ssh_alias }}
  ├── sandbox_ssh_config_file: ~/.ssh/config.d/disconnected-{{ sandbox_ssh_alias }}
  ├── ansible_ssh_extra_args: -o UserKnownHostsFile={{ sandbox_known_hosts }}
  ├── ansible_user: ec2-user
  ├── ansible_ssh_private_key_file: {{ ssh_key_path }}
  │
  │ STATIC PRIVATE IPs:
  ├── bastion_private_ip: 10.0.1.10
  ├── services_private_ip: 10.0.2.10
  ├── registry_private_ip: 10.0.2.20
  │
  │ OPENSHIFT NODE SCALING:
  ├── ocp_topology: compact              # sno | compact | standard
  ├── ocp_topology_presets: {...}         # node counts, per-VM sizing, data volume per topology
  ├── ocp_topology_spec: (derived)        # ocp_topology_presets[ocp_topology]
  ├── ocp_master_count: (derived)         # override directly to scale the control plane
  ├── ocp_worker_count: (derived)         # override directly to scale workers
  ├── ocp_node_count: (derived)           # masters + workers
  ├── ocp_node_ip_start: 100              # first node IP octet in 10.0.2.x
  ├── ocp_{master,worker}_vcpu            # (derived) per-VM sizing, individually overridable
  ├── ocp_{master,worker}_memory_mb       # (derived)
  ├── ocp_{master,worker}_disk_gb         # (derived)
  ├── ocp_{master,worker}_storage_disk    # (derived) secondary disk for LVM Storage
  ├── ocp_{master,worker}_storage_disk_gb # (derived)
  ├── ocp_nodes: (derived)                # [{name, hostname, role, ip, vcpu, memory_mb, ...}]
  ├── ocp_node_ips: (derived)             # ocp_nodes | map(attribute='ip')
  ├── api_vip: (derived)                  # 10.0.2.{start + count} — keepalived API VIP
  ├── ingress_vip: (derived)              # 10.0.2.{start + count + 1} — keepalived Ingress VIP
  │                                       # Both collapse to the single node's IP when
  │                                       # ocp_node_count == 1 (SNO has no keepalived)
  │
  │ INSTANCE TYPES & VOLUMES (here, not per-group, because Phase 1 runs
  │ on localhost which does not load per-group group_vars):
  ├── bastion_instance_type: t3.xlarge
  ├── bastion_root_volume_size: 500
  ├── services_instance_type: (derived)   # t3.large when enable_keycloak_idp, else t3.medium
  ├── services_root_volume_size: 50
  ├── registry_instance_type: t3.large
  ├── registry_root_volume_size: 200
  ├── registry_data_volume_size: 500      # mounted at /data by the data_volume role
  ├── registry_port: 8443
  ├── instance_wait_timeout: 1800         # m5.metal termination, see §4.6
  │
  │ BASTION PACKAGE REPO:
  ├── bastion_repo_port: 8080
  ├── bastion_repo_tls: {{ sandbox_tls_everywhere }}
  ├── bastion_repo_scheme: (derived)      # https | http
  ├── bastion_repo_url: (derived)         # {{ scheme }}://{{ bastion_private_ip }}:{{ port }}
  ├── bastion_repo_container_dir_name: container-images
  │
  │ KVM BARE METAL SIMULATION (optional):
  ├── enable_kvm_host: true               # Toggle KVM host provisioning
  ├── kvm_private_ip: 10.0.2.30
  ├── kvm_instance_type: m5.metal
  ├── kvm_root_volume_size: 200
  ├── kvm_data_volume_size: (derived)     # from the topology preset; override to resize
  ├── kvm_reserved_vcpu: 8                # held back from VMs for the hypervisor
  ├── kvm_reserved_memory_mb: 16384       # held back from VMs for the hypervisor
  ├── redfish_port: 8000
  ├── redfish_scheme / redfish_url: (derived from sandbox_tls_everywhere)
  │
  │ OIDC IDENTITY PROVIDER (optional):
  ├── enable_keycloak_idp: false          # Off by default — needs registry credentials
  ├── keycloak_port: 8443
  ├── keycloak_realm: openshift
  ├── keycloak_hostname: keycloak.{{ cluster_domain }}
  ├── keycloak_issuer_url: (derived)      # what the cluster federates to; validate.yml
  │                                       # asserts the discovery document matches it
  ├── keycloak_ca_cert_path: /etc/pki/keycloak/keycloak-ca.crt
  │                                       # now a published copy of the environment root
  ├── keycloak_image / keycloak_postgres_image
  ├── keycloak_image_archives: [...]      # image → tar name, so the bastion end and the
  │                                       # services end cannot drift
  │
  │ ENVIRONMENT PKI (§8):
  ├── sandbox_tls_everywhere: true        # master switch for the TLS posture
  ├── sandbox_ca_cert_path: /etc/pki/ca-trust/source/anchors/sandbox-ca.crt
  ├── sandbox_preserve_ca: true           # intent flag; nothing currently reads it
  │                                       # (pki_preserve_ca is defined and unused, and
  │                                       # teardown never deletes artifacts/pki anyway)
  │   NOTE: pki_ca_dir is deliberately NOT set here. It is anchored to the role's own
  │   location ({{ role_path }}/../../artifacts/pki) so it resolves the same however
  │   ansible was invoked — playbook_dir follows the playbook, and inventory_dir is
  │   undefined for the implicit localhost you get when the inventory yields no hosts.
  │
  │ HARDENING:
  ├── rhel_hardening_enable_fips: true
  ├── rhel_hardening_apply_stig: true
  ├── rhel_hardening_allow_oci_runtime: true   # fapolicyd rules for containers
  ├── rhel_hardening_reboot_timeout: 1200      # m5.metal again
  └── rhel_hardening_stig_profile: xccdf_org.ssgproject.content_profile_stig

inventory/group_vars/role_bastion.yml
  └── ansible_ssh_common_args: ""     # Direct connection (no ProxyCommand)

inventory/group_vars/private_hosts.yml
  └── ansible_ssh_common_args: >-     # ProxyCommand through bastion
        -o ProxyCommand="ssh -W %h:%p -i {{ ssh_key_path }}
        ec2-user@{{ hostvars[groups['role_bastion'][0]].ansible_host }}"

inventory/group_vars/role_services.yml
  └── (no vars — chrony_ntp_allow_subnet defaults to private_subnet_cidr in all.yml)

inventory/group_vars/role_registry.yml
  └── (infrastructure-only marker — no vars beyond all.yml)
```

Per-group files MUST be named for the group the `aws_ec2` plugin actually creates, which is
`sandbox_role` prefixed with `role_` — so `role_bastion.yml`, not `bastion.yml`. A mismatched
name is silently ignored: Ansible does not warn about a group_vars file that matches no group.

---

## 6. Risk Register & Design Trade-offs

| Decision | Trade-off | Rationale |
|----------|-----------|-----------|
| Static private IPs | Less flexible than DHCP | Required for DNS zone files and SG rules to use specific IPs; OCP needs stable IPs for etcd |
| Bastion as content relay | Bastion does double duty | Avoids VPC endpoints or NAT; faithful simulation of air-gap sneakernet model |
| Registry host provisioned, not configured | Requires separate project to set up mirror-registry | Clean separation of concerns; infrastructure is reusable across registry implementations |
| OCP nodes deferred to IPI | SG + DNS pre-provisioned but no instances | IPI handles node lifecycle; pre-creating nodes would conflict with installer |
| Single AZ | No HA | Sandbox/lab scope; keeps costs and complexity down |
| Local stratum 10 chrony | Time drift over days | Air-gapped; no upstream NTP. Acceptable for sandbox lifespan |
| Bastion httpd repo (:8080) | Extra SG ingress on bastion | More scalable than SCP per-host; realistic pattern for disconnected environments |
| HAProxy on bastion | Bastion is ingress + jump host | Only public-subnet host; alternative is NLB ($$) or SSH tunnels (fragile) |
| Route53 records → bastion EIP | External DNS bypasses internal BIND9 | Split-horizon: external clients hit bastion HAProxy, internal clients hit OCP directly |
| Route53 in Phase 1 | Tighter coupling to infra_ec2 | Avoids cross-play variable passing; set_fact values persist within the same play |
| FIPS before services | Requires reboot early in Phase 2 | All crypto must be FIPS from the start; SSH reconnection via `ansible.builtin.reboot` is reliable |
| STIG after services | Some controls may conflict with configs | Applying STIG first would break service setup; post-service STIG is standard for hardened labs |
| STIG private hosts first | Ordering constraint on Phase 2 | STIG can break bastion httpd; private hosts must finish while repo is available |
| STIG + sudo in one shell | Combines remediation with sudo restore | STIG removes NOPASSWD from sudoers.d/; must restore in same command to avoid Ansible lockout |
| STIG exit code 2 expected | Not 100% compliant | Some STIG controls require manual steps or are N/A in cloud; compliance report is generated for audit |
| RHUI disable on private hosts | Extra play in Phase 2 | Private hosts have no internet; RHUI repos cause dnf timeouts and must be disabled first |
| Instance types in all.yml | Against role-prefix lint convention | Phase 1 runs on localhost which doesn't load per-group group_vars; all.yml is the only option |
| m5.metal for KVM | ~$4.60/hr cost | Required for nested virtualization (bare metal access); only EC2 type with real hardware KVM |
| Bridge + proxy ARP | Requires sysctl tuning | VMs appear as real hosts on the subnet via proxy ARP; bridge uses /32 addresses with explicit routes |
| Dual SG on KVM host | Complexity | sg-kvm-host for host traffic (SSH, Redfish), sg-ocp-nodes for VM traffic — avoids duplicating all OCP SG rules |
| Secondary IPs on ENI | Manual IP assignment | AWS routes traffic to ENI owner; bridged VMs need the IPs registered on the ENI |
| Source/dest check disabled | Less AWS network filtering | Required for bridge + proxy ARP — the ENI forwards traffic to/from VMs with different MAC addresses |
| sushy-tools pip wheels | Extra bastion repo step | Air-gapped pip install; bastion downloads wheels while it has internet, KVM host installs offline |
| KVM host optional | Feature toggle complexity | `enable_kvm_host` (default true); when false, all KVM resources skip and role_kvm group is empty |
| One CA for the whole sandbox | A single root to protect | Replaces two unrelated private CAs and two plaintext services; the cluster trusts one bundle and gets every endpoint with it |
| CA private key on the controller | Operator workstation becomes the root of trust | Nothing in the sandbox needs it — hosts send a CSR — so a compromised sandbox host cannot read it |
| TLS on the repo, BMC and issuer | A certificate problem can strand air-gapped hosts | `sandbox_tls_everywhere=false`, or the per-service flags, is the escape hatch; the pki play runs first so trust exists before the first HTTPS fetch |
| 397-day leaf certificates | Shorter than the 825 days inherited from keycloak_idp | Apple rejects TLS server certificates valid longer than 398 days; `openssl` accepts them, so a longer one only fails when an operator opens the endpoint on macOS |
| Data volumes mounted by UUID | Two tasks instead of one | AWS renames NVMe devices across reboots; a device path in fstab pointed `/data` at the root disk once. `nofail` keeps boot safe but hides the failure, so validate.yml re-checks both mounts |
| SSH key and CA preserved on teardown | Stale material survives a destroy | Stable fingerprints across rebuilds; the alternative invalidates every cached copy, the ssh-agent entry most of all |
| Sandbox-scoped known_hosts | One more path to keep in sync (ansible.cfg cannot template) | Static private IPs are recycled every rebuild and FIPS changes every host key; this keeps that churn out of the operator's real known_hosts |
| Keycloak published through HAProxy | One more frontend and firewall port | The admin console and discovery document are reachable without an SSH tunnel; TCP passthrough means the client still verifies Keycloak's own certificate |

---

## 7. Ingress Architecture (Bastion HAProxy + Route53)

The private subnet is air-gapped, but operators and end users need to reach the OpenShift
Console and API from the internet. The bastion bridges this gap as an L4 reverse proxy.

### 7.1 Traffic Flow

```
  Browser / oc CLI
       │
       ▼
  Route53: api.ocp.example.com → Bastion EIP
  Route53: *.apps.ocp.example.com → Bastion EIP
       │
       ▼
  ┌─────────────────────────────────────┐
  │ BASTION (Public Subnet)             │
  │                                     │
  │  HAProxy (TCP mode, L4)             │
  │  ├── *:6443 → backend api           │
  │  │     server api-vip 10.0.2.103    │
  │  ├── *:443  → backend apps          │
  │  │     server ingress-vip 10.0.2.104│
  │  ├── *:80   → backend apps-http     │
  │  │     server ingress-vip 10.0.2.104│
  │  └── *:8443 → backend keycloak      │
  │        server services 10.0.2.10    │
  │        (only when enable_keycloak_idp)│
  └──────────────────┬──────────────────┘
                     │ VPC local route (10.0.0.0/16)
                     ▼
  ┌─────────────────────────────────────┐
  │ OCP NODES (Private Subnet, KVM VMs)  │
  │  10.0.2.{100,101,102}               │
  │  API VIP: 10.0.2.103 (keepalived)   │
  │  Ingress VIP: 10.0.2.104 (keepalvd) │
  │  *** Still NO internet access ***   │
  └─────────────────────────────────────┘
```

IPs shown above are defaults for `ocp_topology: compact` (3 masters). VIPs shift when the
node count changes, and for `sno` they collapse onto the single node's IP — there is no
keepalived on a one-node cluster (see §5 Variable Hierarchy).

### 7.2 Split-Horizon DNS

Two DNS views serve the same names with different targets:

| Record                                  | External (Route53)   | Internal (BIND9)          |
|-----------------------------------------|----------------------|---------------------------|
| `api.ocp.{{ sandbox_domain }}`          | → Bastion EIP        | → 10.0.2.103 (API VIP)    |
| `api-int.ocp.{{ sandbox_domain }}`      | (not published)      | → 10.0.2.103 (API VIP)    |
| `*.apps.ocp.{{ sandbox_domain }}`       | → Bastion EIP        | → 10.0.2.104 (Ingress VIP)|
| `keycloak.ocp.{{ sandbox_domain }}`     | → Bastion EIP (IdP only) | → 10.0.2.10           |
| `registry.ocp.{{ sandbox_domain }}`     | (not published)      | → 10.0.2.20               |
| `services` / `bastion` / `kvm`          | (not published)      | → 10.0.2.10 / 10.0.1.10 / 10.0.2.30 |
| `master-N` / `worker-N`                 | (not published)      | → node IPs from `ocp_nodes` |

Both external and internal traffic converge on the same VIPs. External clients (browser,
`oc` CLI) resolve via Route53 → bastion EIP → HAProxy → VIPs. Internal clients (OCP nodes,
pods) resolve via BIND9 → VIPs directly. OpenShift's keepalived manages the VIPs across
control plane nodes for HA failover — if the active node goes down, the VIP moves to
another node automatically. Both VIPs are registered as secondary IPs on the KVM host ENI
so AWS routes the traffic correctly through the bridge to the VM holding the VIP.

### 7.3 Why HAProxy in TCP Mode

- **No TLS termination on bastion** — HAProxy passes encrypted traffic through. The bastion
  never sees OCP API tokens or console session cookies. TLS terminates on the OCP nodes.
- **Preserves OCP certificate validation** — `oc login` validates the OCP-generated API cert,
  which is issued for `api.ocp.{{ sandbox_domain }}`. TCP passthrough means the cert matches.
- **Simple configuration** — no cert management on the bastion for OCP traffic.

### 7.4 Air-Gap Integrity

The HAProxy ingress does NOT break the air-gap:
- OCP nodes still have zero outbound internet routes (private RT unchanged)
- HAProxy forwards **inbound** traffic only — it initiates connections to private IPs
- The bastion is the only host with an internet-facing interface
- No new routes, NAT, or VPC endpoints are added to the private subnet

---

## 8. Environment PKI

One certificate authority signs every TLS endpoint in the sandbox. `roles/pki` owns it, and it is
the first thing Phase 2 does — see §4.3 Step 2.0.0 for why the ordering is load-bearing.

### 8.1 Where the material lives

| Path | Contents | Notes |
|---|---|---|
| `artifacts/pki/sandbox-ca.key` | Root CA private key | **Controller only.** No sandbox host ever holds it. `0600`, gitignored |
| `artifacts/pki/sandbox-ca.crt` | Root CA certificate | RSA 3072 / SHA-256, `CA:TRUE`, `keyCertSign` + `cRLSign`, 10-year validity |
| `/etc/pki/ca-trust/source/anchors/sandbox-ca.crt` | The anchor, on every host | Compiled into the openssl/curl/python/podman bundles by `update-ca-trust extract` |
| `artifacts/pki/cluster/` | Pre-issued handoff certificates | Plus a generated `README.md` with the consuming commands |

### 8.2 How a leaf is issued

`include_role: {name: pki, tasks_from: issue.yml}` with `pki_issue_name`, `pki_issue_common_name`,
`pki_issue_sans` and `pki_issue_dir`. The dance is four steps rather than two because of where the
key is allowed to exist:

```
  TARGET HOST                          CONTROLLER
  ───────────                          ──────────
  generate private key  ──────┐
  generate CSR  ──────────────┼──────► sign with the root CA
                              │        (community.crypto, delegate_to: localhost)
  install certificate  ◄──────┴──────  return the certificate only
```

The private key is generated on the host that will serve with it and never leaves. Only the CSR
travels to the controller, and only the certificate comes back.

Two constraints are baked into the role and worth knowing before adding an endpoint:

- **SANs must be FQDNs or IPs.** A bare single-label name like `DNS:services` makes macOS reject
  the *entire* certificate with "unsupported or invalid name syntax", which names the wrong
  problem. `openssl` accepts it, so this only surfaces when someone opens the endpoint in a browser.
- **Leaves are valid 397 days** (`pki_cert_validity`). Apple caps TLS server certificates at 398.
  Changing the variable does not reissue anything — `community.crypto` ignores timestamp drift by
  design, or relative validity would churn on every run. Delete the `.crt` and re-run to rotate.

### 8.3 Current endpoints

| Endpoint | Issued by | Flag | Notes |
|---|---|---|---|
| Bastion package repo `:8080` | `bastion_repo/tasks/tls.yml` | `bastion_repo_tls` | IP SAN — hosts reach it before BIND9 exists |
| Keycloak issuer `:8443` | `keycloak_idp/tasks/tls.yml` | `enable_keycloak_idp` | Keycloak terminates TLS itself; HAProxy passes it through |
| Redfish BMC `:8000` | `redfish_bmc/tasks/tls.yml` | `redfish_bmc_tls` | sushy-emulator terminates it directly |
| Mirror registry | `pki/tasks/cluster_artifacts.yml` | always | Handoff artifact — nothing in this repo installs it |
| OpenShift API / ingress | `pki/tasks/cluster_artifacts.yml` | always | Handoff artifacts, applied after the cluster is up |

`validate.yml` connects to each enabled endpoint and asserts `Verify return code: 0 (ok)` against
the host's own trust store. Add a TLS endpoint and add it to that list in the same change,
otherwise nothing proves it chains anywhere.

### 8.4 Handoff artifacts

The mirror registry and the cluster are configured by other work, so their certificates are issued
up front rather than when that work happens:

| File | Consumer |
|---|---|
| `registry.crt` / `.key` | `mirror-registry --sslCert/--sslKey` |
| `api.crt` / `.key` | `APIServer` named certificate — SANs include `api-int`, the name the control plane uses to reach itself |
| `ingress.crt` / `.key` | `IngressController` default certificate — `*.apps` one level only, matching OpenShift's own scoping |
| `install-config-additionalTrustBundle.yaml` | Pasted into `install-config.yaml` |

`additionalTrustBundle` is the one that is not optional: the installer and every node verify the
mirror registry against it before they can pull a single image. Wrong or missing, the cluster fails
to bootstrap with image pull errors that never mention certificates. It is emitted as an indented
install-config fragment rather than a bare PEM because the indentation is the part people get wrong.

### 8.5 Lifecycle

The CA is created once and reused: `openssl_privatekey` only writes when the file is missing, and
teardown does not touch `artifacts/`. Delete the directory to mint a new root. Note that
`sandbox_preserve_ca` / `pki_preserve_ca` express that intent but are currently read by nothing —
preservation is a property of teardown leaving the directory alone, not of the flag.
