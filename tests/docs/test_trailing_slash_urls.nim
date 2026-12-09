## Every page URL a static build emits ends in "/" -- C-target only.
##
## `buildSite` writes each page at `<route>/index.html`, and a static host
## answers the route without its trailing slash with a redirect to the route
## with it. So the build names every page by its URL, the route followed by
## "/": in the sidebar, breadcrumbs and previous/next links, in links
## rewritten from `.md` sources (with an anchor after the slash), in the
## canonical link, `og:url` and JSON-LD, in the sitemap and the URLs returned
## to a host through `rootFiles`, in `llms-full.txt`, in the search index, and
## behind a base path. The route itself stays slashless inside the framework,
## the root stays "/", files keep their own names, and the matcher still
## answers both forms. See "Route Identity and Page URLs" in
## specs/features/routing-and-state-management.org.
##
## Every build is a real `buildSite` into a real temp directory over real
## Markdown files. Nothing is mocked: the checks read the files the build
## wrote.

when defined(js):
  {.error: "test_trailing_slash_urls is a C-target-only suite".}

import std/[unittest, os, strutils, json]
import ../../src/core/config
import ../../src/core/routes
import ../../src/ssr
import ../../src/build_site
import ./helpers/fixture_dir

proc writeFixture(dir: string) =
  ## A home page, a section with an index page and two pages, and a second
  ## section. `alpha` links to `beta`'s anchor and to `async`'s anchor through
  ## their `.md` sources, and to a file. `beta` was renamed from `/old-beta`.
  writeFixtureFile(dir, "content" / "index.md",
    "---\ndescription: Home.\n---\n# Home\n\nSee [alpha](./guide/alpha.md).")
  writeFixtureFile(dir, "content" / "guide" / "index.md",
    "---\norder: 0\ndescription: Guide.\n---\n# Guide\n\nThe guide.")
  writeFixtureFile(dir, "content" / "guide" / "alpha.md",
    "---\norder: 1\ndescription: Alpha.\n---\n# Alpha\n\n" &
    "Read [beta's second part](./beta.md#second), " &
    "[effects](../api/async.md#effects) and [the diagram](./diagram.svg).")
  writeFixtureFile(dir, "content" / "guide" / "beta.md",
    "---\norder: 2\ndescription: Beta.\naliases: /old-beta\n---\n# Beta\n\n" &
    "Intro.\n\n## Second\n\nMore.")
  writeFixtureFile(dir, "content" / "guide" / "diagram.svg",
    "<svg xmlns=\"http://www.w3.org/2000/svg\"/>")
  writeFixtureFile(dir, "content" / "api" / "async.md",
    "---\ndescription: Async.\n---\n# Async\n\n## Effects\n\nBody.")

const pageRoutes = ["/", "/api/async", "/guide", "/guide/alpha", "/guide/beta"]
  ## The routes in the manifest's order: by section, then front-matter order.

proc siteConfig(baseUrl = "https://example.com"; basePath = "";
                mounted = false): DocsConfig =
  result = docsConfig()
  result.siteTitle = "Slash Docs"
  result.baseUrl = baseUrl
  result.basePath = basePath
  result.mountedUnderHost = mounted
  result.emitLlmsTxt = true

proc build(dir: string; cfg: DocsConfig; outName = "out";
           rootFiles: ref HostRootFiles = nil): string =
  result = dir / outName
  doAssert buildSite(outDir = result, contentDir = dir / "content",
                     assetsDir = dir / "no-assets", cfg = cfg,
                     rootFiles = rootFiles) == pageRoutes.len

proc pageFile(outDir, route: string): string =
  if route == "/": outDir / "index.html"
  else: outDir / route[1 .. ^1] / "index.html"

proc attrValues(html, attr: string): seq[string] =
  ## Every value of `attr="..."` in `html`, in document order.
  let marker = attr & "=\""
  var i = html.find(marker)
  while i >= 0:
    let start = i + marker.len
    let stop = html.find('"', start)
    result.add html[start ..< stop]
    i = html.find(marker, stop)

