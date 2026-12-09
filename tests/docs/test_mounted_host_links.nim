## A site mounted under a host site keeps the host's links as written --
## C-target only.
##
## With `DocsConfig.mountedUnderHost` and a base path, the logo link
## (`logoHref`), the header links (`headerLinks`) and the links inside
## `footerHtml` belong to the host, so the base-path pass must leave their
## `href` as the configuration gives it, while every docs URL (content links,
## sidebar, logo image, stylesheet) still gets the base path. See
## specs/features/seo-and-metadata-generation.org, "Links to the host's own
## pages".
##
## Every build is a real `buildSite` into a real temp directory over real
## Markdown files; the pass is also exercised directly on literal HTML. No
## mocks.

when defined(js):
  {.error: "test_mounted_host_links is a C-target-only suite".}

import std/[unittest, os, strutils, algorithm]
import ../../src/core/base_path
import ../../src/core/config
import ../../src/build_site
import ./helpers/fixture_dir

const hostAttr = "data-docs-host-link"

proc writeFixture(dir: string) =
  writeFixtureFile(dir, "content" / "index.md",
    "---\ndescription: Home.\n---\n# Home\n\nRead [Alpha](guide/alpha.md).")
  writeFixtureFile(dir, "content" / "guide" / "alpha.md",
    "---\norder: 1\ndescription: Alpha.\n---\n# Alpha\n\nBack [home](../index.md).")

proc hostChromeConfig(basePath: string; mounted: bool): DocsConfig =
  result = docsConfig()
  result.siteTitle = "Mounted Docs"
  result.baseUrl = "https://example.com" & basePath
  result.basePath = basePath
  result.mountedUnderHost = mounted
  result.siteLogo = "/assets/logo.svg"
  result.logoHref = "/"
  result.headerLinks = @[(label: "Pricing", href: "/pricing"),
                         (label: "Blog", href: "https://blog.example.com/")]
  result.footerHtml = "Indexes: <a href=\"/llms.txt\">llms.txt</a> and " &
    "<a class=\"foot\" href=\"/about\">about</a>; <abbr title=\"x\">X</abbr>."

proc relFiles(dir: string): seq[string] =
  for f in walkDirRec(dir):
    result.add f.relativePath(dir)
  result.sort()

suite "base-path pass: elements marked as host links keep their URL":
  test "a marked element's href is left as written, an unmarked one is prefixed":
    let b = "/docs"
    check applyBasePathHtml("<a " & hostAttr & " href=\"/pricing\">", b) ==
      "<a " & hostAttr & " href=\"/pricing\">"
    # The attribute may follow the href.
    check applyBasePathHtml("<a class=\"x\" href=\"/\" " & hostAttr & ">", b) ==
      "<a class=\"x\" href=\"/\" " & hostAttr & ">"
    check applyBasePathHtml("<a href=\"/guide\">", b) == "<a href=\"/docs/guide\">"
    # A marked anchor does not shield the next element.
    check applyBasePathHtml("<a " & hostAttr & " href=\"/x\"><img src=\"/logo.svg\"></a>", b) ==
      "<a " & hostAttr & " href=\"/x\"><img src=\"/docs/logo.svg\"></a>"
    # An attribute whose name only starts the same is no marker.
    check applyBasePathHtml("<a " & hostAttr & "s href=\"/x\">", b) ==
      "<a " & hostAttr & "s href=\"/docs/x\">"
    # Text after a tag is not inside it.
    check applyBasePathHtml("<p>" & hostAttr & "</p><a href=\"/x\">", b) ==
      "<p>" & hostAttr & "</p><a href=\"/docs/x\">"

  test "markHostLinks marks every <a> element of a raw HTML fragment and nothing else":
    check markHostLinks("<a href=\"/x\">x</a> <A HREF=\"/y\">y</A> <a>z</a> <abbr>q</abbr> <area href=\"/q\">") ==
      "<a " & hostAttr & " href=\"/x\">x</a> <A " & hostAttr & " HREF=\"/y\">y</A> <a " & hostAttr &
        ">z</a> <abbr>q</abbr> <area href=\"/q\">"
    check markHostLinks("") == ""
    check markHostLinks("no links") == "no links"

suite "DocsConfig.mountedUnderHost -- host links keep the URL the configuration gives (C-target)":
  test "mounted with a base path: logo, header and footer links stay root-relative; docs URLs get the base path":
    withFixtureDir:
      writeFixture(fixtureDir)
      let outDir = fixtureDir / "out"
      check buildSite(outDir = outDir, contentDir = fixtureDir / "content",
                      cfg = hostChromeConfig("/docs", mounted = true)) == 2
      for page in [outDir / "index.html", outDir / "guide" / "alpha" / "index.html"]:
        let html = readFile(page)
        # Host links: as written, and marked.
        check html.contains("<a class=\"docs-logo-link\" href=\"/\" " & hostAttr & ">")
        check html.contains("href=\"/pricing\" " & hostAttr & ">Pricing</a>")
        check html.contains("href=\"https://blog.example.com/\" " & hostAttr & ">Blog</a>")
        check html.contains("<a " & hostAttr & " href=\"/llms.txt\">llms.txt</a>")
        check html.contains("<a " & hostAttr & " class=\"foot\" href=\"/about\">about</a>")
        check html.contains("<abbr title=\"x\">X</abbr>")
        check not html.contains("href=\"/docs/pricing\"")
        check not html.contains("href=\"/docs/llms.txt\"")
        check not html.contains("href=\"/docs/about\"")
        # Docs URLs: prefixed.
        check html.contains("src=\"/docs/assets/logo.svg\"")
        check html.contains("href=\"/docs/guide/alpha/\"")
        check html.contains("rel=\"stylesheet\" href=\"/docs/assets/style.")
      # The content link back to the docs root (`../index.md`) is a docs URL.
      check readFile(outDir / "guide" / "alpha" / "index.html").contains("href=\"/docs/\"")

  test "switch off with a base path: no marker, every root-relative link gets the base path (control)":
    withFixtureDir:
      writeFixture(fixtureDir)
      let outDir = fixtureDir / "out"
      check buildSite(outDir = outDir, contentDir = fixtureDir / "content",
                      cfg = hostChromeConfig("/docs", mounted = false)) == 2
      let html = readFile(outDir / "index.html")
      check not html.contains(hostAttr)
      check html.contains("<a class=\"docs-logo-link\" href=\"/docs/\">")
      check html.contains("href=\"/docs/pricing\">Pricing</a>")
      check html.contains("<a href=\"/docs/llms.txt\">llms.txt</a>")

  test "mounted without a base path: no marker, and the pages are byte-identical to the switch-off build":
    withFixtureDir:
      writeFixture(fixtureDir)
      let outOff = fixtureDir / "off"
      let outOn = fixtureDir / "on"
      check buildSite(outDir = outOff, contentDir = fixtureDir / "content",
                      cfg = hostChromeConfig("", mounted = false)) == 2
      check buildSite(outDir = outOn, contentDir = fixtureDir / "content",
                      cfg = hostChromeConfig("", mounted = true)) == 2
      for f in relFiles(outOn):
        check fileExists(outOff / f)
        check readFile(outOn / f) == readFile(outOff / f)
        if f.endsWith(".html"):
          check not readFile(outOn / f).contains(hostAttr)
