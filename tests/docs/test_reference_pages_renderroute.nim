## Tier 3 SSR & SSG integration suite exercising ALL 4 Reference ViewModels
## (`pkCliReference`, `pkRpcReference`, `pkApiReference` + `lkReference`,
## `pkSymbolReference` + `lkReference`) + Prose Guide with cross-reference
## validation, `Mentioned In` backlinks, clean sidebar labels, active header
## nav pills, mobile viewport meta, and PageKind-aware `llms.txt` / `llms-full.txt`.

import std/[unittest, os, strutils]
import ../../src/core/[config, routes, references, metacraft_theme, theme_vm]
import ../../src/build_site

const
  guideMd = """---
title: Portal Overview
description: Portal overview guide.
---

# Portal Overview

## Quickstart

Use [[sym:Session]] and check [ct run](./cli#cmd-run) and [ping](./mcp#rpc-ping).
"""

  brokenGuideMd = """---
title: Broken Links
description: Broken links test fixture.
---

# Broken Links

Broken CLI [missing](./cli#cli-does-not-exist) and RPC [missing](./mcp#rpc-missing).
"""

  cliJson = """
{
  "schema": "cli-ref/1",
  "program": "ct",
  "version": "1.0.0",
  "command": {
    "name": "ct",
    "help": "Root CLI",
    "commands": [
      { "name": "run", "help": "Run target" }
    ]
  }
}
"""

  mcpJson = """
{
  "mcpVersion": "2025-06-18",
  "title": "Demo MCP",
  "version": "1.0.0",
  "tools": [
    {
      "name": "ping",
      "title": "Ping server",
      "inputSchema": { "type": "object", "properties": { "msg": { "type": "string" } } }
    }
  ]
}
"""

  restYaml = """
openapi: 3.1.0
info:
  title: Demo REST
  version: 1.0.0
paths:
  /ping:
    get:
      summary: Ping endpoint
      responses:
        "200":
          description: Pong
"""

  libNim = """
## Session API module.

type
  Session* = object  ## Active session.
    id*: int

proc open*(id: int): Session =
  ## Opens a `Session`.
  Session(id: id)
"""

