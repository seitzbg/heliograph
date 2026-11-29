#!/bin/sh
# Print one version's CHANGELOG.md section as a GitHub release body.
#
# CHANGELOG.md is hard-wrapped, and GitHub renders every newline in a release body as a line
# break, so a pasted section shows ragged half-width lines. This joins each wrapped paragraph or
# list item back onto one line. Fenced code blocks are left alone.
#
#   .github/scripts/release-notes.sh 2.4.0 > notes.md
#   gh release create v2.4.0 --verify-tag --notes-file notes.md
set -eu
ver="${1:?usage: release-notes.sh <version, e.g. 2.4.0>}"
ver="${ver#v}"
changelog="${2:-CHANGELOG.md}"

awk -v ver="$ver" '
function flush() { if (buf != "") { print buf; buf = "" } }
/^## \[/ {
  if (insec) { exit }
  if (index($0, "## [" ver "]") == 1) { insec = 1; found = 1 }
  next
}
!insec { next }
/^\[[^]]+\]: / { next }                      # link-reference definitions at the end of the file
/^ *```/ { flush(); print; fence = !fence; next }
fence { print; next }
/^[ \t]*$/ { flush(); if (started) print ""; next }
/^ *([-*+]|[0-9]+\.) / || /^#/ || /^ *\|/ || /^ *>/ { flush(); buf = $0; started = 1; next }
{
  line = $0; sub(/^[ \t]+/, "", line)
  buf = (buf == "") ? line : buf " " line
  started = 1
}
END {
  flush()
  if (!found) { print "release-notes: no section for version " ver > "/dev/stderr"; exit 1 }
}
' "$changelog"
