// A Taskwarrior report for paper. lua/tumbleweed/task/print.lua writes the data as
// JSON and passes its path as `--input data=…`; see document() there for
// its shape. Black on white with grays, so it prints well without color.

#let data = json(sys.inputs.data)

#let ink = luma(8%)
#let muted = luma(42%)
#let hairline = 0.4pt + luma(82%)
#let alert = rgb("#b3261e")

#set document(title: data.title + " tasks")
#set page(
  paper: data.paper,
  margin: (x: 0.75in, top: 0.6in, bottom: 0.7in),
  footer: context {
    set text(size: 8pt, fill: muted)
    data.title
    h(1fr)
    counter(page).display("1 of 1", both: true)
  },
)
#set text(font: "Asap", size: 10pt, fill: ink)
#set par(leading: 0.5em)

// URLs become links, which Typst breaks at slashes rather than running
// them into the margin.
#let url-pattern = regex("https?://[^\s>)]+")
#show url-pattern: it => link(it.text)

// A box sitting on the baseline and as tall as a capital, so it lines up
// with the first line of the task beside it, measured from the font.
#let checkbox = context {
  let cap = measure(text(top-edge: "cap-height", bottom-edge: "baseline")[H]).height
  box(width: cap, height: cap, stroke: 0.7pt + luma(25%), radius: 1.5pt)
}

// A tag as a small gray chip: filled, where the priority pill is outlined,
// and quiet enough to read as context rather than part of the task.
#let chip-size = 6.5pt

// The chip is centered on its capitals, so it is raised by half the
// difference in cap height: its middle meets the middle of the title's.
#let chip(tag) = context {
  let cap(size) = measure(text(size: size, top-edge: "cap-height", bottom-edge: "baseline")[H]).height
  box(
    baseline: -(cap(text.size) - cap(chip-size)) / 2,
    fill: luma(93%),
    radius: 2pt,
    inset: (x: 3.5pt, y: 2pt),
    text(size: chip-size, weight: "medium", fill: luma(40%), tracking: 0.02em, tag),
  )
}

#let pill(body) = box(
  inset: (x: 3.5pt, y: 1.5pt),
  outset: (y: 1pt),
  radius: 2pt,
  stroke: 0.6pt + ink,
  text(size: 7.5pt, weight: "bold", body),
)

// Priority, start, scheduled and due dates, right-aligned beside the task.
// An invisible box as tall as a capital in the body text. In a line of
// smaller text it lifts the line's top to where the description's is, so
// both share a baseline in their top-aligned cells.
#let strut = context {
  box(height: measure(text(top-edge: "cap-height", bottom-edge: "baseline")[H]).height)
}

#let meta(t) = {
  strut
  set text(size: 8.5pt)
  let parts = ()
  if t.active { parts.push(text(weight: "bold")[Started]) }
  if t.scheduled != "" { parts.push(text(fill: muted)[Sched. #t.scheduled]) }
  if t.due != "" {
    parts.push(
      if t.due_state == "overdue" { text(fill: alert, weight: "bold")[Overdue #t.due] }
      else if t.due_state == "soon" { text(weight: "bold")[Due #t.due] }
      else { text(fill: muted)[Due #t.due] }
    )
  }
  if t.priority != "" { parts.push(pill(t.priority)) }
  parts.join(h(8pt))
}

// Annotations under a task: dates in a column of their own beside the
// text, lined up with the description above. Links show
// only their host, since a full URL is no use on paper and the PDF still
// opens it.
#let note-size = 8.5pt
#let note-date(d) = text(size: note-size, weight: "medium", fill: muted, number-width: "tabular", d)

// The widest note date in the report, so the column fits every date and
// lines up from task to task, whatever format the dates come in.
#let all-dates = data.groups.map(g => g.tasks.map(t => t.annotations.map(a => a.date))).flatten()

#let notes(annotations) = context {
  let date-width = calc.max(0pt, ..all-dates.map(d => measure(note-date(d)).width))
  show url-pattern: it => link(it.text, underline(
    stroke: 0.4pt + luma(60%),
    offset: 1.5pt,
    it.text.match(regex("://([^/]+)")).captures.at(0),
  ))
  set text(size: note-size)
  set par(leading: 0.58em)
  grid(
    columns: (date-width, 1fr),
    column-gutter: 12pt,
    row-gutter: 7pt,
    ..annotations.map(a => (note-date(a.date), text(fill: luma(28%), a.text))).flatten(),
  )
}

// A task may break across pages between its notes, so long ones don't
// leave a gap at the foot of the page; the title stays with what follows.
#let task(t) = block(
  breakable: true,
  width: 100%,
  inset: (y: 4pt),
  stroke: (bottom: hairline),
  above: 0pt,
  below: 0pt,
  {
    block(sticky: t.annotations.len() > 0, breakable: false, above: 0pt, below: 0pt, grid(
      columns: (15pt, 1fr, auto),
      column-gutter: (0pt, 10pt),
      align: (left + top, left + top, right + top),
      // Inline, so it shares the baseline of the description's first line.
      text(checkbox),
      {
        text(weight: if t.active { "bold" } else { "regular" }, t.description)
        if t.tags.len() > 0 {
          h(6pt)
          // One box, so the tags wrap together rather than one by one.
          box(t.tags.map(chip).join(h(3pt)))
        }
      },
      meta(t),
    ))
    // Below the grid, not in a cell of it, so the notes run under the
    // dates too; lined up with the description.
    if t.annotations.len() > 0 {
      block(above: 6pt, below: 0pt, inset: (left: 15pt, bottom: 2pt), notes(t.annotations))
    }
  },
)

#grid(
  columns: (1fr, auto),
  align: (left + bottom, right + bottom),
  text(size: 18pt, weight: "bold", data.title),
  text(size: 8.5pt, fill: muted, data.generated),
)
#v(-4pt)
#text(size: 9pt, fill: muted)[
  #data.count #if data.count == 1 [task] else [tasks]
  #if data.filter != "" [· #raw(data.filter)]
]
#v(2pt)
#line(length: 100%, stroke: 1pt + ink)

#if data.count == 0 {
  v(1em)
  text(fill: muted)[No matching tasks]
}

#for g in data.groups {
  block(above: 1.3em, below: 0.3em, sticky: true)[
    #text(size: 12pt, weight: "bold", g.project)
    #h(4pt)
    // count is absent from data written by an older print.lua.
    #text(size: 9pt, fill: muted, str(g.at("count", default: g.tasks.len())))
  ]
  for t in g.tasks { task(t) }
}
