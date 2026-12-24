# Draws a commit graph with box-drawing characters, which `git log --graph`
# can't. Reads the output of
#
#   git log --topo-order --parents --format='%m%x1f%H%x1f%P%x1f<text to show>'
#
# Every branch keeps to one column, colored by position. Pass -v base=<full
# hash> to reserve the leftmost column for that commit and its first parents.
# With --boundary, boundary commits are drawn hollow. Anything else git prints
# about a commit, such as --stat, goes beside the lines below it. Pass
# -v color_mode=never for plain text.

BEGIN {
    FS = "\037"
    split("34 32 35 33 36 31", palette, " ")

    # Line glyphs, indexed by the sum of the sides they reach
    UP = 1; DOWN = 2; LEFT = 4; RIGHT = 8
    split("│ │ │ ─ ╯ ╮ ┤ ─ ╰ ╭ ├ ─ ┴ ┬ ┼", glyph, " ")
}

# Lines that aren't in the format above belong to the commit before them.
NF < 4 {
    if (total) extra[total, ++extras[total]] = $0
    else print
    next
}

{
    total++
    mark[total] = $1; hash[total] = $2; parents[total] = $3; text[total] = $4
    known[$2] = 1
}

# Find the first column waiting for a commit; an empty hash finds a free one.
function find(h, from,    i) {
    for (i = from; i < columns; i++) if (lane[i] == h) return i
    return h == "" ? (columns > from ? columns : from) : -1
}

function claim(i, h) {
    lane[i] = h
    if (i >= columns) columns = i + 1
}

# Start a row with every active lane running straight through it.
function start_row(    i) {
    split("", sides); split("", color); split("", node)
    for (i = 0; i < columns; i++)
        if (lane[i] != "" && !(i == 0 && reserved)) reach(i * 2, UP + DOWN, i)
}

function reach(cell, bits, owner,    b) {
    for (b = 1; b <= 8; b *= 2)
        if (int(bits / b) % 2 && !(int(sides[cell] / b) % 2)) sides[cell] += b
    if (!(cell in color)) color[cell] = palette[owner % 6 + 1]
}

# Run a horizontal line between two columns, in the color of the second.
function connect(a, b,    cell, low, high) {
    low = (a < b ? a : b) * 2; high = (a < b ? b : a) * 2
    reach(b * 2, a < b ? LEFT : RIGHT, b)
    reach(a * 2, a < b ? RIGHT : LEFT, a)
    for (cell = low + 1; cell < high; cell++) reach(cell, LEFT + RIGHT, b)
}

function print_row(label,    cell, line, blanks) {
    for (cell = 0; cell < columns * 2; cell++) {
        if (!sides[cell] && !(cell in node)) { blanks = blanks " "; continue }
        line = line blanks sgr(color[cell]) (cell in node ? node[cell] : glyph[sides[cell]])
        blanks = ""
    }
    print line sgr("") (label == "" ? "" : " " label)
}

function sgr(code) {
    return color_mode == "never" ? "" : "\033[" code "m"
}

END {
    if (base in known) { claim(0, base); reserved = 1 }

    for (n = 1; n <= total; n++) {
        h = hash[n]
        col = find(h, 0)
        if (col < 0) col = find("", 0)

        # Other columns waiting for this commit join its column above it.
        joins = 0
        for (i = col + 1; i < columns; i++) if (lane[i] == h) joins++
        if (joins) {
            start_row()
            reach(col * 2, DOWN, col)
            for (i = col + 1; i < columns; i++) if (lane[i] == h) {
                sides[i * 2] -= DOWN
                connect(col, i)
                lane[i] = ""
            }
            print_row("")
        }
        if (col == 0) reserved = 0

        claim(col, h)
        start_row()
        node[col * 2] = mark[n] == "-" ? "○" : "●"

        # The first parent continues the column, and the others branch off it.
        lane[col] = ""
        delete known[h]  # so that no line can lead back up to this row
        count = split(parents[n], parent, " ")
        if (count && parent[1] in known) lane[col] = parent[1]
        else lane[col] = "-"  # keeps the column from being reused in this row
        for (k = 2; k <= count; k++) {
            if (!(parent[k] in known)) continue
            i = find(parent[k], 0)
            if (i == col) continue
            if (i < 0) { i = find("", col + 1); claim(i, parent[k]); reach(i * 2, DOWN, i) }
            else if (i == 0 && reserved) { reserved = 0; reach(0, DOWN, 0) }
            connect(col, i)
        }
        if (lane[col] == "-") lane[col] = ""

        print_row(text[n])
        for (k = 1; k <= extras[n]; k++) { start_row(); print_row(extra[n, k]) }
        while (columns && lane[columns - 1] == "") columns--
    }
}
