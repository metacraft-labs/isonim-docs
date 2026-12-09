## The not-found page of a static build -- C-target only.
##
## A static host has no server to render the typed not-found page, so
## `buildSite` writes it as `404.html` at the root of its output directory,
## through the same steps as every page: its classes take part in the
## stylesheet purge (so `.docs-not-found` keeps its rules), its asset URLs
## point at the hashed files, and the base path is added. A `404.html` the
## site supplies through `publicDir` is kept. Rendering it logs no
## missed-route warning, while a request for a missing page still does. See
## specs/features/error-handling-and-fallback-ui.org, "The Not-Found Page of
## a Static Build".
##
## Every build is a real `buildSite` into a real temp directory over real
## Markdown files and the framework's real bundled stylesheet. No mocks; the
## log checks read the real chronicles sink through `captureStderr`.

when defined(js):
  {.error: "test_static_not_found_page is a C-target-only suite".}

import std/[unittest, os, strutils]
import ../../src/core/config
import ../../src/core/routes
import ../../src/ssr
import ../../src/build_site
import ./helpers/fixture_dir
import ./helpers/log_capture

proc writeFixture(dir: string) =
  writeFixtureFile(dir, "content" / "index.md",
    "---\ndescription: Home.\n---\n# Home\n\nBody.")
  writeFixtureFile(dir, "content" / "guide" / "alpha.md",
    "---\ndescription: Alpha.\n---\n# Alpha\n\nBody.")

proc stylesheetHref(html: string): string =
  ## The `href` of the page's stylesheet `<link>`.
  let marker = "rel=\"stylesheet\" href=\""
  let a = html.find(marker)
  doAssert a >= 0, "no stylesheet link in: " & html[0 ..< min(html.len, 400)]
  let start = a + marker.len
  html[start ..< html.find('"', start)]

proc siteConfig(basePath = ""): DocsConfig =
  result = docsConfig()
  result.siteTitle = "Static Docs"
  result.basePath = basePath
  result.baseUrl = "https://example.com" & basePath

