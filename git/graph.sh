#!/bin/sh
# `git graph`: a log of every branch, drawn by graph.awk. Takes the same
# arguments as `git log`, other than ones that change the format.

dir=$(dirname "$0")

# Keep the default branch in the leftmost column.
for name in "$(git config init.defaultBranch)" main master; do
    base=$(git rev-parse --quiet --verify "refs/heads/$name") && break
done

# Git only decides on colors and a pager for its own output, not a pipeline's.
if [ -t 1 ]; then tty=true pager=$(git var GIT_PAGER); else tty=false pager=cat; fi
if [ "$(git config --get-colorbool color.ui $tty)" = true ]; then color=always; else color=never; fi

git log --color=$color --topo-order --parents --decorate --all \
    --format='%m%x1f%H%x1f%P%x1f%C(auto)%h%d %s' "$@" |
    awk -v base="$base" -v color_mode=$color -f "$dir/graph.awk" |
    LESS=${LESS-FRX} sh -c "${pager:-cat}"
