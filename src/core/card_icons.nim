## isonim-docs Layer 3 -- the icon images of `:::card` directives.
##
## A `:::card icon="img/x.svg"` names an image relative to the page's source
## file, exactly like a Markdown `![alt](img/x.svg)`. The Markdown parser
## resolves an inline image's `src` as it parses (`markdown.normalizeRelativeLink`,
## given the site's content-path resolver), but keeps a card's `icon`
## attribute as written. Left that way, the browser requests it relative to
## the page's URL, which is not the directory of the page's source
## (`guide/directives.md` is served at `/guide/directives`), so the icon is
## found only by accident of URL shape.
##
## `resolveCardIcons` resolves every card icon with `normalizeRelativeLink`
## and the same resolver the page's inline images went through, so an icon
## and an inline image naming the same file render the same URL. Absolute,
## protocol-relative and root-relative icons are left as written. It returns
## the relative icons it resolved, so the static build can publish the files
## they name (`references.linkedContentFiles`). See "Relative Links" in
## specs/features/cross-link-resolution-system.org.
##
## Pure data, no platform imports, so the module is identical under `nim c`
## and `nim js`: the static build, the link check and the browser mount all
## call it.

import isonim/content/markdown

proc resolveCardIcons*(blocks: var seq[Block]; sourceRelPath: string;
    resolveContentPath: proc(contentRelPath: string): string {.closure.} = nil):
    seq[string] =
  ## Rewrites, in place, the `icon` of every card in `blocks` (including
  ## cards nested in tab panels, block quotes and footnotes) to the target
  ## `normalizeRelativeLink` resolves it to, for a page whose
  ## content-root-relative source path is `sourceRelPath`. Returns the
  ## resolved targets of the icons that were relative as authored, in
  ## document order: `/`-rooted paths from the content root, with any
  ## `?query` or `#fragment` the author wrote. An empty icon stays empty.
  ##
  ## Call it once per parse: a resolved icon is root-relative, so a second
  ## call leaves the icons as they are and returns none of them.
  for blk in blocks.mitems:
    case blk.kind
    of bkCardGrid:
      for card in blk.cards.mitems:
        if card.icon.len == 0: continue
        let (resolved, relative) = normalizeRelativeLink(card.icon, sourceRelPath,
                                                         resolveContentPath)
        card.icon = resolved
        if relative: result.add resolved
    of bkTabs:
      for tab in blk.tabs.mitems:
        result.add resolveCardIcons(tab.blocks, sourceRelPath, resolveContentPath)
    of bkBlockquote:
      result.add resolveCardIcons(blk.quoteBlocks, sourceRelPath, resolveContentPath)
    of bkFootnotes:
      for note in blk.footnotes.mitems:
        result.add resolveCardIcons(note.blocks, sourceRelPath, resolveContentPath)
    else:
      discard

proc resolveCardIcons*(doc: var MarkdownDoc; sourceRelPath: string;
    resolveContentPath: proc(contentRelPath: string): string {.closure.} = nil):
    seq[string] =
  ## `resolveCardIcons` over a parsed page's blocks, returning their relative
  ## icons. The page's excerpt, a copy of its leading blocks that a listing
  ## may render, is rewritten the same way; its icons are not returned again,
  ## so each authored icon is returned once.
  result = resolveCardIcons(doc.blocks, sourceRelPath, resolveContentPath)
  discard resolveCardIcons(doc.excerpt, sourceRelPath, resolveContentPath)
