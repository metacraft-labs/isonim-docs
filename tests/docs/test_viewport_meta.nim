## Every HTML page the framework writes carries exactly one viewport meta
## tag, so a phone lays the page out at the device width. C-target only:
## `renderRoute`, `buildSite` and the dev server are C-target entries.
##
## A phone that finds no `<meta name="viewport">` uses a layout viewport of
## about 980 CSS pixels and shrinks the result to the screen. Rules under
## `max-width: 768px` never apply, including the one that shows the menu
## button. Reference layouts already emitted the tag; content, home, 404,
## redirect, the HTTP 500 fallback and the dev server's error overlay did
## not. A site that already supplies a viewport tag must keep exactly one.

when defined(js):
  {.error: "test_viewport_meta is a C-target-only suite".}

import std/[unittest, strutils, os]
import ../../src/ssr
import ../../src/core/routes
import ../../src/core/config
import ../../src/core/plugin
import ../../src/dev_server
import ../../src/build_site
import ./helpers/fixture_dir

const viewportTag = "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\" />"

proc viewportCount(html: string): int =
  html.count("name=\"viewport\"") + html.count("name='viewport'")

proc checkViewport(html: string) =
  check viewportCount(html) == 1
  check html.contains(viewportTag)
  check not html.contains("maximum-scale")
  check not html.contains("user-scalable=no")
  check not html.contains("user-scalable=0")