suite "All 4 Reference Pages SSR + SSG integration (Tier 3)":
  test "buildSite renders all 4 reference pages, prose sidebar, backlinks, active pills, and llms.txt":
    let tmp = getTempDir() / "isonim_docs_ref_integration_test"
    removeDir(tmp)
    let contentDir = tmp / "content"
    let outDir = tmp / "public"
    createDir(contentDir)
    defer: removeDir(tmp)

    writeFile(contentDir / "index.md", guideMd)
    writeFile(contentDir / "ct.cli.json", cliJson)
    writeFile(contentDir / "mcp.json", mcpJson)
    writeFile(contentDir / "rest.yaml", restYaml)
    writeFile(contentDir / "session.nim", libNim)

    let manifest = newRouteManifest(@[
      newRouteEntry("/", pkMarkdown, lkDefault,
        meta = RouteMeta(title: "Portal Overview", contentPath: "index.md")),
      newRouteEntry("/cli", pkCliReference, lkReference,
        meta = RouteMeta(title: "CLI Reference", contentPath: "ct.cli.json")),
      newRouteEntry("/mcp", pkRpcReference, lkReference,
        meta = RouteMeta(title: "MCP Reference", contentPath: "mcp.json")),
      newRouteEntry("/rest", pkApiReference, lkReference,
        meta = RouteMeta(title: "REST Reference", contentPath: "rest.yaml")),
      newRouteEntry("/library", pkSymbolReference, lkReference,
        meta = RouteMeta(title: "Library Reference", contentPath: "session.nim")),
    ])

    let cfg = DocsConfig(
      siteTitle: "Demo Docs",
      defaultRoute: "/",
      stylesheetHref: "/assets/style.css",
      baseUrl: "https://docs.example.com",
      search: defaultServerSearchConfig(),
      csp: defaultCspConfig(),
      analytics: defaultAnalyticsConfig(),
      headerLinks: @[
        (label: "Guide", href: "/"),
        (label: "CLI", href: "/cli/"),
        (label: "MCP", href: "/mcp/"),
        (label: "REST", href: "/rest/"),
        (label: "Library", href: "/library/"),
      ],
      emitLlmsTxt: true,
    )

    let built = buildSite(outDir, contentDir, manifest, cfg,
      assetsDir = "assets", docsTokensCss = metacraftTokensCss(thDark))
    check built == 5

    # Prose guide sidebar must have clean human titles, NEVER raw JSON/YAML/Nim lines
    let homeHtml = readFile(outDir / "index.html")
    check homeHtml.contains(">CLI Reference</a>")
    check homeHtml.contains(">MCP Reference</a>")
    check homeHtml.contains(">REST Reference</a>")
    check homeHtml.contains(">Library Reference</a>")
    check not homeHtml.contains(">{</a>")
    check not homeHtml.contains("openapi: 3.1.0</a>")
    check homeHtml.contains("href=\"/\" aria-current=\"page\"")

    # CLI page: full-bleed reference frame, viewport meta, active CLI pill, data island
    let cliHtml = readFile(outDir / "cli" / "index.html")
    check cliHtml.contains("docs-frame--reference")
    check cliHtml.contains("<meta name=\"viewport\"")
    check cliHtml.contains("href=\"/cli/\" aria-current=\"page\"")
    check cliHtml.contains("data-ref-kind=\"cli\"")

    # MCP page: Copy button & MCP TOOL badge
    let mcpHtml = readFile(outDir / "mcp" / "index.html")
    check mcpHtml.contains("data-ref-kind=\"rpc\"")
    check mcpHtml.contains("data-rpc-copy=")
    check mcpHtml.contains("href=\"/mcp/\" aria-current=\"page\"")

    # REST page: lkReference breakout & endpoint
    let restHtml = readFile(outDir / "rest" / "index.html")
    check restHtml.contains("data-ref-kind=\"api\"")
    check restHtml.contains("/ping")

    # Library page: Mentioned In backlink from index.md + inline code rendering
    let libHtml = readFile(outDir / "library" / "index.html")
    check libHtml.contains("data-ref-kind=\"symbol\"")
    check libHtml.contains("Mentioned in:")
    check libHtml.contains("Portal Overview")
    check libHtml.contains("<code class=\"docs-sym-inline-code docs-no-ligatures\">Session</code>")

    # PageKind-aware llms.txt & llms-full.txt
    let llmsFull = readFile(outDir / "llms-full.txt")
    check llmsFull.contains("ct run")
    check llmsFull.contains("ping")
    check llmsFull.contains("GET /ping")
    check llmsFull.contains("Session")

    # Valid cross-references pass checkContentGraph cleanly
    let okIssues = checkContentGraph(contentDir, manifest)
    check okIssues.len == 0

  test "checkContentGraph reports broken [[cli:...]] and [[rpc:...]] anchors":
    let tmp = getTempDir() / "isonim_docs_ref_broken_test"
    removeDir(tmp)
    createDir(tmp)
    defer: removeDir(tmp)

    writeFile(tmp / "broken.md", brokenGuideMd)
    writeFile(tmp / "ct.cli.json", cliJson)
    writeFile(tmp / "mcp.json", mcpJson)

    let manifest = newRouteManifest(@[
      newRouteEntry("/", pkMarkdown, lkDefault, meta = RouteMeta(title: "Broken", contentPath: "broken.md")),
      newRouteEntry("/cli", pkCliReference, lkReference, meta = RouteMeta(title: "CLI", contentPath: "ct.cli.json")),
      newRouteEntry("/mcp", pkRpcReference, lkReference, meta = RouteMeta(title: "MCP", contentPath: "mcp.json")),
    ])

    let issues = checkContentGraph(tmp, manifest)
    check issues.len >= 2
