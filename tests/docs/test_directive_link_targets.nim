## Card, hero and button links follow the relative-link rule -- C-target only
## (it renders and checks a real content directory).
##
## A `:::card href=...`, a `:::hero` button's `href=...` and a standalone
## `:::button href=...` are links the author wrote, exactly like a Markdown
## `[text](target)` in a paragraph. So they are resolved the same way: a
## relative target that names a page source renders as that page's URL, a
## relative target that names a file renders as the file's path from the site
## root, and a relative target that names nothing is reported by the link
## check and fails the build. Absolute, root-relative and fragment targets are
## left as written and are not checked. See
## specs/features/cross-link-resolution-system.org, "Relative Links".
##
## The expected URL is taken from a paragraph link to the same target on the
## same page, rendered by the same build, so these checks state "a directive
## link renders as a paragraph link does" rather than restating the URL
## format, which is not this suite's subject.
##
## A site built under a base path, mounted under a host site, prefixes a
## card or button link with the base path exactly as it prefixes a paragraph
## link, because both are root-relative once resolved.
##
## Every check renders with `renderRoute`, builds with `buildSite` or runs
## `checkContentGraph` / `validateContentGraph` over real Markdown and real
## files in a real temp directory. No mocks.

when defined(js):
  {.error: "test_directive_link_targets is a C-target-only suite".}

import std/[unittest, os, strutils, algorithm]
import ../../src/ssr
import ../../src/build_site
import ../../src/core/routes
import ../../src/core/references
import ../../src/core/config
import ./helpers/fixture_dir

proc hrefOf(html, marker: string): string =
  ## The `href` value of the first element whose opening tag starts with
  ## `marker` (for example `<a class="docs-md-card"`), or "" when there is
  ## none.
  let at = html.find(marker)
  if at < 0: return ""
  let hrefAt = html.find("href=\"", at)
  let tagEnd = html.find('>', at)
  if hrefAt < 0 or (tagEnd >= 0 and hrefAt > tagEnd): return ""
  let valueStart = hrefAt + "href=\"".len
  html[valueStart ..< html.find('"', valueStart)]

proc paragraphHref(html, text: string): string =
  ## The `href` of the paragraph link whose text is `text`.
  let at = html.find(">" & text & "</a>")
  if at < 0: return ""
  let open = html.rfind("<a ", last = at)
  hrefOf(html[open .. at], "<a ")

const directivesPage = """---
description: Directives.
---
# Directives

Read [the paragraph link](./syntax.md), [its section](./syntax.md#usage)
and [the paragraph file](../downloads/sample.zip).

:::hero title="Welcome" subtitle="Start here"
:::button href="./syntax.md" variant="primary"
Hero start
:::button href="https://example.com/x" variant="secondary"
Hero external
:::

:::cards
:::card title="Syntax card" href="./syntax.md#usage"
To the syntax guide.
:::card title="File card" href="../downloads/sample.zip"
A download.
:::card title="Absolute card" href="/support"
Served by the host.
:::

:::button href="syntax.md"
Standalone button
:::

:::tabs
@tab First
:::cards
:::card title="Tabbed card" href="./syntax.md"
Inside a tab.
:::
:::
"""

proc writeSite(dir: string) =
  writeFixtureFile(dir, "index.md", "---\ndescription: Home.\n---\n# Home\n\nWelcome.")
  writeFixtureFile(dir, "guide" / "syntax.md",
    "---\ndescription: Syntax.\n---\n# Syntax\n\n## Usage\n\nBody.")
  writeFixtureFile(dir, "guide" / "directives.md", directivesPage)
  writeFixtureFile(dir, "downloads" / "sample.zip", "zip bytes")

proc issueLines(issues: seq[ReferenceIssue]): seq[string] =
  for issue in issues:
    result.add formatReferenceIssue(issue)
  result.sort()

