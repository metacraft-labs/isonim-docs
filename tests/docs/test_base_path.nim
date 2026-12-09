## Tests for base-path (project-subpath) hosting: the `core/base_path`
## helpers and their end-to-end effect through `buildSite`. The default
## (empty `basePath`) must leave every emitted URL root-relative and
## byte-identical; a set `basePath` must prefix every internal root-relative
## URL (page href/src/search-index attr, stylesheet `url(...)`, search-index
## routePaths) while leaving absolute/protocol-relative/fragment URLs alone.

import std/[unittest, os, strutils, tables]
import isonim/testing/mock_dom
import ../../src/core/base_path
import ../../src/core/config
import ../../src/core/markdown_vm
import ../../src/components/markdown_page
import ../../src/components/shell
import ../../src/build_site
import ./helpers/mock_tree

suite "base_path helpers":
  test "normalizeBasePath canonicalizes":
    check normalizeBasePath("") == ""
    check normalizeBasePath("   ") == ""
    check normalizeBasePath("/") == ""
    check normalizeBasePath("isonim-docs") == "/isonim-docs"
    check normalizeBasePath("/isonim-docs") == "/isonim-docs"
    check normalizeBasePath("/isonim-docs/") == "/isonim-docs"

  test "empty base is a strict no-op":
    let s = "<a href=\"/x\"><img src=\"/y\"> url(/z) \"routePath\":\"/w\" href=\"//cdn\""
    check applyBasePathHtml(s, "") == s
    check applyBasePathCss(s, "") == s
    check applyBasePathSearchIndex(s, "") == s

  test "html prefixes only root-relative href/src/data-search-index-url":
    let b = "/base"
    check applyBasePathHtml("<a href=\"/getting-started\">", b) ==
      "<a href=\"/base/getting-started\">"
    check applyBasePathHtml("<img src=\"/assets/x.png\">", b) ==
      "<img src=\"/base/assets/x.png\">"
    check applyBasePathHtml("<div data-search-index-url=\"/search-index.abc.json\">", b) ==
      "<div data-search-index-url=\"/base/search-index.abc.json\">"
    check applyBasePathHtml("<a href=\"/\">home</a>", b) == "<a href=\"/base/\">home</a>"

  test "html leaves absolute / protocol-relative / fragment / relative alone":
    let b = "/base"
    check applyBasePathHtml("<a href=\"https://x.com/y\">", b) == "<a href=\"https://x.com/y\">"
    check applyBasePathHtml("<a href=\"//cdn/y\">", b) == "<a href=\"//cdn/y\">"
    check applyBasePathHtml("<a href=\"#anchor\">", b) == "<a href=\"#anchor\">"
    check applyBasePathHtml("<a href=\"relative/y\">", b) == "<a href=\"relative/y\">"
    # A canonical <link> uses an absolute URL and must not be double-prefixed.
    check applyBasePathHtml("<link rel=\"canonical\" href=\"https://h/isonim-docs/p\">", b) ==
      "<link rel=\"canonical\" href=\"https://h/isonim-docs/p\">"

  test "css prefixes root-relative url() (bare + quoted), not data:/absolute":
    let b = "/base"
    check applyBasePathCss("src: url(/assets/f.woff2)", b) == "src: url(/base/assets/f.woff2)"
    check applyBasePathCss("src: url(\"/assets/f.woff2\")", b) == "src: url(\"/base/assets/f.woff2\")"
    check applyBasePathCss("src: url('/assets/f.woff2')", b) == "src: url('/base/assets/f.woff2')"
    check applyBasePathCss("url(https://x/f)", b) == "url(https://x/f)"
    check applyBasePathCss("url(data:font/woff2;base64,AAAA)", b) == "url(data:font/woff2;base64,AAAA)"

  test "search index prefixes routePath values":
    check applyBasePathSearchIndex("{\"routePath\":\"/guide\",\"title\":\"G\"}", "/base") ==
      "{\"routePath\":\"/base/guide\",\"title\":\"G\"}"

suite "base_path for one URL, as the browser clients use it":
  test "withBasePath prefixes a root-relative URL and nothing else":
    check withBasePath("/guide/x/", "/docs") == "/docs/guide/x/"
    check withBasePath("/", "/docs") == "/docs/"
    check withBasePath("https://x.com/y", "/docs") == "https://x.com/y"
    check withBasePath("//cdn/y", "/docs") == "//cdn/y"
    check withBasePath("#anchor", "/docs") == "#anchor"
    check withBasePath("relative/y", "/docs") == "relative/y"
    check withBasePath("", "/docs") == ""
    # negative control: an empty base changes nothing
    check withBasePath("/guide/x/", "") == "/guide/x/"

  test "pageUrl is the route's URL with the base path in front":
    check pageUrl("/guide/x", "/docs") == "/docs/guide/x/"
    check pageUrl("/", "/docs") == "/docs/"
    check pageUrl("/api/async#effects", "/docs") == "/docs/api/async/#effects"
    check pageUrl("/guide/x", "") == "/guide/x/"
    check pageUrl("/", "") == "/"

  test "stripBasePath turns an address under the base back into route space":
    check stripBasePath("/docs/guide/x/", "/docs") == "/guide/x/"
    check stripBasePath("/docs/", "/docs") == "/"
    check stripBasePath("/docs", "/docs") == "/"
    check stripBasePath("/docs#top", "/docs") == "/#top"
    # a path outside the base, or a longer segment that only starts with it,
    # is not under it and is returned as it is
    check stripBasePath("/pricing/", "/docs") == "/pricing/"
    check stripBasePath("/docsearch/", "/docs") == "/docsearch/"
    check not isUnderBasePath("/docsearch/", "/docs")
    check isUnderBasePath("/docs/x/", "/docs")
    check isUnderBasePath("/anything/", "")
    # negative control: an empty base changes nothing
    check stripBasePath("/docs/guide/x/", "") == "/docs/guide/x/"

