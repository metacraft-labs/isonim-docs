## `directive_links.resolveDirectiveLinks` -- Tier 1, dual-target.
##
## The browser mount resolves card and button links with the same helper the
## static build and the link check use, so the helper runs under `nim js` as
## well as `nim c`. A card, a hero button and a standalone button resolve
## through `normalizeRelativeLink` with the resolver they are given, exactly
## as an inline link does; a directive nested in a tab panel or a block
## quote resolves too; absolute, root-relative, fragment and empty targets are kept
## and reported as non-relative. The href written back into the block is the
## URL the link renders with, the one an inline link to the same target
## renders (`routes.contentLinkUrl`: a relative link to a page ends in "/"),
## while the returned span keeps the resolved target, as an inline span does.
## See specs/features/cross-link-resolution-system.org, "Relative Links".
##
## The resolver is a plain closure over a fixed table: it stands in for a
## site's route manifest (`references.makeContentPathResolver`), which this
## pure, filesystem-free unit does not need. The C-target suite
## `test_directive_link_targets.nim` covers the real manifest end to end.

import std/[unittest, tables]
import isonim/content/markdown
import ../../src/core/directive_links
import ../../src/core/routes

let routeTable = {"guide/syntax.md": "/guide/syntax-route",
                  "index.md": "/home-route"}.toTable
let resolver = proc(p: string): string = routeTable.getOrDefault(p, "/unresolved/" & p)

const body = """# Page

See [syntax](./syntax.md#usage).

:::hero title="H"
:::button href="./syntax.md"
Hero go
:::button href="https://example.com/x" variant="secondary"
Hero away
:::

:::cards
:::card title="Card page" href="syntax.md#usage"
A.
:::card title="Card file" href="../downloads/a.zip"
B.
:::card title="Card root" href="/support"
C.
:::card title="Card fragment" href="#page"
D.
:::card title="Card empty"
E.
:::

:::button href="../index.md"
Standalone
:::

:::button href="./missing.md"
Missing
:::

> :::button href="./syntax.md"
> Quoted
> :::

:::tabs
@tab One
:::cards
:::card title="Tabbed" href="./syntax.md"
F.
:::
:::
"""

suite "resolveDirectiveLinks":
  test "every card and button href resolves as an inline link to the same target does":
    var doc = parseMarkdownDoc(body, "guide/page.md", resolver)
    let links = resolveDirectiveLinks(doc, "guide/page.md", resolver)
    var inline = ""
    for blk in doc.blocks:
      if blk.kind == bkParagraph:
        for span in blk.spans:
          if span.kind == ikLink: inline = span.href
    check inline == "/guide/syntax-route#usage"

    var hrefs: seq[string]
    var relative: seq[bool]
    var texts: seq[string]
    for link in links:
      check link.kind == ikLink
      hrefs.add link.href
      relative.add link.isRelative
      texts.add link.text
    check texts == @["Hero go", "Hero away", "Card page", "Card file", "Card root",
                     "Card fragment", "Card empty", "Standalone", "Missing", "Quoted",
                     "Tabbed"]
    check hrefs == @["/guide/syntax-route", "https://example.com/x", inline,
                     "/downloads/a.zip", "/support", "#page", "",
                     "/home-route", "/unresolved/guide/missing.md", "/guide/syntax-route",
                     "/guide/syntax-route"]
    check relative == @[true, false, true, true, false, false, false, true, true, true, true]

    # The blocks carry the URL the renderer emits: a relative link to a page
    # gains the trailing "/" (with any fragment after it), as the inline link
    # to the same target renders; a file, an absolute, root-relative,
    # fragment or empty target is unchanged.
    var rendered: seq[string]
    proc collect(blocks: seq[Block]) =
      for blk in blocks:
        case blk.kind
        of bkHero:
          for b in blk.heroButtons: rendered.add b.href
        of bkCardGrid:
          for c in blk.cards: rendered.add c.href
        of bkButton: rendered.add blk.button.href
        of bkTabs:
          for t in blk.tabs: collect(t.blocks)
        of bkBlockquote: collect(blk.quoteBlocks)
        else: discard
    collect(doc.blocks)
    check rendered == @["/guide/syntax-route/", "https://example.com/x",
                        "/guide/syntax-route/#usage", "/downloads/a.zip", "/support",
                        "#page", "", "/home-route/", "/unresolved/guide/missing.md",
                        "/guide/syntax-route/", "/guide/syntax-route/"]
    check rendered[2] == contentLinkUrl(inline, true)

  test "without a resolver a page link falls back to the path-derived route, as an inline link does":
    var doc = parseMarkdownDoc(":::button href=\"./syntax.md\"\nGo\n:::\n\nSee [it](./syntax.md).",
                               "guide/page.md")
    let links = resolveDirectiveLinks(doc, "guide/page.md")
    check links.len == 1
    var inline = ""
    for blk in doc.blocks:
      if blk.kind == bkParagraph:
        for span in blk.spans:
          if span.kind == ikLink: inline = span.href
    check inline.len > 0
    check links[0].href == inline
    check doc.blocks[0].button.href == contentLinkUrl(inline, true)
    check doc.blocks[0].button.href == inline & "/"
