# Extra records in lylat.space: only what the inventory doesn't generate. services-config already
# creates <vm> and <vm>.mgmt for every VM, every VIP, the Proxmox hosts, leaf-<id> and spine-<id>.
# An entry here may add another type to a generated name, but redefining a generated type fails
# the plan. Owners are relative to the zone; "@" is the apex.
dns_hosts = {
  nas         = { A = "10.9.0.20" }
  "nas.mgmt"  = { A = "10.20.8.1" }                  # keys with a dot need quotes
  www         = { CNAME = "proxy-vip.lylat.space." } # absolute targets end in a dot
  greatfox    = { AAAA = "fd69:20::20" }             # adds AAAA beside the generated A
  "@"         = { MX = "10 mail.lylat.space.", TXT = "v=spf1 -all" }
  "_dns._udp" = { SRV = "0 5 53 dns01.lylat.space." } # priority weight port target
}

# Several values of one type, or a custom TTL (seconds, default 300). Records of one owner/type
# share a TTL; a CNAME or PTR has one target. Types: A, AAAA, CNAME, TXT, MX, NS, PTR, SRV.
dns_records = [
  { name = "app", type = "A", data = "10.9.80.1", ttl = 60 },
  { name = "app", type = "A", data = "10.9.80.2", ttl = 60 },
  { name = "sub", type = "NS", data = "dns01.lylat.space." },
]