suite "base_path through buildSite":
  # The framework's own mini-site fixture + assets (relative to the repo root,
  # which is the CWD when tests run via `nim c -r tests/docs/...`).
  let tmp = getTempDir() / "isonim_docs_basepath_test"

  test "empty basePath keeps asset/nav links root-relative":
    let outDir = tmp / "root"
    removeDir(outDir)
    var cfg = docsConfig()
    check cfg.basePath == ""            # framework default
    discard buildSite(outDir = outDir, cfg = cfg)
    let idx = readFile(outDir / "index.html")
    check "href=\"/assets/" in idx      # stylesheet link is root-relative
    check "/root/" notin idx

  test "set basePath prefixes pages, stylesheet, and search index":
    let outDir = tmp / "sub"
    removeDir(outDir)
    var cfg = docsConfig()
    cfg.basePath = "/isonim-docs"
    cfg.baseUrl = "https://metacraft-labs.github.io/isonim-docs"
    discard buildSite(outDir = outDir, cfg = cfg)
    let idx = readFile(outDir / "index.html")
    check "href=\"/isonim-docs/assets/" in idx   # stylesheet prefixed
    check "href=\"/assets/" notin idx            # NO unprefixed asset link survives
    # canonical stays absolute (carries the subpath via baseUrl), not double-prefixed
    check "https://metacraft-labs.github.io/isonim-docs" in idx
    check "/isonim-docs/isonim-docs" notin idx
    # the hashed search index file exists and its routePaths are prefixed
    var found = false
    for f in walkDirRec(outDir):
      if f.extractFilename.startsWith("search-index.") and f.endsWith(".json"):
        check "\"routePath\":\"/isonim-docs/" in readFile(f)
        found = true
    check found

  test "a page names its base path on <html>, and a root-hosted page does not":
    let rootDir = tmp / "html-root"
    removeDir(rootDir)
    discard buildSite(outDir = rootDir, cfg = docsConfig())
    let rootIdx = readFile(rootDir / "index.html")
    check "<html>" in rootIdx
    check "data-docs-base-path" notin rootIdx
    let subDir = tmp / "html-sub"
    removeDir(subDir)
    var cfg = docsConfig()
    cfg.basePath = "isonim-docs/"   # normalized on the way to the page
    cfg.baseUrl = "https://metacraft-labs.github.io/isonim-docs"
    discard buildSite(outDir = subDir, cfg = cfg)
    for page in [subDir / "index.html", subDir / "guide" / "alpha" / "index.html",
                 subDir / "404.html"]:
      check "<html data-docs-base-path=\"/isonim-docs\">" in readFile(page)

suite "host links in the tree a client renders":
  # The SPA client gives its rendered tree the same base-path pass as the
  # build gives the page, and that pass keeps the URL of an element marked
  # as a host link. So the tree must mark exactly the links the server
  # string marks: here the configured logo link of the minimal frame.
  let blocks = parseMarkdownBlocks("Sign in.")

  proc logoMarked(hostLinks: bool; logoHref: string): bool =
    let r = MockRenderer()
    let root = renderMarkdownPage[MockRenderer, MockNode](r, "Sign In", blocks,
      siteLogo = "/assets/img/logo.svg", logoHref = logoHref, minimal = true,
      hostLinks = hostLinks)
    let a = findWhere(root, proc(n: MockNode): bool =
      n.kind == mnkElement and getAttribute(r, n, "class") == logoLinkClass)
    require a != nil
    check getAttribute(r, a, "href") == (if logoHref.len > 0: logoHref else: "/")
    hostLinkAttr in a.attributes

  proc logoMarkedHtml(hostLinks: bool; logoHref: string): bool =
    hostLinkAttr in renderMinimalMarkdownPageHtml("Sign In", blocks,
      siteLogo = "/assets/img/logo.svg", logoHref = logoHref, hostLinks = hostLinks)

  test "the minimal frame marks a configured logo link as the server string does":
    check logoMarked(true, "/pricing/")
    check logoMarkedHtml(true, "/pricing/")
    # the fallback logo link is the docs root, not the host's
    check not logoMarked(true, "")
    check not logoMarkedHtml(true, "")
    # negative control: a site that marks no host links marks nothing
    check not logoMarked(false, "/pricing/")
    check not logoMarkedHtml(false, "/pricing/")