proc between(s, a, b: string): seq[string] =
  ## Every substring of `s` between an `a` and the next `b`.
  var i = s.find(a)
  while i >= 0:
    let start = i + a.len
    let stop = s.find(b, start)
    result.add s[start ..< stop]
    i = s.find(a, stop)

proc pathPart(url: string): string =
  ## The path of a root-relative or absolute URL, without `?query` or
  ## `#fragment`.
  var u = url
  let scheme = u.find("://")
  if scheme >= 0:
    let slash = u.find('/', scheme + 3)
    u = if slash >= 0: u[slash .. ^1] else: "/"
  for c in ['#', '?']:
    let k = u.find(c)
    if k >= 0: u = u[0 ..< k]
  u

proc isSiteUrl(url: string): bool =
  (url.len > 0 and url[0] == '/' and (url.len == 1 or url[1] != '/')) or
    url.startsWith("https://example.com")

proc pageLinksMissingSlash(html: string): seq[string] =
  ## The in-site `href`s of `html` that name a page (no file extension on the
  ## last segment) and do not end in "/" before their `?query`/`#fragment`.
  for href in attrValues(html, "href"):
    if not isSiteUrl(href): continue
    let p = pathPart(href)
    if isPageRoutePath(p) and not p.endsWith("/"):
      result.add href

proc searchIndexRoutes(outDir: string): seq[string] =
  for kind, path in walkDir(outDir):
    let name = path.extractFilename
    if name.startsWith("search-index.") and name.endsWith(".json"):
      for e in parseJson(readFile(path))["entries"]:
        result.add e["routePath"].getStr

suite "a static build names every page by its URL, the route followed by / (C-target)":
  test "sidebar, breadcrumb, previous/next and content links end in /, with the anchor after the slash":
    withFixtureDir:
      writeFixture(fixtureDir)
      let outDir = build(fixtureDir, siteConfig())
      let alpha = readFile(pageFile(outDir, "/guide/alpha"))
      # Sidebar (and next: beta follows alpha in the reading order).
      check alpha.contains("href=\"/guide/beta/\"")
      check alpha.contains("href=\"/api/async/\"")
      # Breadcrumbs: Home, then the section's index page.
      check alpha.contains("<a href=\"/guide/\">")
      check alpha.contains("<a href=\"/\">Home</a>")
      # Previous page is the guide's index page.
      check alpha.contains("class=\"docs-nav-prev\" href=\"/guide/\"")
      check alpha.contains("class=\"docs-nav-next\" href=\"/guide/beta/\"")
      # Links rewritten from `.md` sources, anchors after the slash.
      check alpha.contains("href=\"/guide/beta/#second\"")
      check alpha.contains("href=\"/api/async/#effects\"")
      check readFile(pageFile(outDir, "/")).contains("href=\"/guide/alpha/\"")
      # Not a single in-site page link without its slash, on any page.
      for route in pageRoutes:
        check pageLinksMissingSlash(readFile(pageFile(outDir, route))).len == 0
      check pageLinksMissingSlash(readFile(outDir / "404.html")).len == 0

  test "canonical, og:url and JSON-LD URLs end in /":
    withFixtureDir:
      writeFixture(fixtureDir)
      let outDir = build(fixtureDir, siteConfig())
      let alpha = readFile(pageFile(outDir, "/guide/alpha"))
      check alpha.contains("<link rel=\"canonical\" href=\"https://example.com/guide/alpha/\" />")
      check alpha.contains("<meta property=\"og:url\" content=\"https://example.com/guide/alpha/\" />")
      check alpha.contains("\"url\":\"https://example.com/guide/alpha/\"")
      let home = readFile(pageFile(outDir, "/"))
      check home.contains("<link rel=\"canonical\" href=\"https://example.com/\" />")
      check home.contains("<meta property=\"og:url\" content=\"https://example.com/\" />")

  test "without a base URL the root-relative canonical and og:url end in / too":
    withFixtureDir:
      writeFixture(fixtureDir)
      let outDir = build(fixtureDir, siteConfig(baseUrl = ""))
      let alpha = readFile(pageFile(outDir, "/guide/alpha"))
      check alpha.contains("<link rel=\"canonical\" href=\"/guide/alpha/\" />")
      check alpha.contains("<meta property=\"og:url\" content=\"/guide/alpha/\" />")
      check alpha.contains("\"url\":\"/guide/alpha/\"")

  test "every sitemap <loc> ends in /, and so do the llms-full.txt page URLs":
    withFixtureDir:
      writeFixture(fixtureDir)
      let outDir = build(fixtureDir, siteConfig())
      let locs = between(readFile(outDir / "sitemap.xml"), "<loc>", "</loc>")
      check locs == @["https://example.com/", "https://example.com/api/async/",
                      "https://example.com/guide/", "https://example.com/guide/alpha/",
                      "https://example.com/guide/beta/"]
      let full = readFile(outDir / "llms-full.txt")
      check full.contains("URL: https://example.com/guide/alpha/\n")
      check full.contains("URL: https://example.com/\n")
      for url in between(full, "URL: ", "\n"):
        check url.endsWith("/")

  test "every search index routePath ends in /":
    withFixtureDir:
      writeFixture(fixtureDir)
      let outDir = build(fixtureDir, siteConfig())
      let routes = searchIndexRoutes(outDir)
      check routes.len == pageRoutes.len
      check "/" in routes
      check "/guide/alpha/" in routes
      for r in routes:
        check r.endsWith("/")

  test "an alias redirect page links its target's URL":
    withFixtureDir:
      writeFixture(fixtureDir)
      let contentDir = fixtureDir / "content"
      let (status, html) = renderRoute("/old-beta", contentDir,
                                       buildManifestFromContent(contentDir), siteConfig())
      check status == 301
      check html.contains("href=\"/guide/beta/\">/guide/beta/</a>")

