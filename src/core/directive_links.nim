## isonim-docs Layer 3 -- the links of the content directives.
##
## A `:::card href=...`, each `:::button href=...` of a `:::hero` and a
## standalone `:::button href=...` are links the author wrote, exactly like a
## Markdown `[text](target)`. The Markdown parser resolves an inline link's
## target as it parses (`markdown.normalizeRelativeLink`, given the site's
## content-path resolver), but it keeps a directive's `href` attribute as
## written. Left that way, `href="./syntax.md"` would be served from the
## page's own URL as a path that names no file, and the link check, which
## reads inline links only, would never see it.
##
## `resolveDirectiveLinks` applies the same rule to those links: every
## directive `href` goes through `normalizeRelativeLink` with the same
## resolver the inline links of the page were resolved with, then through
## `routes.contentLinkUrl`, the rule an inline link's rendered `href`
## follows (a relative link to a page renders the page's URL, ending in
## "/"), so a directive link and an inline link to the same target render
## the same URL. It also returns each directive link as an `ikLink`
## `InlineSpan` holding the resolved target before that rule, as an inline
## span does, with the `isRelative` flag the link check filters on, so the
## check reads these links as it reads inline ones. See "Relative Links" in
## specs/features/cross-link-resolution-system.org.
##
## A card's `icon` is an image, not a link, and is left as written (images
## are not part of the link check either).
##
## Pure data, no platform imports, so the module is identical under `nim c`
## and `nim js`: the static build, the link check and the browser mount all
## call it.

import isonim/content/markdown
import ./routes

proc resolveDirectiveLinks*(blocks: var seq[Block]; sourceRelPath: string;
    resolveContentPath: proc(contentRelPath: string): string {.closure.} = nil):
    seq[InlineSpan] =
  ## Rewrites, in place, the `href` of every card, hero button and standalone
  ## button in `blocks` (including those nested in tab panels, block quotes
  ## and footnotes) to the URL it renders with: the target
  ## `normalizeRelativeLink` resolves it to, for a page whose
  ## content-root-relative source path is `sourceRelPath`, through
  ## `contentLinkUrl`. Returns one `ikLink` span per rewritten link, in
  ## document order: its `text` is the card title or button label, its
  ## `href` the resolved target and `isRelative` whether the authored target
  ## was relative. An
  ## empty `href` is left empty and returned as a non-relative span, so it
  ## is never reported.
  ##
  ## Call it once per parse: a resolved target is root-relative, so a second
  ## call leaves the hrefs as they are but reports every link as
  ## non-relative.
  proc resolve(href: var string; text: string; found: var seq[InlineSpan]) =
    let (resolved, relative) = normalizeRelativeLink(href, sourceRelPath, resolveContentPath)
    href = contentLinkUrl(resolved, relative)
    found.add InlineSpan(kind: ikLink, text: text, href: resolved, isRelative: relative)

  for blk in blocks.mitems:
    case blk.kind
    of bkCardGrid:
      for card in blk.cards.mitems:
        resolve(card.href, card.title, result)
    of bkHero:
      for button in blk.heroButtons.mitems:
        resolve(button.href, button.label, result)
    of bkButton:
      resolve(blk.button.href, blk.button.label, result)
    of bkTabs:
      for tab in blk.tabs.mitems:
        result.add resolveDirectiveLinks(tab.blocks, sourceRelPath, resolveContentPath)
    of bkBlockquote:
      result.add resolveDirectiveLinks(blk.quoteBlocks, sourceRelPath, resolveContentPath)
    of bkFootnotes:
      for note in blk.footnotes.mitems:
        result.add resolveDirectiveLinks(note.blocks, sourceRelPath, resolveContentPath)
    else:
      discard

proc resolveDirectiveLinks*(doc: var MarkdownDoc; sourceRelPath: string;
    resolveContentPath: proc(contentRelPath: string): string {.closure.} = nil):
    seq[InlineSpan] =
  ## `resolveDirectiveLinks` over a parsed page's blocks, returning their
  ## links. The page's excerpt, a copy of its leading blocks that a listing
  ## may render, is rewritten the same way; its links are not returned again,
  ## so each authored link is reported once. A heading tree holds no
  ## directive.
  result = resolveDirectiveLinks(doc.blocks, sourceRelPath, resolveContentPath)
  discard resolveDirectiveLinks(doc.excerpt, sourceRelPath, resolveContentPath)
