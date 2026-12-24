function wt --description="cd to a worktree of the current repo, picked with fzf"
    set -l lines (git worktree list --porcelain)
    or return

    set -l dirs
    set -l heads
    set -l branches
    for line in $lines
        switch $line
            case 'worktree *'
                set -a dirs (string replace 'worktree ' '' -- $line)
            case 'HEAD *'
                set -a heads (string replace 'HEAD ' '' -- $line)
            case 'branch *'
                set -a branches (string replace 'branch refs/heads/' '' -- $line)
            case detached
                set -a branches '(detached)'
            case bare
                # The only kind of entry without a HEAD line
                set -a heads ''
                set -a branches '(bare)'
        end
    end

    # The branch to compare the worktrees with
    set -l base
    for name in (git config init.defaultBranch) main master
        if git show-ref --verify --quiet refs/heads/$name
            set base $name
            break
        end
    end

    # How many commits each worktree is ahead of and behind the base branch. One
    # that isn't ahead has nothing left to merge.
    # Ranges are what the preview graphs, left empty where there's no difference.
    set -l relations
    set -l ranges
    for i in (seq (count $dirs))
        set -l relation ''
        set -l range ''
        if test -n "$base" -a -n "$heads[$i]" -a "$branches[$i]" != "$base"
            set -l counts (git rev-list --left-right --count $base...$heads[$i] 2>/dev/null | string split \t)
            if test (count $counts) -eq 2
                set -l parts
                test $counts[2] -gt 0; and set -a parts "$counts[2] ahead"
                test $counts[1] -gt 0; and set -a parts "$counts[1] behind"
                if set -q parts[1]
                    set relation (string join ', ' $parts)
                    set range $base...$heads[$i]
                else
                    set relation 'up to date'
                end
            end
        end
        set -a relations $relation
        set -a ranges $range
    end

    # Worktrees tend to share a long parent path that crowds out the part that
    # differs, so list the directory name, relation, and branch, and keep the
    # full path and the range as hidden fields.
    set -l names (string pad --right -- (path basename -- $dirs))' '
    set relations (string pad --right -- $relations)' '

    # The preview has the worktree's status, then a graph of the commits between
    # it and the base branch, down to where they split. Rows with no difference,
    # such as the base branch's own, get an outline of all the worktrees instead.
    # The outline only has branches, so it leaves out worktrees with none.
    # fzf runs this with $SHELL, so it sticks to syntax fish and POSIX share.
    set -l log 'git -C {4} log --color=always --topo-order --parents --decorate' \
        "--format='%m%x1f%H%x1f%P%x1f%C(auto)%h%d %s'"
    set -l draw "awk -v base=$(test -n "$base"; and git rev-parse refs/heads/$base) -f" \
        (string escape -- $__fish_config_dir/../git/graph.awk)
    set -l tips (string match --invert '' -- $heads)
    set -l preview "git -C {4} -c color.status=always status --short --branch 2>/dev/null; echo;" \
        "test -n {5} && $log --boundary {5} -- | $draw" \
        "|| $log --decorate-refs=refs/heads --simplify-by-decoration $tips -- | $draw"

    # Arguments are the initial query, matched against the directory name and
    # branch; a single match is jumped to directly.
    # The preview moves above the list when it would be under 60 columns wide.
    set -l dir (
        for i in (seq (count $dirs))
            printf '%s\t%s\t%s\t%s\t%s\n' $names[$i] $relations[$i] $branches[$i] $dirs[$i] $ranges[$i]
        end | fzf --select-1 --exit-0 --query="$argv" \
            --delimiter='\t' --with-nth=1..3 --nth=1,3 --tabstop=1 --accept-nth=4 \
            --preview="$preview" \
            --preview-window='right,50%,<60(up,60%)'
    )
    # Plain `cd`, not `builtin cd`, so that `cd -` goes back.
    and cd $dir
end
