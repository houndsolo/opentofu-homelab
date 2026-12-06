# Static DHCP reservations on dhcp01/02 (static-dhcp.tf): name => { mac, ip }.
# The client always gets `ip`, and <name>.lylat.space gets an A record (PTR generated).
# Use addresses outside the scope's dynamic range (vnis.auto.tfvars dhcp.scope.ranges).
static_dhcp = {
  arwing = { mac = "9c:29:76:f2:a5:e4", ip = "10.10.10.10" } # houndsolo's laptop (MSI GS66), wifi sector-z / VLAN 10
}
