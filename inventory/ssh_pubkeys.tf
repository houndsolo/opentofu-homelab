# Shared SSH public key registry. Add full public keys, then select their names
# in vms.auto.tfvars with config.ssh_pubkeys = ["laptop", "desktop"].
# Public keys only; never put private keys here.
locals {
  ssh_pubkeys = {
    #laptop  = "ssh-ed25519 AAAA... laptop"
    arch    = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMvLj7ZjmPXDtgXOvb+ril7vs6J1e49MxC3D+ay414dG houndsolo@archlinux"
    a0nix   = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDgyd+wg43idsO0sNHA+Mg8HFU8LEYP+qSfxSxyiczCT mechanic@a0-nix"
    # desktop = old RSA key (houndsolo@arch), being retired: no VM selects it any more.
    desktop = "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAAEAQCqiUCaNVQF7wLvWIiGB/olMnaKeElP4zLJndHwj0OIbBCpN4zzEXDOWoEdkGSzShlKlXzk/q+0Bi2KNyjqu+66UlnLAKOtw1t4L+iDXGP1P/27ah/azP+eDzjOuBXTtiO7gdjSGoma5jRLhyR5Le/OOYZKnvNWkzsNkaB0QdCKD56uYGuw06FIDSHsTHKzC0lu7Ma9Rjot5M3zW4zTDahqh5Uh9INhr7W1hMCkKbHmHUne0A9rVAkj+jd2IUqfH4amCHjB/zW3lfcAiLV4UOUaNh1LWr4g4qRGBdUTes7MgblYQw6JWxXzzM/4b2mbM7nFzHLr9LmkQcGC4JU2QTJc3kHL/YwsxzRPJcJXpPMmMj0ndSnJYNsEstax4NKtCDm/5MAOVGi8vaIrZ+Gkt8ESMpwvNH/NI8ODTblSxcPu92bAFkYGlc9/uOmmY1i5iATHp/juGt0+hj6jZJJ+4s2y+NFNv67jXrde/yAN9PW71MbKDYXBRh9eVT9RRcj0vp8jR3e8yKnHL8dHtzxoowd37zIa5iX4iJQ9OToAcnql4jEzOUQhzGaGng6FRDOgDzdSVu9dSGegVl2MhFmZABwrBHuNhIYuFQcN53AxAUEOGIq+cELh/1JsaQQy+rqg5pEYLw3NjMnH/ngIKXOG/HHpamM6ueYwhQ7jiR7VkHqjXbALGKKdgMovzdc/d7N79+8/PHZthzyMBtnNxxJtH4a5d+qEj6aFmKbJ+e5NGyt8tJXAAO/QIsXq5TIstrMqLAkbYbcGxBe8YWWcnmWE69nVzKoA5mSNq+2pX3Q+0fASbOMLROGBUaoqJISk9MoxOZ3xrvMxQ54dioYBbqSmak+GoJJ9eM6lGCcytrAqgTKk8CuJA+WZRI2xqnFThhuvj4mv1EGvZ5k/tKTkascwpxDus0sYZGQYt2uxPQ6oq7YQsWXfxjFlJszMP4/9FJp7OhF5K4e44ImEG6ie/wo16Ny0kZAhS2Mqt5+W8Cfvosbr9MjUmSWlnrBgoMTMggCx8JW5pMR2b+4V9DNX/5YQ4+DbmjeWnxHgDuXVaabxFg0TpAwYXtFrzNrEeBONQNW0yMStbShtnGkMnYjFnCWGd7pbmNdOTB/igrCUc5kkZS9kKKVCYcDVJoY7iwSxR2LXorjKnPR88du+gRXWcppJBWTg5mRq7GSX9xLKS04GqBNPL+82mKLXJXNyO/QWEOTjHHiq+CuJyg/r0eKRSGd6eOY/w76dHmhrQz2HdguDIAVTHVDKsLYU9wLzAyQbC019I2T1Vc6zCi7dwTU9fD3A4E2Oa2iFm97kpiksmUSwEEWpOcke49NBzBrmu8zeNYdGh33o4mlxp8UbdiLawODfm9rv houndsolo@arch"
  }
}
