#!/bin/sh
# `git graph`: a log of the given revisions, or of every branch if there are
# none, drawn by graph.awk. Takes the same arguments as `git log`, other than
# ones that change the format. Lazygit uses it too.

dir=$(dirname "$0")

# Keep the default branch in the leftmost column.
for name in "$(git config init.defaultBranch)" main master; do
    base=$(git rev-parse --quiet --verify "refs/heads/$name") && break
done

# Git only decides on colors and a pager for its own output, not a pipeline's.
if [ -t 1 ]; then tty=true pager=$(git var GIT_PAGER); else tty=false pager=cat; fi
if [ "$(git config --get-colorbool color.ui $tty)" = true ]; then color=always; else color=never; fi

if [ -z "$(git rev-parse --revs-only --no-flags "$@" 2>/dev/null)" ]; then set -- --all "$@"; fi

git log --color=$color --topo-order --parents --decorate \
    --format='%m%x1f%H%x1f%P%x1f%C(auto)%h%d %s' "$@" |
    awk -v base="$base" -v color_mode=$color -f "$dir/graph.awk" |
    LESS=${LESS-FRX} sh -c "${pager:-cat}"
