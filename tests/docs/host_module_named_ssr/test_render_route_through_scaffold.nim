## A site whose own module is named `ssr` reaches the framework's server
## render through `docs_scaffold` alone -- C-target only.
##
## `import ssr` here resolves to this directory's `ssr.nim` (the host's own
## module), as it does for a site with such a module, so the framework's
## `ssr` cannot be imported by name. `docs_scaffold`, the one module a site's
## build imports, re-exports `renderRoute`, the types and constructors of its
## parameters, and the base-path pass, so the host renders a page per request
## exactly as `buildSite` writes it. See
## specs/features/isomorphic-rendering-engine.org, "The Entry Module of a
## Site's Build".
##
## Real `renderRoute` over the framework's checked-in mini-site fixture; no
## mocks.

when defined(js):
  {.error: "test_render_route_through_scaffold is a C-target-only suite".}

import std/[unittest, os, strutils]
import ssr
import ../../../src/docs_scaffold

const fixtureContent = currentSourcePath().parentDir.parentDir.parentDir / "fixtures" / "mini-site"

suite "docs_scaffold re-exports the server render (C-target)":
  test "the host's own `ssr` is the one `import ssr` names":
    check hostServerName() == "host ssr"

  test "renderRoute, its parameter types and the base-path pass are reachable through docs_scaffold":
    var cfg: DocsConfig = docsConfig()
    cfg.basePath = "/docs"
    let manifest: RouteManifest = buildManifestFromContent(fixtureContent)
    let (status, html) = renderRoute("/guide/alpha", fixtureContent, manifest, cfg,
                                     versions = VersionCatalog(), locales = LocaleCatalog(),
                                     translations = TranslationTable(), host = PluginHost())
    check status == 200
    check html.contains("href=\"/guide/beta/\"")
    let mounted = applyBasePathHtml(html, normalizeBasePath(cfg.basePath))
    check mounted.contains("href=\"/docs/guide/beta/\"")

  test "an unknown path renders the typed not-found page with status 404":
    let (status, html) = renderRoute("/no/such/page", fixtureContent,
                                     buildManifestFromContent(fixtureContent), docsConfig())
    check status == 404
    check html.contains("docs-not-found")
