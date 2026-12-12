## isonim-docs Layer 3 — `llms.txt` and `llms-full.txt` generation (`llmstxt.org`).
##
## Pure functions over `DocsConfig`, `RouteManifest`, and a content loader so
## both `build_site.nim` (SSG) and `dev_server.nim` (live preview) share one
## implementation. Activated only when `cfg.emitLlmsTxt` is `true` (opt-in,
## leaving default `docsConfig()` builds byte-unchanged).

when defined(js):
  {.error: "llms_txt.nim is a C-target SSG/dev-server helper".}

import std/[os, strutils, tables]
import ./config
import ./routes
import ./content
import ./base_path
import ./clispec_ingest
import ./cli_reference_vm
import ./rpc_ingest
import ./rpc_reference_vm
import ./openapi
import ./symbol_ingest
import isonim/static/urls

proc humanizeSection(sec: string): string =
  if sec.len == 0: return "Overview"
  var words = sec.replace('-', ' ').replace('_', ' ').splitWhitespace()
  for i in 0 ..< words.len:
    if words[i].len > 0:
      words[i][0] = words[i][0].toUpperAscii()
  words.join(" ")

proc canonicalPageUrl*(baseUrl, routePath: string): string =
  ## `routePath` (a root-relative path) joined onto `baseUrl`. A caller that
  ## cites a page passes the page's URL (`routes.routeUrl`), so it ends in
  ## "/"; the agent indexes are files and are passed as they are.
  let root = baseUrl.strip(leading = false, trailing = true, chars = {'/'})
  if root.len == 0:
    return routePath
  if routePath == "/":
    root & "/"
  else:
    root & routePath

proc agentIndexUrl*(cfg: DocsConfig; indexPath: string): string =
  ## The URL an agent index (`indexPath` is "/llms.txt" or "/llms-full.txt")
  ## is cited by in generated text. A site that owns its deployment root
  ## serves the indexes at its own root, under `baseUrl`. A site mounted under
  ## a host (`cfg.mountedUnderHost`) hands them to the host, which serves them
  ## at the root of its origin, so they are cited at `baseUrl`'s origin (or
  ## root-relative when `baseUrl` is empty or not an http(s) URL).
  if cfg.mountedUnderHost:
    joinSiteUrl(webOrigin(cfg.baseUrl), indexPath)
  else:
    canonicalPageUrl(cfg.baseUrl, indexPath)

proc agentIndexHeadHref*(cfg: DocsConfig; indexPath: string): string =
  ## The `href` a page's `<head>` links an agent index by. Root-relative
  ## (`indexPath` itself) except for a mounted site with a base path: the
  ## build prefixes every root-relative page link with the base path
  ## (`base_path.applyBasePathHtml`), which would point it at the mount
  ## instead of the host's root, so that link is written absolute.
  if cfg.mountedUnderHost and normalizeBasePath(cfg.basePath).len > 0:
    agentIndexUrl(cfg, indexPath)
  else:
    indexPath

proc markdownMirrorRelPaths*(routePath: string): seq[string] =
  ## Relative output paths for a route's raw Markdown mirrors (`llmstxt.org` v2):
  ## `/guides/install` emits `guides/install.md`, `guides/install/index.md`, and
  ## `guides/install/index.html.md` so agents appending `.md` to clean or slash
  ## URLs always resolve 200 OK without HTML chrome.
  let clean = routePath.strip(chars = {'/'})
  if clean.len == 0:
    @["index.md", "index.html.md"]
  elif clean.endsWith(".md"):
    @[clean]
  else:
    @[clean & ".md", clean & "/index.md", clean & "/index.html.md"]

proc markdownRelPath*(routePath: string): string =
  markdownMirrorRelPaths(routePath)[0]

proc canonicalMarkdownUrl*(baseUrl, routePath: string): string =
  let root = baseUrl.strip(leading = false, trailing = true, chars = {'/'})
  let mdRel = "/" & markdownRelPath(routePath)
  if root.len == 0: mdRel else: root & mdRel

