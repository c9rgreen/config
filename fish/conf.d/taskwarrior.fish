function task
    # Read the current macOS appearance setting
    set -l is_dark (defaults read -g AppleInterfaceStyle 2>/dev/null)

    set -l taskrc_path

    if test "$is_dark" = "Dark"
        set taskrc_path $HOME/.config/task/taskrc.dark
    else
        set taskrc_path $HOME/.config/task/taskrc.light
    end

    # task writes context changes (define, delete, switch, none) to TASKRC
    # itself, never to included files. Point those at the private, unversioned
    # contexts.rc so they stay out of taskrc.dark and taskrc.light. Borrow
    # the taskrc's verbose setting, which contexts.rc doesn't carry.
    if test "$argv[1]" = context; and set -q argv[2]; and not contains -- $argv[2] list show
        set -l verbose (env TASKRC=$taskrc_path command task _get rc.verbose)
        env TASKRC=$HOME/.config/task/contexts.rc command task \
            rc.data.location=$HOME/.local/share/task rc.verbose=$verbose $argv
        return
    end

    env TASKRC=$taskrc_path command task $argv
end