suite "card, hero and button links render as the URL a paragraph link renders":
  test "a card, a hero button and a standalone button to a sibling page render the page URL":
    withFixtureDir:
      writeSite(fixtureDir)
      let manifest = buildManifestFromContent(fixtureDir)
      let (status, html) = renderRoute("/guide/directives", fixtureDir, manifest)
      check status == 200
      let pageUrl = paragraphHref(html, "the paragraph link")
      let sectionUrl = paragraphHref(html, "its section")
      let fileUrl = paragraphHref(html, "the paragraph file")
      # Controls: the paragraph links themselves resolved, so the comparison
      # below compares against a page URL, not against an empty string.
      check pageUrl.len > 0 and not pageUrl.endsWith(".md")
      check sectionUrl == pageUrl & "#usage"
      check fileUrl.len > 0 and fileUrl.startsWith("/")
      check hrefOf(html, "<a class=\"docs-md-button\"") == pageUrl
      check hrefOf(html, "<a class=\"docs-md-card\"") == sectionUrl
      check hrefOf(html, "<a class=\"docs-md-card\" href=\"" & fileUrl & "\"") == fileUrl
      let standaloneAt = html.find(">Standalone button</a>")
      check standaloneAt > 0
      check hrefOf(html[html.rfind("<a ", last = standaloneAt) .. standaloneAt], "<a ") == pageUrl
      let tabbedAt = html.find("Tabbed card")
      check tabbedAt > 0
      check hrefOf(html[html.rfind("<a ", last = tabbedAt) .. tabbedAt], "<a ") == pageUrl
      # No directive link keeps the authored page source.
      check ".md\"" notin html
      check ".md#" notin html

  test "absolute, root-relative and external directive links are left as written":
    withFixtureDir:
      writeSite(fixtureDir)
      let manifest = buildManifestFromContent(fixtureDir)
      let (status, html) = renderRoute("/guide/directives", fixtureDir, manifest)
      check status == 200
      check html.contains("href=\"https://example.com/x\"")
      check html.contains("href=\"/support\"")

  test "a static build copies a file a card links to, at the path the card names":
    withFixtureDir:
      writeSite(fixtureDir / "content")
      # Only a card links the file: no paragraph link to it.
      writeFixtureFile(fixtureDir / "content", "guide" / "directives.md",
        directivesPage.replace("and [the paragraph file](../downloads/sample.zip)", ""))
      let outDir = fixtureDir / "public"
      discard buildSite(outDir = outDir, contentDir = fixtureDir / "content")
      let html = readFile(outDir / "guide" / "directives" / "index.html")
      let cardAt = html.find("File card")
      check cardAt > 0
      let href = hrefOf(html[html.rfind("<a ", last = cardAt) .. cardAt], "<a ")
      check href.startsWith("/")
      check fileExists(outDir / href[1 .. ^1])

  test "under a base path, on a mounted site, directive links carry the prefix a paragraph link carries":
    withFixtureDir:
      writeSite(fixtureDir / "content")
      var cfg = docsConfig()
      cfg.baseUrl = "https://example.com/docs"
      cfg.basePath = "/docs"
      cfg.mountedUnderHost = true
      let outDir = fixtureDir / "public"
      discard buildSite(outDir = outDir, contentDir = fixtureDir / "content", cfg = cfg)
      let html = readFile(outDir / "guide" / "directives" / "index.html")
      let pageUrl = paragraphHref(html, "the paragraph link")
      let sectionUrl = paragraphHref(html, "its section")
      let fileUrl = paragraphHref(html, "the paragraph file")
      # Controls: the paragraph links carry the base path, so an equal
      # directive link carries it too.
      check pageUrl.startsWith("/docs/") and not pageUrl.endsWith(".md")
      check sectionUrl == pageUrl & "#usage"
      check fileUrl.startsWith("/docs/")
      check hrefOf(html, "<a class=\"docs-md-button\"") == pageUrl
      check hrefOf(html, "<a class=\"docs-md-card\"") == sectionUrl
      let fileCardAt = html.find("File card")
      check fileCardAt > 0
      check hrefOf(html[html.rfind("<a ", last = fileCardAt) .. fileCardAt], "<a ") == fileUrl
      let standaloneAt = html.find(">Standalone button</a>")
      check standaloneAt > 0
      check hrefOf(html[html.rfind("<a ", last = standaloneAt) .. standaloneAt], "<a ") == pageUrl
      # The root-relative card link is prefixed once, not twice.
      check html.contains("href=\"/docs/support\"")
      check "/docs/docs/" notin html
      check fileExists(outDir / fileUrl["/docs/".len .. ^1])

