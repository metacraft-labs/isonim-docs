## isonim-docs Layer 3 -- the links a page's content directives carry.
##
## A `:::card`, a `:::hero` action button and a standalone `:::button` each
## take an `href` the author wrote, so each is a link like `[x](syntax.md)`
## in a paragraph and follows the same rule: a relative target resolves
## against the page's directory, a page source (`./syntax.md`) renders as
## that page's route, and the link check reports a relative target that
## names no page and no file. See "Relative Links" in
## specs/features/cross-link-resolution-system.org.
##
## The parser keeps a directive's `href` as written; `resolveDirectiveLinks`
## rewrites it with the very `normalizeRelativeLink` (and the very
## `resolveContentPath` resolver) paragraph links go through, so a card and
## a paragraph link to the same page always render the same href. It returns
## each directive link as an `ikLink` span carrying `isRelative`, which the
## rewritten href alone no longer tells apart from an authored root-relative
## one, for the link check (`references.checkPageReferences`).
##
## Pure data, no platform or filesystem access: works on `nim c` and `nim js`.

import isonim/content/markdown

proc resolveHref(href: var string; sourceRelPath: string;
                 resolveContentPath: proc(contentRelPath: string): string {.closure.};
                 links: var seq[InlineSpan]) =
  if href.len == 0: return
  let (resolved, isRelative) = normalizeRelativeLink(href, sourceRelPath, resolveContentPath)
  href = resolved
  links.add InlineSpan(kind: ikLink, href: resolved, isRelative: isRelative)

proc resolveBlocks(blocks: var seq[Block]; sourceRelPath: string;
                   resolveContentPath: proc(contentRelPath: string): string {.closure.};
                   links: var seq[InlineSpan]) =
  for blk in blocks.mitems:
    case blk.kind
    of bkCardGrid:
      for card in blk.cards.mitems:
        resolveHref(card.href, sourceRelPath, resolveContentPath, links)
    of bkHero:
      for button in blk.heroButtons.mitems:
        resolveHref(button.href, sourceRelPath, resolveContentPath, links)
    of bkButton:
      resolveHref(blk.button.href, sourceRelPath, resolveContentPath, links)
    of bkTabs:
      for tab in blk.tabs.mitems:
        resolveBlocks(tab.blocks, sourceRelPath, resolveContentPath, links)
    of bkBlockquote:
      resolveBlocks(blk.quoteBlocks, sourceRelPath, resolveContentPath, links)
    of bkFootnotes:
      for note in blk.footnotes.mitems:
        resolveBlocks(note.blocks, sourceRelPath, resolveContentPath, links)
    else: discard

proc resolveDirectiveLinks*(doc: var MarkdownDoc; sourceRelPath: string;
    resolveContentPath: proc(contentRelPath: string): string {.closure.} = nil):
    seq[InlineSpan] =
  ## Rewrites the `href` of every card, hero button and button in `doc`
  ## (nested ones in tabs, quotes and footnotes included, and the copies in
  ## `doc.excerpt`) as `normalizeRelativeLink` rewrites a paragraph link of
  ## the page at `sourceRelPath`, and returns one `ikLink` span per link of
  ## `doc.blocks`, in document order, with its rewritten href and whether
  ## the authored target was relative. An empty href is left empty and is
  ## not returned.
  resolveBlocks(doc.blocks, sourceRelPath, resolveContentPath, result)
  var excerptLinks: seq[InlineSpan]
  resolveBlocks(doc.excerpt, sourceRelPath, resolveContentPath, excerptLinks)
