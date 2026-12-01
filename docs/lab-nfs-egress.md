---
title: "Lab: NAT pod egress to external NFS"
description: Build an outside network and an NFS target inside the KVM host, for reproducing VM egress designs on OpenShift Virtualization.
---

# Lab: NAT pod egress to external NFS

An optional lab, built after Phase 2. It adds a network that exists only inside the KVM host,
an NFS server on it, and a second NIC on each OCP node bridged onto it. That's enough to
reproduce a common migration-testing design: VMs on an isolated OVN layer2 overlay reach
external storage through a NAT pod whose outside leg is a Linux bridge NAD.

```
OpenShift (SNO node)                                  KVM host
  test VM ─ layer2 overlay NAD (no uplink) ─ NAT pod eth2
                                             NAT pod eth1
                                                 │ Linux bridge NAD
                                             br-ext (nmstate)
                                                 │ lab NIC
                                                 └──────── br-lab-ext 192.168.20.0/24
                                                             .1   KVM host (gateway)
                                                             .10  lab-nfs (NFS server)
```

The segment never touches the VPC. Unlike `virbr1`, it's its own subnet, so the KVM host
takes an ordinary `/24` address on it and acts as its gateway. There's no proxy ARP, and no
`/32` routes. Lab VMs can reach one thing outside the segment: the bastion yum repo,
masqueraded behind the KVM host. Set `kvm_lab_repo_access=false` to close that too.

The layout is data in `roles/kvm_lab/defaults/main.yml` (`kvm_lab_networks`, `kvm_lab_vms`,
`kvm_lab_ocp_node_networks`). Override those for a different shape. For example, put the NFS
server on a second segment if you need the outside network to reach it through a router.

## Mirror content for this lab

Beyond the platform payload, mirror these with `disconnected-prep`:

| Content | Why |
|---|---|
| `virtualization` profile | OpenShift Virtualization, the nmstate operator, and the RHEL guest images for the test VM |
| `storage-lvms` profile | A StorageClass for VM disks on the SNO node's second disk (`vdb`) |
| `netobserv-operator` | Network Observability with eBPF packet-drop tracking. It shows why OVS dropped a packet, which is the evidence this lab is after |

## 1. Build the lab

Run after Phase 2. It's best to run it **before booting the agent ISO**. The lab NIC is
attached to the node's stored definition, and the Redfish boot in the install guide (§4)
starts the node from that definition, so the node installs with the NIC already present.

```bash
ansible-playbook playbooks/lab_nfs_egress.yml -i inventory/aws_ec2.yml \
  -e sandbox_domain=<sandbox_domain> \
  -e bastion_repo_registry_auth_file=~/pull-secret.json
```

The pull secret is needed because the bastion pulls `registry.redhat.io/rhel9/rhel-guest-image`
and serves its qcow2 to the KVM host.

The run ends by checking that `lab-nfs` exports `/srv/nfs/test`, and it reports each lab NIC:

```
ocp-master-0: ext NIC enp6s0 (MAC 52:54:00:1a:00:64) on br-lab-ext.
```

Note the interface name and MAC. `agent-config.yaml` and the NNCP both use them. The MAC is
derived, so it is the same on every rebuild. The interface name comes from the PCI slot
libvirt assigned. Use what the run printed rather than the example above.

Running the playbook on an installed cluster also works. The NIC appears on the node's next
Redfish `ForceRestart`. On SNO that's a full outage.

## 2. Declare the lab NIC in agent-config.yaml

Add the lab NIC to the host entry in `agent-config.yaml`, up but with no address. If you leave
it out, NetworkManager tries DHCP on it, and there's no DHCP server on the segment. The NNCP
configures it after install.

```yaml
hosts:
  - hostname: master-0
    interfaces:
      - name: enp1s0
        macAddress: <primary-mac>
      - name: enp6s0                 # as printed by the lab run
        macAddress: 52:54:00:1a:00:64
    networkConfig:
      interfaces:
        - name: enp1s0
          # ... unchanged ...
        - name: enp6s0
          type: ethernet
          state: up
          ipv4:
            enabled: false
          ipv6:
            enabled: false
```

## 3. Check the lab from the gateway

From the workstation:

```bash
ssh kvm-sandbox
showmount -e 192.168.20.10
sudo mount -t nfs 192.168.20.10:/srv/nfs/test /mnt && cat /mnt/README && sudo umount /mnt
```

To log in to the NFS server, use the sandbox key, as `cloud-user`, via the KVM host:

```bash
ssh -J kvm-sandbox cloud-user@192.168.20.10
sudo tcpdump -nni any port 2049    # watch what source address the NAT pod presents
```

## Troubleshooting

### lab-nfs never answers on 22 or 2049

cloud-init installs `nfs-utils` from the bastion repo on first boot, through the masquerade
policy. Check the policy, and check that the VM got its address:

```bash
ssh kvm-sandbox
sudo firewall-cmd --info-policy=sandbox-lab-repo   # masquerade: yes, rich rule for :8080
sudo virsh domifaddr lab-nfs --source arp
sudo virsh console lab-nfs                          # boot and cloud-init output; Ctrl+] to leave
```

### Traffic between the node and lab-nfs is dropped on the bridge

The lab bridges sit in the `sandbox-lab` firewalld zone with intra-zone forwarding on. Frames
between two ports of one bridge can pass the FORWARD hook, and without forwarding enabled
firewalld drops them. That looks exactly like a broken NAT pod. Check:

```bash
sudo firewall-cmd --zone=sandbox-lab --list-all    # forward: yes, interfaces: br-lab-ext
```

### Rebuilding a lab VM

cloud-init applies the seed once, so changing `kvm_lab_vms` doesn't reconfigure an existing
VM. Remove the VM and rerun the playbook:

```bash
sudo virsh destroy lab-nfs; sudo virsh undefine lab-nfs --remove-all-storage
```
