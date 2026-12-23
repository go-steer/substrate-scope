# mast-web (vendored)

[mast-web](https://github.com/go-steer/mast-web) at `v0.8.0` (`68c542601ef955c32ad85aec9f032374580c47d3`), Apache-2.0
(see LICENSE). Its `web/` directory as-is, minus tests. Served by the collector at
`/mast-web/a/{atespace}/{name}/`, attached to that agent; see "Sessions in mast-web"
in the repository README.

Don't edit these files. Refresh with `make vendor-mast-web MAST_WEB_REF=<ref>`.