suite "docs viewport meta on every framework page (C-target)":
  test "home, content, 404, redirect and 500 pages each have exactly one viewport tag":
    withFixtureDir:
      writeFixtureFile(fixtureDir, "index.md", "# Home\n\nHome body.")
      writeFixtureFile(fixtureDir, "guide/alpha.md", """---
aliases: /guide/old-alpha
---
# Alpha

Alpha body.
""")
      writeFixtureFile(fixtureDir, "guide/broken.md", "# Broken\n\nBody.")
      let manifest = newRouteManifest(@[
        newRouteEntry("/", pkMarkdown, meta = RouteMeta(title: "Home", contentPath: "index.md")),
        newRouteEntry("/guide/alpha", pkMarkdown,
          meta = RouteMeta(title: "Alpha", contentPath: "guide/alpha.md")),
        newRouteEntry("/guide/broken", pkMarkdown,
          meta = RouteMeta(title: "Broken", contentPath: "guide/does-not-exist.md")),
      ])
      let cfg = docsConfig()

      let home = renderRoute("/", fixtureDir, manifest, cfg)
      check home.status == 200
      checkViewport(home.html)

      let content = renderRoute("/guide/alpha", fixtureDir, manifest, cfg)
      check content.status == 200
      checkViewport(content.html)

      let missing = renderRoute("/no-such-page", fixtureDir, manifest, cfg)
      check missing.status == 404
      checkViewport(missing.html)

      let notFound = renderNotFoundPage(fixtureDir, manifest, cfg)
      check notFound.status == 404
      checkViewport(notFound.html)

      let redirected = renderRoute("/guide/old-alpha", fixtureDir, manifest, cfg)
      check redirected.status == 301
      checkViewport(redirected.html)

      let failed = renderRoute("/guide/broken", fixtureDir, manifest, cfg)
      check failed.status == 500
      checkViewport(failed.html)

  test "a reference page still has exactly one viewport tag":
    withFixtureDir:
      writeFixtureFile(fixtureDir, "index.md", "# Home\n\nHome body.")
      writeFixtureFile(fixtureDir, "cli.json", """
{
  "schema": "cli-ref/1",
  "program": "demo",
  "version": "1.0.0",
  "command": { "name": "demo", "help": "Root", "commands": [] }
}
""")
      let manifest = newRouteManifest(@[
        newRouteEntry("/", pkMarkdown, meta = RouteMeta(title: "Home", contentPath: "index.md")),
        newRouteEntry("/cli", pkCliReference, lkReference,
          meta = RouteMeta(title: "CLI", contentPath: "cli.json")),
      ])
      let cli = renderRoute("/cli", fixtureDir, manifest, docsConfig())
      check cli.status == 200
      checkViewport(cli.html)
      checkViewport(renderRoute("/", fixtureDir, manifest, docsConfig()).html)

  test "a site that already supplies a viewport tag does not get a second one":
    withFixtureDir:
      writeFixtureFile(fixtureDir, "index.md", "# Home\n\nHome body.")
      let manifest = newRouteManifest(@[
        newRouteEntry("/", pkMarkdown, meta = RouteMeta(title: "Home", contentPath: "index.md")),
      ])
      var host = PluginHost()
      host.registerPlugin(Plugin(
        name: "own-viewport",
        onRender: proc(html: string): string =
          html.replace("<meta charset=\"utf-8\" />",
            "<meta charset=\"utf-8\" /><meta name=\"viewport\" content=\"width=device-width, initial-scale=1, viewport-fit=cover\" />")))
      let page = renderRoute("/", fixtureDir, manifest, docsConfig(), host = host)
      check page.status == 200
      check viewportCount(page.html) == 1
      check page.html.contains("viewport-fit=cover")
      check not page.html.contains("maximum-scale")
      check not page.html.contains("user-scalable=no")

  test "the static build writes the viewport tag on content, home and 404 pages":
    withFixtureDir:
      writeFixtureFile(fixtureDir, "content" / "index.md", "# Home\n\nHome body.")
      writeFixtureFile(fixtureDir, "content" / "guide.md", "# Guide\n\nGuide body.")
      let n = buildSite(outDir = fixtureDir / "out",
                        contentDir = fixtureDir / "content",
                        cfg = docsConfig())
      check n >= 2
      checkViewport(readFile(fixtureDir / "out" / "index.html"))
      checkViewport(readFile(fixtureDir / "out" / "guide" / "index.html"))
      checkViewport(readFile(fixtureDir / "out" / "404.html"))

  test "dev server pages, including the error overlay, have exactly one viewport tag":
    withFixtureDir:
      writeFixtureFile(fixtureDir, "index.md", "# Home\n\nHome body.")
      writeFixtureFile(fixtureDir, "guide/alpha.md", "# Alpha\n\nAlpha body.")
      let ds = newDevServer(fixtureDir)
      let home = handleRoute(ds, "/")
      check home.status == 200
      checkViewport(home.body)
      let content = handleRoute(ds, "/guide/alpha")
      check content.status == 200
      checkViewport(content.body)
      let overlay = renderErrorOverlay("/guide/alpha", "boom")
      checkViewport(overlay)

  test "footer text that mentions name=viewport does not suppress the head tag":
    withFixtureDir:
      writeFixtureFile(fixtureDir, "index.md", "# Home\n\nHome body.")
      let manifest = newRouteManifest(@[
        newRouteEntry("/", pkMarkdown, meta = RouteMeta(title: "Home", contentPath: "index.md")),
      ])
      var cfg = docsConfig()
      cfg.footerHtml = "<p>name=\"viewport\"</p>"
      let page = renderRoute("/", fixtureDir, manifest, cfg)
      check page.status == 200
      let headEnd = page.html.find("</head>")
      check headEnd > 0
      let head = page.html[0 ..< headEnd]
      check head.contains("<meta name=\"viewport\"")
      check page.html.contains(cfg.footerHtml)
      check not head.contains("maximum-scale")
      check not head.contains("user-scalable=no")

  test "a plugin viewport meta with spaces around equals is recognised and not duplicated":
    withFixtureDir:
      writeFixtureFile(fixtureDir, "index.md", "# Home\n\nHome body.")
      let manifest = newRouteManifest(@[
        newRouteEntry("/", pkMarkdown, meta = RouteMeta(title: "Home", contentPath: "index.md")),
      ])
      var host = PluginHost()
      host.registerPlugin(Plugin(
        name: "spaced-viewport",
        onRender: proc(html: string): string =
          html.replace("<meta charset=\"utf-8\" />",
            "<meta charset=\"utf-8\" /><meta name = \"viewport\" content=\"width=device-width, initial-scale=1, viewport-fit=cover\" />")))
      let page = renderRoute("/", fixtureDir, manifest, docsConfig(), host = host)
      check page.status == 200
      check page.html.contains("name = \"viewport\"")
      check page.html.contains("viewport-fit=cover")
      check not page.html.contains(viewportTag)
      let headEnd = page.html.find("</head>")
      check headEnd > 0
      let head = page.html[0 ..< headEnd]
      check head.count("<meta") >= 2
      check head.count("name = \"viewport\"") == 1
      check not page.html.contains("maximum-scale")
      check not page.html.contains("user-scalable=no")
