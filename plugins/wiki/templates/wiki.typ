// lua/neo/plugins/wiki/templates/wiki.typ
// The pandoc template for the wiki's PDFs when Typst makes them
// (see ../export.lua; wiki.tex is its twin for LaTeX).
// $$name$$ is filled in by pandoc. The wiki gives:
//   wiki-header   what the top of each page says, on the left
//   wiki-date     the day of the export, on the right
//   wiki-title    set for the document of every page: its title page
//   toc           a table of contents (toc-depth levels of it)

// What pandoc's Typst writer expects to find, older versions and newer.
#let horizontalrule = align(center, line(length: 40%, stroke: 0.6pt + luma(160)))
#let blockquote(body) = block(
  width: 100%,
  inset: (left: 1em, right: 0.5em, y: 0.5em),
  stroke: (left: 2.5pt + luma(190)),
  body,
)
#let endnote(num, contents) = [
  #stack(dir: ltr, spacing: 3pt, super[#num], contents)
]
#show quote.where(block: true): it => blockquote(it.body)
#show terms: it => {
  it.children
    .map(child => [
      #strong[#child.term]
      #block(inset: (left: 1.5em, top: -0.4em))[#child.description]
    ])
    .join()
}

#let accent = rgb("#1a5fb4")
#let quiet = luma(110)

#set page(
  paper: "$if(papersize)$$papersize$$else$a4$endif$",
  margin: (x: 2.4cm, top: 2.8cm, bottom: 2.6cm),
  numbering: "1",
  number-align: center,
  header: {
    set text(size: 9pt, fill: quiet)
    [$if(wiki-header)$$wiki-header$$endif$ #h(1fr) $if(wiki-date)$$wiki-date$$endif$]
    v(-0.55em)
    line(length: 100%, stroke: 0.4pt + luma(200))
  },
)
#set text(
  font: ($if(mainfont)$"$mainfont$", $endif$"Libertinus Serif", "New Computer Modern"),
  size: $if(fontsize)$$fontsize$$else$11pt$endif$,
$if(lang)$
  lang: "$lang$",
$endif$
)
#set par(justify: true, leading: 0.68em)
#set list(indent: 0.6em, body-indent: 0.6em)
#set enum(indent: 0.6em, body-indent: 0.6em)
#set table(stroke: 0.5pt + luma(180), inset: 6pt)

#show heading: set text(fill: luma(20))
#show heading.where(level: 1): it => block(above: 1.5em, below: 1em, width: 100%, {
  text(size: 19pt, weight: "bold", it.body)
  v(-0.75em)
  line(length: 100%, stroke: 0.8pt + accent)
})
#show heading.where(level: 2): it => block(above: 1.4em, below: 0.8em, text(size: 14pt, weight: "bold", it.body))
#show heading.where(level: 3): it => block(above: 1.2em, below: 0.7em, text(size: 12pt, weight: "bold", it.body))

#show raw: set text(font: ($if(monofont)$"$monofont$", $endif$"DejaVu Sans Mono"), size: 0.86em)
#show raw.where(block: true): it => block(
  width: 100%,
  fill: luma(246),
  stroke: 0.5pt + luma(222),
  inset: 9pt,
  radius: 3pt,
  it,
)
#show raw.where(block: false): it => box(
  fill: luma(242),
  inset: (x: 3pt),
  outset: (y: 3pt),
  radius: 2pt,
  it,
)

#show link: it => underline(stroke: 0.4pt + accent.lighten(40%), offset: 2pt, text(fill: accent, it))

// Task lists: pandoc writes the two characters; these draw them.
#let checkbox(done) = box(
  width: 0.78em,
  height: 0.78em,
  baseline: 0.08em,
  radius: 1.5pt,
  stroke: 0.6pt + (if done { accent } else { luma(90) }),
  fill: if done { accent } else { none },
  if done {
    place(line(start: (20%, 52%), end: (42%, 74%), stroke: 0.9pt + white))
    place(line(start: (42%, 74%), end: (80%, 26%), stroke: 0.9pt + white))
  },
)
#show "☐": checkbox(false)
#show "☒": checkbox(true)

$for(header-includes)$
$header-includes$

$endfor$
$if(wiki-title)$
#page(header: none, numbering: none)[
  #v(1fr)
  #line(length: 100%, stroke: 1.2pt + accent)
  #v(0.6em)
  #text(size: 34pt, weight: "bold")[$wiki-title$]
  #v(0.2em)
  #text(size: 13pt, fill: quiet)[$if(wiki-subtitle)$$wiki-subtitle$$endif$]
  #v(2fr)
  #text(size: 11pt, fill: quiet)[$if(wiki-date)$$wiki-date$$endif$]
]
#counter(page).update(1)
$endif$
$for(include-before)$
$include-before$

$endfor$
$if(toc)$
#{
  show link: it => it
  outline(title: [Contents], depth: $if(toc-depth)$$toc-depth$$else$2$endif$, indent: 1.2em)
}
#pagebreak(weak: true)
$endif$

$body$
$for(include-after)$

$include-after$
$endfor$