suite "buildSite writes the not-found page as 404.html (C-target)":
  test "404.html is the typed not-found page, and the stylesheet it links keeps its rules":
    withFixtureDir:
      writeFixture(fixtureDir)
      let outDir = fixtureDir / "out"
      check buildSite(outDir = outDir, contentDir = fixtureDir / "content",
                      assetsDir = fixtureDir / "no-assets", cfg = siteConfig()) == 2
      require fileExists(outDir / "404.html")
      let html = readFile(outDir / "404.html")
      check html.contains("<div class=\"docs-not-found\">Page not found</div>")
      # The site frame and its navigation, like every page.
      check html.contains("class=\"docs-frame\"")
      check html.contains("href=\"/guide/alpha/\"")
      # It links the hashed, purged stylesheet the pages link...
      let css = stylesheetHref(html)
      check css.startsWith("/assets/style.") and css != "/assets/style.css"
      check css == stylesheetHref(readFile(outDir / "index.html"))
      # ...and the purge kept the not-found page's own rules.
      let cssBody = readFile(outDir / css[1 .. ^1])
      check cssBody.contains(".docs-not-found")
      # It is not a route: not in the sitemap, not a directory page.
      check not readFile(outDir / "sitemap.xml").contains("404")
      check not dirExists(outDir / "404")

  test "with a base path the not-found page's links carry it":
    withFixtureDir:
      writeFixture(fixtureDir)
      let outDir = fixtureDir / "out"
      check buildSite(outDir = outDir, contentDir = fixtureDir / "content",
                      assetsDir = fixtureDir / "no-assets", cfg = siteConfig("/docs")) == 2
      let html = readFile(outDir / "404.html")
      check html.contains("href=\"/docs/guide/alpha/\"")
      check stylesheetHref(html).startsWith("/docs/assets/style.")

  test "rendering the not-found page is not reported as a build warning":
    # The page is rendered from a path no route matches, and that render
    # logs the miss. It is not a defect of the site, so it must not reach
    # `buildSite`'s `warnings`: a host may fail its build on any warning
    # reported there.
    withFixtureDir:
      writeFixture(fixtureDir)
      let outDir = fixtureDir / "out"
      let warnings = new(seq[string])
      check buildSite(outDir = outDir, contentDir = fixtureDir / "content",
                      assetsDir = fixtureDir / "no-assets", cfg = siteConfig("/docs"),
                      warnings = warnings) == 2
      require fileExists(outDir / "404.html")
      check warnings[].len == 0

  test "build warnings still reach the caller beside the not-found page (control)":
    withFixtureDir:
      writeFixture(fixtureDir)
      writeFixtureFile(fixtureDir, "content" / "guide" / "beta.md", "# Beta\n\nNo description.")
      let outDir = fixtureDir / "out"
      let warnings = new(seq[string])
      check buildSite(outDir = outDir, contentDir = fixtureDir / "content",
                      assetsDir = fixtureDir / "no-assets", cfg = siteConfig(),
                      warnings = warnings) == 3
      require fileExists(outDir / "404.html")
      check warnings[].len == 1
      for w in warnings[]:
        check "guide/beta" in w
        check "not-found" notin w and "not found" notin w

  test "writing 404.html logs no missed-route warning":
    # The build renders the not-found page on purpose; that is not a request
    # for a missing page, so it must not log `docs_route_not_found`, which
    # would otherwise appear on every build and hide the real ones. The
    # capture is of the real chronicles sink (stderr), not a test seam.
    withFixtureDir:
      writeFixture(fixtureDir)
      let outDir = fixtureDir / "out"
      var pages = -1
      let captured = captureStderr(proc() =
        pages = buildSite(outDir = outDir, contentDir = fixtureDir / "content",
                          assetsDir = fixtureDir / "no-assets", cfg = siteConfig())
      )
      check pages == 2
      require fileExists(outDir / "404.html")
      # The capture saw the build's own events, so an absent event is absent
      # from the log and not from an empty capture.
      check captured.contains("ssg_not_found_page_rendered")
      check not captured.contains("docs_route_not_found")

  test "renderNotFoundPage renders the typed not-found page and logs no missed-route warning":
    withFixtureDir:
      writeFixture(fixtureDir)
      let contentDir = fixtureDir / "content"
      let captured = captureStderr(proc() =
        let (status, html) = renderNotFoundPage(contentDir,
                                                buildManifestFromContent(contentDir), siteConfig())
        check status == 404
        check html.contains("<div class=\"docs-not-found\">Page not found</div>")
        check html.contains("href=\"/guide/alpha/\"")
      )
      # The render was logged, so the capture is live; the miss was not.
      check captured.contains("docs_route_rendered")
      check not captured.contains("docs_route_not_found")

  test "a request for a path that names no page still logs the missed-route warning (control)":
    withFixtureDir:
      writeFixture(fixtureDir)
      let contentDir = fixtureDir / "content"
      let captured = captureStderr(proc() =
        let (status, html) = renderRoute("/guide/missing", contentDir,
                                         buildManifestFromContent(contentDir), siteConfig())
        check status == 404
        check html.contains("docs-not-found")
      )
      check captured.contains("WRN")
      check captured.contains("docs_route_not_found")
      check captured.contains("path=/guide/missing")

  test "a 404.html the site supplies through publicDir is kept":
    withFixtureDir:
      writeFixture(fixtureDir)
      writeFixtureFile(fixtureDir, "public" / "404.html", "site's own not-found page")
      let outDir = fixtureDir / "out"
      check buildSite(outDir = outDir, contentDir = fixtureDir / "content",
                      assetsDir = fixtureDir / "no-assets", publicDir = fixtureDir / "public",
                      cfg = siteConfig()) == 2
      check readFile(outDir / "404.html") == "site's own not-found page"
