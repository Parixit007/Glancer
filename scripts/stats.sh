#!/bin/bash
# Shows how often Glancer was downloaded, from GitHub's own counts. The app isn't involved.
#
#   scripts/stats.sh [owner/repository]
#
# Needs the GitHub command line tool (https://cli.github.com). Visits and clones are shown only to
# people who can push to the repository, and GitHub keeps just the last 14 days of them.
set -euo pipefail
command -v gh > /dev/null || { echo "Install the GitHub command line tool first: https://cli.github.com" >&2; exit 1; }
repo="${1:-$(gh repo view --json nameWithOwner --jq .nameWithOwner)}"

# Checksums and signatures aren't counted. The .zip is also what Glancer downloads to update itself.
gh api --paginate "repos/$repo/releases" --jq \
  '.[] | .tag_name as $tag | .assets[] | select(.name | (endswith(".sha256") or endswith(".sig")) | not) | [$tag, .name, .download_count] | @tsv' |
  awk -F '\t' '
    { release[$1] += $3; total += $3; if (!($1 in seen)) { seen[$1] = 1; order[++n] = $1 } line[NR] = sprintf("    %-32s %8d", $2, $3); tag[NR] = $1 }
    END {
      if (!NR) { print "No downloads to count yet: there are no releases with files."; exit }
      for (i = 1; i <= n; i++) {
        printf "%-36s %8d\n", order[i], release[order[i]]
        for (j = 1; j <= NR; j++) if (tag[j] == order[i]) print line[j]
      }
      printf "%-36s %8d\n", "All downloads", total
    }'

gh api "repos/$repo" --jq '"\nStars: \(.stargazers_count)   Forks: \(.forks_count)"'
if views="$(gh api "repos/$repo/traffic/views" --jq '"\(.count) visits from \(.uniques) people"' 2> /dev/null)"; then
  clones="$(gh api "repos/$repo/traffic/clones" --jq '"\(.count) clones by \(.uniques) people"')"
  echo "Last 14 days: $views, $clones"
fi