proc stripGeneratedCommentLines(md: string): string =
  ## Strips standalone `<!-- generated:... -->` region markers outside code
  ## fences so raw `.md` mirrors and `llms-full.txt` stay clean for agents.
  var outLines: seq[string] = @[]
  var inFence = false
  for line in md.splitLines():
    let s = line.strip()
    if s.startsWith("```") or s.startsWith("~~~"):
      inFence = not inFence
    if not inFence and s.startsWith("<!-- generated:") and s.endsWith("-->"):
      continue
    outLines.add line
  outLines.join("\n").strip()

proc renderCliMarkdown(raw: string; fallbackTitle: string): string =
  let ingest = ingestCliSpec(raw)
  let vm = newCliReferenceVM(ingest)
  let title = if ingest.spec.program.len > 0: ingest.spec.program & " CLI Reference" else: fallbackTitle
  var lines: seq[string] = @["# " & title, ""]
  if ingest.spec.summary.len > 0:
    lines.add ingest.spec.summary
    lines.add ""
  for cmd in vm.visibleCommands.val:
    lines.add "## `" & cmd.fullCommand & "`"
    if cmd.help.len > 0:
      lines.add ""
      lines.add cmd.help
    let syn = liveSynopsisFor(vm, cmd.anchorId)
    lines.add ""
    lines.add "```sh\n" & syn.commandText & "\n```"
    for grp in cmd.localFlagGroups & cmd.inheritedFlagGroups:
      lines.add ""
      lines.add "### " & grp.title
      for item in grp.params:
        lines.add "- `" & item.spec.spellings.join(", ") & "`: " & item.spec.help
    if cmd.exitCodeMatrix.len > 0:
      lines.add ""
      lines.add "### Exit Codes"
      for ex in cmd.exitCodeMatrix:
        lines.add "- `" & $ex.code & "` (`" & ex.name & "`): " & ex.meaning
    lines.add ""
  lines.join("\n")

proc renderRpcMarkdown(raw, contentPath, fallbackTitle: string): string =
  let ingest = ingestRpcSpec(raw, contentPath)
  let title = if ingest.spec.title.len > 0: ingest.spec.title else: fallbackTitle
  var lines: seq[string] = @["# " & title, ""]
  if ingest.spec.description.len > 0:
    lines.add ingest.spec.description
    lines.add ""
  for e in ingest.spec.entries:
    lines.add "## `" & e.name & "` (" & e.namespace & ")"
    if e.summary.len > 0:
      lines.add ""
      lines.add e.summary
    if e.inputSchema != nil and e.inputSchema.properties.len > 0:
      lines.add ""
      lines.add "### Parameters"
      for p in e.inputSchema.properties:
        lines.add "- `" & p.name & "` (" & schemaKindLabel(p.schema) & "): " & p.description
    lines.add ""
  lines.join("\n")

proc renderApiMarkdown(raw, contentPath, fallbackTitle: string): string =
  let ingest = ingestOpenApi(raw, contentPath)
  let title = if ingest.spec.title.len > 0: ingest.spec.title else: fallbackTitle
  var lines: seq[string] = @["# " & title, ""]
  if ingest.spec.description.len > 0:
    lines.add ingest.spec.description
    lines.add ""
  for op in ingest.spec.operations:
    lines.add "## `" & op.httpMethod.toUpperAscii() & " " & op.path & "`"
    if op.summary.len > 0:
      lines.add ""
      lines.add op.summary
    if op.parameters.len > 0:
      lines.add ""
      lines.add "### Parameters"
      for p in op.parameters:
        lines.add "- `" & p.name & "` (" & p.location & "): " & p.description
    lines.add ""
  lines.join("\n")

