# Example check

A root with no providers and no state that loads every file in [`../auto.tfvars/`](../auto.tfvars)
against the real variable declarations, so the examples can't drift from the schema unnoticed:

```sh
cd examples/check
tofu init && tofu plan   # must end with "Changes to Outputs" and no error
```

What it checks:

- Types, required attributes and every `validation` block of `inventory/schema/*.tf` (the
  `*.variables.tf` links). `vm.tf` and `state-encryption.tf` are left out: the first is the VM
  module's input, the second would switch on state encryption here.
- The provider-free modules the fabric roots use: [`modules/fabric/leaves`](../../modules/fabric/leaves/main.tf)
  and [`modules/fabric/macs`](../../modules/fabric/macs/README.md) (node IDs 1..99, bridge names).
- Rules that span files, as preconditions on the output in [`main.tf`](main.tf): VM nodes, images,
  SSH key names, unique VM IDs and addresses, NIC VLANs that exist, DHCP VLAN numbering, `l2vnis`
  not reusing a VNI/VLAN, VIP roles, the Talos LB pool in `bgp_listen`, the `greatfox` host name.
- The secret variables, against copies of their declarations in [`variables.tf`](variables.tf)
  (they are declared in the roots, next to code this root can't load). The DNS record variables
  are copied the same way, without the checks that need services-config's generated names.

When a root changes one of those copied declarations, change `variables.tf` too. Add a new
example tfvars file by linking it here (`ln -s ../auto.tfvars/<name>.auto.tfvars .`), and a new
schema file the same way (`ln -s ../../inventory/schema/<name>.tf <name>.variables.tf`).