suite "the link check reports a directive link that names nothing, as it does a paragraph link":
  test "a card, a hero button and a standalone button to a missing page are each reported like a paragraph link":
    withFixtureDir:
      writeFixtureFile(fixtureDir, "index.md", "---\ndescription: Home.\n---\n# Home\n\nWelcome.")
      writeFixtureFile(fixtureDir, "guide" / "paragraph.md",
        "---\ndescription: P.\n---\n# P\n\nSee [the missing page](./missing.md).")
      writeFixtureFile(fixtureDir, "guide" / "card.md",
        "---\ndescription: C.\n---\n# C\n\n:::cards\n:::card title=\"Missing\" href=\"./missing.md\"\nGone.\n:::")
      writeFixtureFile(fixtureDir, "guide" / "hero.md",
        "---\ndescription: H.\n---\n# H\n\n:::hero title=\"H\"\n:::button href=\"./missing.md\"\nGo\n:::")
      writeFixtureFile(fixtureDir, "guide" / "button.md",
        "---\ndescription: B.\n---\n# B\n\n:::button href=\"./missing.md\"\nGo\n:::")
      writeFixtureFile(fixtureDir, "guide" / "file.md",
        "---\ndescription: F.\n---\n# F\n\n:::cards\n:::card title=\"Gone\" href=\"./gone.zip\"\nGone.\n:::")
      let issues = issueLines(checkContentGraph(fixtureDir, buildManifestFromContent(fixtureDir)))
      var paragraphLine = ""
      for line in issues:
        if line.startsWith("guide/paragraph.md:"): paragraphLine = line
      # Control: the paragraph link is reported, so there is a report to match.
      check paragraphLine.len > 0
      let report = paragraphLine["guide/paragraph.md".len .. ^1]
      check issues == sorted(@[
        "guide/button.md" & report,
        "guide/card.md" & report,
        "guide/file.md:4: broken reference to \"/guide/gone.zip\" " &
          "(no page or file in the content root serves this target)",
        "guide/hero.md" & report,
        paragraphLine,
      ])

  test "validateContentGraph fails the build when the only broken link is a card's":
    withFixtureDir:
      writeFixtureFile(fixtureDir, "index.md",
        "---\ndescription: Home.\n---\n# Home\n\n:::cards\n:::card title=\"Next\" href=\"guide/next.md\"\nOn.\n:::")
      expect BrokenReferenceError:
        validateContentGraph(fixtureDir, buildManifestFromContent(fixtureDir))
      # Control: with the page in place, the same content passes.
      writeFixtureFile(fixtureDir, "guide" / "next.md", "---\ndescription: Next.\n---\n# Next\n\nBody.")
      validateContentGraph(fixtureDir, buildManifestFromContent(fixtureDir))

  test "a card link to a missing section of an existing page is reported":
    withFixtureDir:
      writeSite(fixtureDir)
      writeFixtureFile(fixtureDir, "guide" / "directives.md",
        "---\ndescription: D.\n---\n# D\n\n:::cards\n:::card title=\"S\" href=\"./syntax.md#nowhere\"\nX.\n:::")
      let issues = checkContentGraph(fixtureDir, buildManifestFromContent(fixtureDir))
      check issues.len == 1
      if issues.len == 1:
        check issues[0].kind == riUnknownAnchor
        check issues[0].sourcePath == "guide/directives.md"
