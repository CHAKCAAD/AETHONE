# AETHONE patches to tg-ws-proxy

Numbered `NNNN-short-name.patch` files (git `-p1` format, relative to the
upstream repository root) placed here are applied **in lexical order** by
`../fetch_upstream.py` after the pinned tree has been verified against
`../upstream-files.sha256`. A patch that does not apply fails the build.

**There are no patches today.** Every AETHONE change is made at runtime by
`../aethone_tgproxy.py` at well-defined seams (see `../UPSTREAM_NOTES.md`,
"Seams"), so the shipped upstream sources are byte-identical to the pinned
commit and an upstream bump only needs a re-review of those seams, not a
rebase. Add a patch only when a behaviour cannot be reached from a seam,
and document it in `../UPSTREAM_NOTES.md` when you do.
