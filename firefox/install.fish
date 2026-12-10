#!/usr/bin/env fish
# Set up the default profile of each Firefox install (release and Developer
# Edition). Firefox reads only one user.js per profile, so build it from user.js
# plus user-local.js (ignored by git). Run again after editing either file.

set -l here (path dirname (status filename) | path resolve)
set -l root ~/Library/Application\ Support/Firefox

for rel in (string replace -rf '^Default=' '' <$root/installs.ini)
    set -l profile $root/$rel
    # Replace a symlink instead of writing through it into this folder.
    rm -f $profile/user.js
    cat $here/user.js >$profile/user.js
    if test -f $here/user-local.js
        printf '\n' >>$profile/user.js
        cat $here/user-local.js >>$profile/user.js
    end

    ln -sfn $here/chrome $profile/chrome
    echo "Set up $rel"
end