proc renderSymbolMarkdown(raw, contentPath, fallbackTitle: string): string =
  let ingest = ingestSymbolArtifact(raw, contentPath)
  let title = if ingest.module.name.len > 0: ingest.module.name else: fallbackTitle
  var lines: seq[string] = @["# " & title, ""]
  if ingest.module.moduleDocMd.len > 0:
    lines.add ingest.module.moduleDocMd
    lines.add ""
  for s in ingest.module.symbols:
    lines.add "## `" & s.displayName & "`"
    lines.add ""
    lines.add "```" & langFence(s.lang) & "\n" & s.signature & "\n```"
    if s.docstringMd.len > 0:
      lines.add ""
      lines.add s.docstringMd
    lines.add ""
  lines.join("\n")

proc renderPageMarkdown*(contentDir: string; entry: RouteEntry): string =
  ## Returns the clean, front-matter-stripped Markdown body for `entry` so an
  ## agent fetching `<route>.md` receives only topic content. Dispatches on
  ## `PageKind` so CLI / RPC / REST / Library reference routes emit clean
  ## structured Markdown instead of raw JSON/YAML/source blobs.
  if entry.meta.contentPath.len == 0:
    return ""
  case entry.pageKind
  of pkCliReference:
    return renderCliMarkdown(readFile(contentDir / entry.meta.contentPath), entry.meta.title)
  of pkRpcReference:
    return renderRpcMarkdown(readFile(contentDir / entry.meta.contentPath), entry.meta.contentPath, entry.meta.title)
  of pkApiReference:
    return renderApiMarkdown(readFile(contentDir / entry.meta.contentPath), entry.meta.contentPath, entry.meta.title)
  of pkSymbolReference:
    return renderSymbolMarkdown(readFile(contentDir / entry.meta.contentPath), entry.meta.contentPath, entry.meta.title)
  else:
    let ce = loadContentEntry(contentDir, entry.meta.contentPath)
    let body = stripGeneratedCommentLines(ce.page.body)
    let title = if ce.front.title.len > 0: ce.front.title
                elif entry.meta.title.len > 0: entry.meta.title
                else: ""
    if title.len > 0 and not body.startsWith("# "):
      "# " & title & "\n\n" & body & "\n"
    else:
      body & "\n"

proc orderedSections(found: seq[string]; configured: seq[string]): seq[string] =
  var seen: Table[string, bool]
  if "" in found:
    result.add ""
    seen[""] = true
  for s in configured:
    if s in found and s notin seen:
      result.add s
      seen[s] = true
  for s in found:
    if s notin seen:
      result.add s
      seen[s] = true

proc topSectionOf(routePath: string): string =
  let trimmed = routePath.strip(chars = {'/'})
  if trimmed.len == 0: return ""
  let slash = trimmed.find('/')
  if slash < 0: "" else: trimmed[0 ..< slash]

proc renderLlmsTxt*(cfg: DocsConfig; manifest: RouteManifest): string =
  ## Renders a compact `llmstxt.org` index (`# Title`, `> Summary`, grouped
  ## Markdown links with descriptions, plus an Optional link to `llms-full.txt`).
  var lines: seq[string] = @["# " & cfg.siteTitle, ""]
  if cfg.siteDescription.len > 0:
    lines.add "> " & cfg.siteDescription
    lines.add ""

  var bySection: Table[string, seq[RouteEntry]]
  var sectionNames: seq[string] = @[]
  for entry in manifest.entries:
    if entry.pageKind == pkRedirect or entry.status != rsOk:
      continue
    let sec = topSectionOf(entry.canonicalPath)
    if sec notin bySection:
      sectionNames.add sec
      bySection[sec] = @[]
    bySection[sec].add entry

  for sec in orderedSections(sectionNames, cfg.sectionOrder):
    lines.add "## " & cfg.sectionLabels.getOrDefault(sec, humanizeSection(sec))
    lines.add ""
    for entry in bySection[sec]:
      let title = if entry.meta.title.len > 0: entry.meta.title else: entry.canonicalPath
      let url =
        if entry.meta.contentPath.len > 0:
          canonicalMarkdownUrl(cfg.baseUrl, entry.canonicalPath)
        else:
          canonicalPageUrl(cfg.baseUrl, routeUrl(entry.canonicalPath))
      if entry.meta.description.len > 0:
        lines.add "- [" & title & "](" & url & "): " & entry.meta.description
      else:
        lines.add "- [" & title & "](" & url & ")"
    lines.add ""

  let fullUrl = agentIndexUrl(cfg, "/llms-full.txt")
  lines.add "## Optional"
  lines.add ""
  lines.add "- [Complete Documentation Corpus (llms-full.txt)](" & fullUrl & "): Single-file full-text Markdown reference of every page on this site."
  lines.add ""
  lines.join("\n")