suite "a base path goes in front of the URL (C-target)":
  test "the root is the base path followed by /, a page is linked at <base>/<route>/":
    withFixtureDir:
      writeFixture(fixtureDir)
      let outDir = build(fixtureDir, siteConfig(baseUrl = "https://example.com/docs",
                                                basePath = "/docs"))
      let alpha = readFile(pageFile(outDir, "/guide/alpha"))
      check alpha.contains("<a href=\"/docs/\">Home</a>")
      check alpha.contains("href=\"/docs/guide/beta/\"")
      check alpha.contains("<a href=\"/docs/guide/\">")
      check alpha.contains("href=\"/docs/guide/beta/#second\"")
      check alpha.contains("href=\"/docs/api/async/#effects\"")
      check alpha.contains("<link rel=\"canonical\" href=\"https://example.com/docs/guide/alpha/\" />")
      for route in pageRoutes:
        check pageLinksMissingSlash(readFile(pageFile(outDir, route))).len == 0
      let locs = between(readFile(outDir / "sitemap.xml"), "<loc>", "</loc>")
      check locs[0] == "https://example.com/docs/"
      for loc in locs:
        check loc.endsWith("/")
      let routes = searchIndexRoutes(outDir)
      check "/docs/" in routes
      check "/docs/guide/alpha/" in routes
      for r in routes:
        check r.endsWith("/")

  test "with a base path and no base URL the root-relative canonical carries both":
    withFixtureDir:
      writeFixture(fixtureDir)
      let outDir = build(fixtureDir, siteConfig(baseUrl = "", basePath = "/docs"))
      let alpha = readFile(pageFile(outDir, "/guide/alpha"))
      check alpha.contains("<link rel=\"canonical\" href=\"/docs/guide/alpha/\" />")
      let home = readFile(pageFile(outDir, "/"))
      check home.contains("<link rel=\"canonical\" href=\"/docs/\" />")

