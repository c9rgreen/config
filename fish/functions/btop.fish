function btop --wraps=btop --description="btop, in the Cyclotron variant matching the macOS appearance"
    # btop can't follow the system appearance, so choose at launch. btop.conf
    # names the theme "cyclotron", which is Cyclotron Dark in btop/themes.
    # --themes-dir outranks that directory, so in light mode the same name
    # finds Cyclotron Light, and btop.conf never has to change.
    set -l themes_dir
    if type -q defaults; and test "$(defaults read -g AppleInterfaceStyle 2>/dev/null)" != Dark
        set themes_dir --themes-dir $HOME/.config/btop/themes/light
    end

    command btop $themes_dir $argv
end