proc renderLlmsFullTxt*(cfg: DocsConfig; contentDir: string; manifest: RouteManifest): string =
  ## Renders `llms-full.txt` by concatenating every non-redirect Markdown page's
  ## title, canonical URL, description, and body.
  var lines: seq[string] = @["# " & cfg.siteTitle & " — Complete Documentation", ""]
  if cfg.siteDescription.len > 0:
    lines.add "> " & cfg.siteDescription
    lines.add ""

  for entry in manifest.entries:
    if entry.pageKind == pkRedirect or entry.status != rsOk or entry.meta.contentPath.len == 0:
      continue
    if entry.pageKind in {pkCliReference, pkRpcReference, pkApiReference, pkSymbolReference}:
      let url = canonicalPageUrl(cfg.baseUrl, routeUrl(entry.canonicalPath))
      lines.add "---"
      lines.add ""
      lines.add "URL: " & url
      lines.add ""
      lines.add renderPageMarkdown(contentDir, entry).strip()
      lines.add ""
      continue
    let ce = loadContentEntry(contentDir, entry.meta.contentPath)
    let title = if ce.front.title.len > 0: ce.front.title
                elif entry.meta.title.len > 0: entry.meta.title
                else: entry.canonicalPath
    let url = canonicalPageUrl(cfg.baseUrl, routeUrl(entry.canonicalPath))
    lines.add "---"
    lines.add ""
    lines.add "## " & title
    lines.add ""
    lines.add "URL: " & url
    if ce.front.description.len > 0:
      lines.add "Description: " & ce.front.description
    lines.add ""
    lines.add stripGeneratedCommentLines(ce.page.body)
    lines.add ""

  lines.join("\n")

proc renderLlmsHeaders*(basePath: string; indexesAtHostRoot = false): string =
  ## Renders static-host `_headers` advertising standard `rel="describedby"`
  ## (`llmstxt.org` v2 / RFC 8288) alongside `rel="llms-txt"` and UTF-8 plain
  ## text / Markdown content types. The `.md` page mirrors are under
  ## `basePath`. So are the two indexes, unless `indexesAtHostRoot` (a site
  ## mounted under a host, `DocsConfig.mountedUnderHost`): the host serves
  ## them at its root, so their rules name `/llms.txt` and `/llms-full.txt`.
  let base = normalizeBasePath(basePath)
  let indexBase = if indexesAtHostRoot: "" else: base
  "/*\n" &
  "  Link: <" & indexBase & "/llms.txt>; rel=\"describedby\"; type=\"text/plain\", <" &
    indexBase & "/llms.txt>; rel=\"llms-txt\", <" &
    indexBase & "/llms-full.txt>; rel=\"llms-full-txt\"\n\n" &
  indexBase & "/llms.txt\n" &
  "  Content-Type: text/plain; charset=utf-8\n\n" &
  indexBase & "/llms-full.txt\n" &
  "  Content-Type: text/plain; charset=utf-8\n\n" &
  base & "/*.md\n" &
  "  Content-Type: text/markdown; charset=utf-8\n"