suite "a site mounted under a host returns URLs that end in / (C-target)":
  test "rootFiles.pageUrls and the returned llms-full.txt name every page by its URL":
    withFixtureDir:
      writeFixture(fixtureDir)
      let files = new(HostRootFiles)
      let outDir = build(fixtureDir, siteConfig(baseUrl = "https://example.com/docs",
                                                basePath = "/docs", mounted = true),
                         rootFiles = files)
      check not fileExists(outDir / "sitemap.xml")
      check files.pageUrls == @["https://example.com/docs/",
                                "https://example.com/docs/api/async/",
                                "https://example.com/docs/guide/",
                                "https://example.com/docs/guide/alpha/",
                                "https://example.com/docs/guide/beta/"]
      check files.llmsFullTxt.contains("URL: https://example.com/docs/guide/alpha/\n")
      let alpha = readFile(pageFile(outDir, "/guide/alpha"))
      check alpha.contains("href=\"/docs/guide/beta/\"")
      check pageLinksMissingSlash(alpha).len == 0

  test "without a base path the returned URLs are the sitemap the switch-off build writes":
    withFixtureDir:
      writeFixture(fixtureDir)
      let files = new(HostRootFiles)
      discard build(fixtureDir, siteConfig(mounted = true), outName = "on", rootFiles = files)
      let offDir = build(fixtureDir, siteConfig(), outName = "off")
      check files.pageUrls == between(readFile(offDir / "sitemap.xml"), "<loc>", "</loc>")
      for url in files.pageUrls:
        check url.endsWith("/")

suite "negative control: the root, files and route identity keep their form (C-target)":
  test "the root is /, assets, .md mirrors, the search index, linked files and 404.html gain no slash":
    withFixtureDir:
      writeFixture(fixtureDir)
      let outDir = build(fixtureDir, siteConfig())
      let alpha = readFile(pageFile(outDir, "/guide/alpha"))
      check alpha.contains("<a href=\"/\">Home</a>")
      check not alpha.contains("href=\"//\"")
      # The stylesheet, the `.md` mirror, the search index and the linked file.
      var sawStylesheet = false
      for href in attrValues(alpha, "href"):
        if href.startsWith("/assets/"):
          sawStylesheet = true
          check href.endsWith(".css")
      check sawStylesheet
      check alpha.contains("type=\"text/markdown\" href=\"/guide/alpha.md\"")
      check alpha.contains("href=\"/guide/diagram.svg\"")
      check fileExists(outDir / "guide" / "diagram.svg")
      for url in attrValues(alpha, "data-search-index-url"):
        check url.startsWith("/search-index.") and url.endsWith(".json")
      check fileExists(outDir / "404.html")
      check not dirExists(outDir / "404.html")
      # llms.txt links the `.md` mirrors, which are files.
      let llms = readFile(outDir / "llms.txt")
      check llms.contains("(https://example.com/guide/alpha.md)")
      check not llms.contains(".md/")
      check llms.contains("(https://example.com/llms-full.txt)")
      # robots.txt names the sitemap file.
      check readFile(outDir / "robots.txt").contains("Sitemap: https://example.com/sitemap.xml")

  test "route identity stays slashless and the matcher resolves both forms":
    withFixtureDir:
      writeFixture(fixtureDir)
      let manifest = buildManifestFromContent(fixtureDir / "content")
      var canonicals: seq[string] = @[]
      for e in manifest.entries:
        if e.pageKind != pkRedirect: canonicals.add e.canonicalPath
      check canonicals == @pageRoutes
      check normalizeRoutePath("/guide/alpha/") == "/guide/alpha"
      for route in pageRoutes:
        let bare = matchRoute(manifest, route).entry
        let slashed = matchRoute(manifest, routeUrl(route)).entry
        check bare.status == rsOk
        check slashed.canonicalPath == bare.canonicalPath
      # The server renders both forms of a page alike.
      let contentDir = fixtureDir / "content"
      let (s1, h1) = renderRoute("/guide/alpha", contentDir, manifest, siteConfig())
      let (s2, h2) = renderRoute("/guide/alpha/", contentDir, manifest, siteConfig())
      check s1 == 200 and s2 == 200
      check h1 == h2
