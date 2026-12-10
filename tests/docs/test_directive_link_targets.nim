## Card, hero and button links follow the relative-link rule -- C-target only
## (it builds and checks real content directories).
##
## A `:::card`, a `:::hero` action button and a `:::button` each carry an
## `href` the author wrote. Like a relative link in a paragraph, a relative
## one names a page source or route (rendered as that page's URL) or a file
## of the content directory, and the link check reports one that names
## nothing. See specs/features/cross-link-resolution-system.org, "Relative
## Links".
##
## Every build is a real `buildSite` into a real temp directory; every check
## runs `checkContentGraph` / `validateContentGraph` over real Markdown and
## real files. No mocks.

when defined(js):
  {.error: "test_directive_link_targets is a C-target-only suite".}

import std/[unittest, os, strutils, algorithm]
import isonim/content/markdown
import ../../src/core/routes
import ../../src/core/references
import ../../src/core/plugin
import ../../src/build_site
import ./helpers/fixture_dir

proc ratingPlugin(): Plugin =
  ## The content-site fixture's `:::rating N` directive, as
  ## tests/build_golden_sites.nim registers it.
  result.name = "golden-fixture"
  let rating = proc(args, body: string): seq[Block] =
    let n = try: args.strip().parseInt() except ValueError: 0
    @[Block(kind: bkParagraph,
      spans: @[InlineSpan(kind: ikText, text: "Rated " & "*".repeat(n))])]
  result.directives = @[DirectiveRegistration(name: "rating", render: rating)]

proc anchorTags(html, class: string): seq[string] =
  ## Every `<a class="<class>" ...>` start tag in `html`, in order.
  let marker = "<a class=\"" & class & "\""
  var i = html.find(marker)
  while i >= 0:
    let close = html.find('>', i)
    result.add html[i .. close]
    i = html.find(marker, close)

proc issueLines(issues: seq[ReferenceIssue]): seq[string] =
  for issue in issues:
    result.add formatReferenceIssue(issue)
  result.sort()

const directivePage =
  "---\ndescription: Start.\n---\n# Start\n\n" &
  ":::hero title=\"Welcome\"\n" &
  ":::button href=\"intro.md#setup\" variant=\"primary\"\nRead\n" &
  ":::button href=\"missing-hero.md\" variant=\"secondary\"\nGone\n:::\n\n" &
  ":::cards\n" &
  ":::card title=\"Intro\" href=\"./intro.md\"\nBegin.\n" &
  ":::card title=\"Sample\" href=\"../downloads/sample.zip\"\nGet it.\n" &
  ":::card title=\"Gone\" href=\"./missing-card.md\"\nNothing here.\n" &
  ":::card title=\"Lost file\" href=\"lost.pdf\"\nNothing here either.\n" &
  ":::card title=\"Elsewhere\" href=\"https://example.com/ref\"\nOff site.\n:::\n\n" &
  ":::button href=\"../index.md\"\nHome\n:::\n\n" &
  ":::button href=\"no-such-route/\"\nNowhere\n:::\n"

proc writeFixture(dir: string) =
  writeFixtureFile(dir, "content" / "index.md",
    "---\ndescription: Home.\n---\n# Home\n\nRead [the guide](guide/start.md).")
  writeFixtureFile(dir, "content" / "guide" / "start.md", directivePage)
  writeFixtureFile(dir, "content" / "guide" / "intro.md",
    "---\ndescription: Intro.\n---\n# Intro\n\n## Setup\n\nBody.")
  writeFixtureFile(dir, "content" / "downloads" / "sample.zip", "zip bytes")

suite "card, hero and button links render as the page URL they name":
  test "the content-site fixture's cards and buttons link /guide/syntax, not ./syntax.md":
    withFixtureDir:
      let outDir = fixtureDir / "site"
      discard buildSite(outDir = outDir, contentDir = "tests/fixtures/content-site",
                        host = newPluginHost(ratingPlugin()))
      let html = readFile(outDir / "guide" / "directives" / "index.html")
      check anchorTags(html, "docs-md-card") == @[
        "<a class=\"docs-md-card\" href=\"/guide/syntax\">",
        "<a class=\"docs-md-card\" href=\"https://example.com/ref\">",
      ]
      check anchorTags(html, "docs-md-card docs-md-card--compact") == @[
        "<a class=\"docs-md-card docs-md-card--compact\" href=\"/guide/syntax\">",
      ]
      check anchorTags(html, "docs-md-button") == @[
        "<a class=\"docs-md-button\" href=\"/guide/syntax#code-blocks\">",
        "<a class=\"docs-md-button\" href=\"/guide/syntax\">",
      ]
      check anchorTags(html, "docs-md-button docs-md-button-secondary") == @[
        "<a class=\"docs-md-button docs-md-button-secondary\" href=\"https://example.com\">",
      ]
      check html.count(".md\"") == 0

  test "a page's directive links resolve as its paragraph links do":
    withFixtureDir:
      writeFixture(fixtureDir)
      let contentDir = fixtureDir / "content"
      let manifest = buildManifestFromContent(contentDir)
      let doc = parseMarkdownDocWithPlugins(PluginHost(), directivePage,
        "guide/start.md", makeContentPathResolver(manifest))
      var hrefs: seq[string]
      for blk in doc.blocks:
        case blk.kind
        of bkHero:
          for b in blk.heroButtons: hrefs.add b.href
        of bkCardGrid:
          for c in blk.cards: hrefs.add c.href
        of bkButton: hrefs.add blk.button.href
        else: discard
      check hrefs == @["/guide/intro#setup", "/guide/missing-hero",
        "/guide/intro", "/downloads/sample.zip", "/guide/missing-card",
        "/guide/lost.pdf", "https://example.com/ref", "/", "/guide/no-such-route"]

suite "link check: card, hero and button links that name nothing":
  test "each one is reported with file, line and target; the rest pass":
    withFixtureDir:
      writeFixture(fixtureDir)
      let contentDir = fixtureDir / "content"
      let issues = checkContentGraph(contentDir, buildManifestFromContent(contentDir))
      check issueLines(issues) == @[
        "guide/start.md:4: broken reference to \"/guide/lost.pdf\" " &
          "(no page or file in the content root serves this target)",
        "guide/start.md:4: broken reference to \"/guide/missing-card\" " &
          "(no known route serves this target)",
        "guide/start.md:4: broken reference to \"/guide/missing-hero\" " &
          "(no known route serves this target)",
        "guide/start.md:4: broken reference to \"/guide/no-such-route\" " &
          "(no known route serves this target)",
      ]

  test "validateContentGraph fails the build when the only broken link is a card's":
    withFixtureDir:
      writeFixtureFile(fixtureDir, "content" / "index.md",
        "---\ndescription: Home.\n---\n# Home\n\n" &
        ":::cards\n:::card title=\"Syntax\" href=\"./syntax.md\"\nRead.\n:::\n")
      let contentDir = fixtureDir / "content"
      expect BrokenReferenceError:
        validateContentGraph(contentDir, buildManifestFromContent(contentDir))
      # Control: with the page in place, the same card passes.
      writeFixtureFile(fixtureDir, "content" / "syntax.md",
        "---\ndescription: Syntax.\n---\n# Syntax\n\nBody.")
      validateContentGraph(contentDir, buildManifestFromContent(contentDir))

  test "a file a card links is a linked content file the build copies":
    withFixtureDir:
      writeFixture(fixtureDir)
      let contentDir = fixtureDir / "content"
      check linkedContentFiles(contentDir, buildManifestFromContent(contentDir)) ==
        @["downloads/sample.zip"]
