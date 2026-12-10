## A card's `icon` resolves like an inline image's `src` -- dual-target:
## both `nim c -r` and `nim js -r` must pass.
##
## A `:::card icon="img/x.svg"` names an image relative to the page's source
## file, exactly as `![alt](img/x.svg)` does. Written into `<img src>` as
## authored, it would be requested relative to the page's URL, which is not
## the directory of its source (`guide/directives.md` is served at
## `/guide/directives`), so the image would be found only by accident of URL
## shape. The parse the render pipeline uses (`parseMarkdownDocWithPlugins`)
## resolves it with the resolver the page's inline images go through, so a
## card icon and an inline image naming the same file render the same URL.
## Absolute and root-relative icons are left as written. See "Relative
## Links" in specs/features/cross-link-resolution-system.org.
##
## The static build's copy of the file an icon names is covered, with real
## builds, by `test_linked_content_files.nim`.

import std/[unittest, strutils]
import isonim/testing/mock_dom
import ../../src/core/markdown_vm
import ../../src/core/plugin
import ../../src/components/markdown_view
import ./helpers/mock_tree

const
  pagePath = "guide/directives.md"
  iconPage = ":::cards\n" &
    ":::card title=\"Start\" icon=\"img/x.svg\" href=\"https://example.com/start\"\n" &
    "First steps.\n" &
    ":::\n\n" &
    "![the same image](img/x.svg)\n"

proc parsePage(body: string): MarkdownDoc =
  parseMarkdownDocWithPlugins(PluginHost(), body, pagePath)

proc firstCard(blocks: seq[Block]): CardItem =
  for blk in blocks:
    if blk.kind == bkCardGrid: return blk.cards[0]
  doAssert false, "no card grid in the page"

proc inlineImageSrc(blocks: seq[Block]): string =
  for blk in blocks:
    if blk.kind == bkFigure: return blk.figureImage.href
    if blk.kind == bkParagraph:
      for span in blk.spans:
        if span.kind == ikImage: return span.href
  doAssert false, "no inline image in the page"

suite "a card icon resolves like an inline image (Tier 1, dual-target)":
  test "a relative icon on guide/directives.md resolves against the source's directory":
    let doc = parsePage(iconPage)
    check firstCard(doc.blocks).icon == "/guide/img/x.svg"

  test "the icon and an inline image naming the same file resolve to the same URL":
    let doc = parsePage(iconPage)
    check firstCard(doc.blocks).icon == inlineImageSrc(doc.blocks)

  test "a climb above the source's directory and ./ resolve as an image's do":
    let doc = parsePage(":::cards\n:::card title=\"Up\" icon=\"../assets/up.svg\" href=\"/a\"\n" &
      ":::card title=\"Here\" icon=\"./here.svg?v=2#i\" href=\"/b\"\n:::")
    let cards = doc.blocks[0].cards
    check cards[0].icon == "/assets/up.svg"
    check cards[1].icon == "/guide/here.svg?v=2#i"

  test "absolute, protocol-relative and root-relative icons are left as written":
    let doc = parsePage(":::cards\n" &
      ":::card title=\"A\" icon=\"https://cdn.example.com/a.svg\" href=\"/a\"\n" &
      ":::card title=\"B\" icon=\"//cdn.example.com/b.svg\" href=\"/b\"\n" &
      ":::card title=\"C\" icon=\"/img/c.svg\" href=\"/c\"\n" &
      ":::card title=\"D\" href=\"/d\"\n:::")
    let cards = doc.blocks[0].cards
    check cards[0].icon == "https://cdn.example.com/a.svg"
    check cards[1].icon == "//cdn.example.com/b.svg"
    check cards[2].icon == "/img/c.svg"
    check cards[3].icon == ""

  test "a card nested in a tab panel resolves too":
    let doc = parsePage(":::tabs\n@tab One\n:::cards\n" &
      ":::card title=\"T\" icon=\"img/t.svg\" href=\"/t\"\n:::\n:::")
    require doc.blocks[0].kind == bkTabs
    check firstCard(doc.blocks[0].tabs[0].blocks).icon == "/guide/img/t.svg"

  test "the page excerpt a listing renders carries the resolved icon":
    let doc = parsePage(iconPage & "\n<!--more-->\n\nThe rest of the page.\n")
    require doc.excerpt.len > 0
    check firstCard(doc.excerpt).icon == "/guide/img/x.svg"

suite "a card icon renders the resolved URL (Tier 2, dual-target)":
  test "the SSR string names the resolved icon, not the authored path":
    let html = renderMarkdownBodyHtml(parsePage(iconPage).blocks)
    check html.contains("<img src=\"/guide/img/x.svg\" alt=\"\" />")
    check not html.contains("src=\"img/x.svg\"")

  test "the browser tree names the resolved icon, not the authored path":
    let r = MockRenderer()
    let root = renderMarkdownBody[MockRenderer, MockNode](r, parsePage(iconPage).blocks)
    let card = findWhere(root, proc(n: MockNode): bool =
      n.kind == mnkElement and getAttribute(r, n, "class") == cardClass)
    require card != nil
    let img = findByTag(card, "img")
    require img != nil
    check getAttribute(r, img, "src") == "/guide/img/x.svg"
