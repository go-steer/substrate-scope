# mast-web (vendored)

[mast-web](https://github.com/go-steer/mast-web) at `v0.8.1` (`19334dd296248264fda748343776ff9dde81d39f`), Apache-2.0
(see LICENSE). Its `web/` directory as-is, minus tests. Served by the collector at
`/mast-web/a/{atespace}/{name}/`, attached to that agent; see "Sessions in mast-web"
in the repository README.

Don't edit these files. Refresh with `make vendor-mast-web MAST_WEB_REF=<ref>`.
