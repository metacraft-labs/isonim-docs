## isonim-docs Layer 4 shell — SSR/SSG entry.
##
## M1 replaces M0's single hardcoded "/" dispatch with the real,
## manifest-driven route contract (`src/core/routes.docsRouteManifest`):
## every real route resolves through `matchRoute` against the same
## manifest the (future) JS mount entry will share, loads its own bound
## content file, and renders through the real rendering shell (document
## head + site frame) rather than M0's minimal single-route shell.

when defined(js):
  {.error: "ssr.nim is a C-target (server-side) entry point; use main_web.nim for the JS target".}

import std/[os, strutils, tables]
import chronicles
import isonim/ssr/renderer
import isonim/ssr/escape
import ./core/content
import ./core/config
import ./core/base_path
import ./core/routes
import ./core/shell_vm
import ./core/llms_txt
import isonim/content/markdown
import ./core/navigation_vm
import ./core/references
import ./core/openapi
import ./core/api_reference_vm
import ./core/nimdoc
import ./core/symbol_ingest
import ./core/symbol_reference_vm
import ./core/clispec_ingest
import ./core/cli_reference_vm
import ./core/rpc_ingest
import ./core/rpc_reference_vm
import ./core/tutorial_vm
import ./core/version_vm
import ./core/i18n_vm
import ./core/plugin
import ./components/shell
import ./components/image_viewer
import ./components/version_selector
import ./components/language_switcher
import ./components/markdown_page
import ./components/api_reference_page
import ./components/symbol_reference_page
import ./components/cli_reference_page
import ./components/rpc_reference_page
import ./components/tutorial_page

const unmatchableVersionPath = "/\x00unknown-version"
  ## A path no real content pattern can match (`matchPath` compares
  ## non-empty segments and no content slug contains a NUL), so routing an
  ## unknown `/vX.Y/` prefix through it falls straight to the manifest's typed
  ## 404 instead of silently serving the latest content under a bogus version.

const notFoundProbePath* = "/\x00not-found"
  ## A path no real content route can match (for the same reason as
  ## `unmatchableVersionPath`), which `renderRoute` answers with the
  ## manifest's typed not-found page; `renderNotFoundPage` renders it, and
  ## `buildSite` writes the result as `404.html`. A manifest with a pattern
  ## that matches any path (a parameter route) has no not-found page, and
  ## rendering this path then gives that route's page instead.

proc pageHasAppScript(cfg: DocsConfig): bool =
  ## The drawer script is the configured app bundle, and only when the
  ## script policy still emits it.
  cfg.scriptPolicy != spNone and cfg.appScriptHref.len > 0

proc htmlOpenTag(htmlLang, basePath: string; appScript = false): string =
  ## The document `<html>` open tag, carrying `lang="xx"` when i18n resolved a
  ## locale and, under a base path, the normalized base
  ## path in `base_path.basePathAttr`, which the static client reads to give
  ## the URLs it produces the same base path. A page with neither is the bare
  ## `<html>`, byte-for-byte unchanged. `docs-app-script` is set only when the
  ## page will load the app bundle, so the narrow-screen drawer CSS can hide
  ## the nav only when a script can open it again.
  result = "<html"
  if htmlLang.len > 0: result.add " lang=\"" & htmlLang & "\""
  let base = normalizeBasePath(basePath)
  if base.len > 0: result.add " " & basePathAttr & "=\"" & escapeAttr(base) & "\""
  if appScript: result.add " class=\"docs-app-script\""
  result.add ">"

const viewportMetaTag = "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\" />"
  ## Phone layout viewport. `width=device-width` makes the CSS viewport the
  ## device width, so the narrow-screen rules (including the menu button)
  ## apply. No `maximum-scale` and no `user-scalable=no`: the reader can zoom.

proc asciiLowerChar(c: char): char =
  if c in {'A'..'Z'}: char(ord(c) + (ord('a') - ord('A'))) else: c

proc startsWithIgnoreCase(s: string; at: int; lit: string): bool =
  if at < 0 or at + lit.len > s.len: return false
  for i, c in lit:
    if asciiLowerChar(s[at + i]) != asciiLowerChar(c): return false
  true

proc skipHtmlWs(s: string; i: var int) =
  while i < s.len and s[i] in {' ', '\t', '\n', '\r', '\f'}: inc i

proc readHtmlName(s: string; i: var int): string =
  while i < s.len and s[i] notin {' ', '\t', '\n', '\r', '\f', '=', '>', '/'}:
    result.add asciiLowerChar(s[i])
    inc i

proc readHtmlAttrValue(s: string; i: var int): string =
  skipHtmlWs(s, i)
  if i >= s.len: return
  if s[i] in {'"', '\''}:
    let quote = s[i]
    inc i
    while i < s.len and s[i] != quote:
      result.add s[i]
      inc i
    if i < s.len: inc i
  else:
    while i < s.len and s[i] notin {' ', '\t', '\n', '\r', '\f', '>'}:
      result.add s[i]
      inc i

proc metaTagIsViewport(tag: string): bool =
  ## True when `tag` is a `<meta>` element whose `name` attribute is
  ## `viewport`, allowing spaces around `=` and either quote style.
  var i = 0
  if i < tag.len and tag[i] == '<': inc i
  discard readHtmlName(tag, i)
  while i < tag.len and tag[i] != '>':
    skipHtmlWs(tag, i)
    if i >= tag.len or tag[i] == '>' or tag[i] == '/': break
    let attr = readHtmlName(tag, i)
    skipHtmlWs(tag, i)
    var value = ""
    if i < tag.len and tag[i] == '=':
      inc i
      value = readHtmlAttrValue(tag, i)
    if attr == "name":
      var lowered = ""
      for c in value: lowered.add asciiLowerChar(c)
      return lowered == "viewport"
  false

proc headInnerHtml(html: string): string =
  ## The markup inside `<head>…</head>`. Empty when the document has no head.
  var headAt = -1
  var i = 0
  while i < html.len:
    if html[i] == '<' and startsWithIgnoreCase(html, i + 1, "head") and
        (i + 5 >= html.len or html[i + 5] in {' ', '\t', '\n', '\r', '\f', '>'}):
      headAt = i
      break
    inc i
  if headAt < 0: return
  let tagEnd = html.find('>', headAt)
  if tagEnd < 0: return
  var closeAt = -1
  i = tagEnd + 1
  while i < html.len:
    if html[i] == '<' and startsWithIgnoreCase(html, i + 1, "/head"):
      closeAt = i
      break
    inc i
  if closeAt < 0: return html[tagEnd + 1 .. ^1]
  html[tagEnd + 1 ..< closeAt]

proc htmlHasViewportMeta(html: string): bool =
  ## Looks at real `<meta>` elements in the document head only.
  let head = headInnerHtml(html)
  var i = 0
  while i < head.len:
    if head[i] == '<' and startsWithIgnoreCase(head, i + 1, "meta") and
        (i + 5 >= head.len or head[i + 5] in {' ', '\t', '\n', '\r', '\f', '>', '/'}):
      let tagEnd = head.find('>', i)
      if tagEnd < 0: return false
      if metaTagIsViewport(head[i .. tagEnd]): return true
      i = tagEnd + 1
    else:
      inc i
  false

proc ensureViewportMeta*(html: string): string =
  ## Inserts the framework viewport tag after the charset meta when the head
  ## has none. A site that already wrote its own viewport tag is left with
  ## that one tag.
  if htmlHasViewportMeta(html): return html
  const charset = "<meta charset=\"utf-8\" />"
  let at = html.find(charset)
  if at >= 0:
    let insertAt = at + charset.len
    return html[0 ..< insertAt] & viewportMetaTag & html[insertAt .. ^1]
  const headOpen = "<head>"
  let headAt = html.find(headOpen)
  if headAt >= 0:
    let insertAt = headAt + headOpen.len
    return html[0 ..< insertAt] & viewportMetaTag & html[insertAt .. ^1]
  viewportMetaTag & html

proc renderPath(path: string; contentDir: string; manifest: RouteManifest;
                cfg: DocsConfig; versions: VersionCatalog; locales: LocaleCatalog;
                translations: TranslationTable; host: PluginHost;
                strictRenderErrors: bool; logNotFound: bool):
    tuple[status: int, html: string] =
  ## The one render path behind `renderRoute` and `renderNotFoundPage`, which
  ## differ only in `logNotFound`: whether a path no route matches logs the
  ## `docs_route_not_found` warning. The rest of this comment is the contract
  ## both share.
  ## Renders `path` to `(status, html)` against `manifest`: a matched
  ## entry loads its own bound content file (`RouteMeta.contentPath`)
  ## and renders through the real rendering shell; an unmatched path
  ## renders the manifest's typed not-found page without touching the
  ## filesystem. `contentDir` defaults to the framework's own checked-in
  ## `tests/fixtures/mini-site/` (M1 corrective deliverable 5 -- the
  ## framework carries no real content of its own) but is overridable so
  ## a consumer, or a test, points it at its own real or hermetic
  ## content directory. `manifest`'s framework default (M1 corrective deliverable
  ## 2) auto-discovers the route table from `contentDir` via
  ## `routes.buildManifestFromContent`, so a plain, config-free content
  ## dir "just routes" -- passing an explicit `manifest` (e.g. the
  ## hand-authored `docsRouteManifest()`) still fully overrides it, the
  ## other routing model this same parameter has always supported.
  ## `pkMarkdown` routes (M2 deliverable
  ## 4) load their bound file as a full `ContentEntry` and render
  ## through the markdown page frame; every other page kind keeps the
  ## original M0/M1 `buildShellViewModel`/`renderSiteFrameHtml` path
  ## unchanged -- route *matching* is 100% shared either way, and (as in
  ## the original M1 code) content loading that can raise happens before
  ## `renderToString`, while the actual HTML string-building call still
  ## runs inside its closure. Before matching, `manifest` is extended
  ## with M3 deliverable 3's real alias redirect entries (one real,
  ## authored `aliases:` front matter entry per bound route), so an old,
  ## renamed page's route resolves to a real 301 instead of a 404 --
  ## `manifest` itself (the parameter, and `docsRouteManifest()`) stays
  ## the one hardcoded, platform-agnostic entry list; the extension only
  ## ever happens here and in `main_web.nim`'s `createRouteApp`, the two
  ## real serving entry points. `cfg` defaults to the framework's own
  ## content-agnostic `docsConfig()` (M1 corrective deliverable 3) --
  ## a real site passes its own `DocsConfig` explicitly (e.g.
  ## `../isonim/docs/users/src/docs_config.isonimDocsConfig()` for the IsoNim docs consumer).
  ## M10 deliverable 2 (versioning). When `versions` is non-empty the request
  ## path is resolved through the version catalog FIRST: a `/vX.Y/` prefix is
  ## stripped to a `basePath`, and a KNOWN non-latest version is served from its
  ## own isolated content dir + manifest (`versionContentDir` /
  ## `buildManifestFromContent`), while latest/unprefixed keeps the caller's
  ## own `contentDir`/`manifest` unchanged. An unknown prefixed version routes
  ## to a 404 (via `unmatchableVersionPath`) rather than leaking latest content.
  ## The derived selector + "outdated" banner are rendered as body chrome. When
  ## `versions` is empty the whole block is inert -- the exact pre-M10 behaviour.
  ## M10 deliverable 3 (i18n). When `locales` is non-empty the request path is
  ## resolved through the locale catalog FIRST (outermost prefix): a `/xx/`
  ## prefix for a DECLARED locale is stripped to a `basePath` before any version
  ## resolution, the shared manifest still answers, and the shell renders its
  ## chrome in that locale -- the language switcher (body chrome), the
  ## `translations`-driven UI strings, `hreflang` alternates in `<head>`, and a
  ## `<html lang>` attribute. When `locales` is empty the whole i18n block is
  ## inert -- the exact pre-M10 behaviour.
  ## A site mounted under a host with a base path (`config.marksHostLinks`)
  ## renders the host's links -- logo, header links and the `<a>` elements of
  ## `footerHtml` -- marked with `base_path.hostLinkAttr`, so the base-path
  ## pass (`base_path.applyBasePathHtml`) keeps their URLs. Every other
  ## configuration renders exactly as before.
  let cfg = withHostLinksMarked(cfg)
  let localeOn = locales.locales.len > 0
  let versioningOn = versions.versions.len > 0
  let lres = resolveLocalePath(locales, path)
  # Version resolution runs on the LOCALE-stripped path so `/de/v1.2/x` composes;
  # when i18n is off `lres.basePath` is just the normalized `path`.
  let versionInput = if localeOn: lres.basePath else: path
  let res = resolveVersionedPath(versions, versionInput)
  let servesOldVersion = versioningOn and res.prefixed and res.known and
                          not isLatest(versions, res.versionId)
  let effContentDir = if servesOldVersion:
      versionContentDir(contentDir, versions, res.versionId) else: contentDir
  let effManifest = if servesOldVersion:
      buildManifestFromContent(effContentDir) else: manifest
  let matchTarget =
    if versioningOn and res.prefixed and not res.known: unmatchableVersionPath
    elif versioningOn or localeOn: res.basePath
    else: path
  let versionChrome =
    if versioningOn: renderVersionChromeHtml(
        buildVersionSelector(versions, res), buildVersionBanner(versions, res))
    else: ""

  # --- i18n derived chrome/head (M10 deliverable 3) ---
  let curLocale = localeInfo(locales, lres.localeId)
  let htmlLang = if localeOn: localeHtmlLang(curLocale) else: ""
  let htmlOpen = htmlOpenTag(htmlLang, cfg.basePath, pageHasAppScript(cfg))
  # The language switcher is built over the LOCALE-stripped page path
  # (`lres.basePath`, still version-prefixed if any) so switching locale keeps
  # the reader on the same page/version. Its caption is translated via the
  # table, falling back to the renderer's built-in default when unset.
  let switcherLabelKey = i18nKeyLanguageSwitcherLabel
  let switcherLabelRaw = translate(translations, lres.localeId, switcherLabelKey)
  let switcherLabel = if switcherLabelRaw == switcherLabelKey: "" else: switcherLabelRaw
  let localeChrome =
    if localeOn: renderLanguageSwitcherHtml(
        buildLanguageSwitcher(locales, lres, switcherLabel))
    else: ""
  let bodyChrome = versionChrome & localeChrome
  let hreflangAlternates =
    if localeOn: buildHreflangAlternates(locales, lres.basePath, cfg.baseUrl)
    else: @[]

  let loadEntry = proc(contentPath: string): ContentEntry = loadContentEntry(effContentDir, contentPath)
  let aliasEntries = buildAliasRouteEntries(effManifest, loadEntry)
  let entry = matchRoute(withAliasRedirects(effManifest, aliasEntries), matchTarget).entry
  ## A request for a path no route matches is logged as a warning, so the
  ## requests a site cannot serve can be found in its log. A deliberate render
  ## of the not-found page (`renderNotFoundPage`) is not such a request and is
  ## not logged: see "The Not-Found Page of a Static Build" in
  ## specs/features/error-handling-and-fallback-ui.org.
  if entry.status == rsNotFound and logNotFound:
    warn "docs_route_not_found", path = path
  if entry.status == rsRedirect:
    info "docs_route_redirected", path = path, target = entry.redirectTo

  let status = statusCode(entry.status)
  ## Built up front (never raises), so it is available both for the normal
  ## render and, if the body render raises, for the M6 deliverable-2 HTTP
  ## 500 fallback -- which retains the site chrome (head + header/nav/
  ## footer) instead of re-raising the exception.
  let head = buildDocumentHead(entry.meta, cfg, entry.canonicalPath, hreflangAlternates)
  ## M12 deliverable 3: the full head region, laid out per the security
  ## config -- `<meta charset="utf-8">` first, then (when enabled) the CSP
  ## meta, plus the framework's inline scripts (theme bootstrap always;
  ## analytics when configured), hashed into the CSP `script-src`. On the
  ## framework default the theme bootstrap is the head's `headTop` (inside
  ## `<head>`, after the charset meta) -- never emitted before `<head>`.
  var headRegion = renderSecureDocumentHeadHtml(head, cfg)
  if cfg.emitLlmsTxt and entry.status == rsOk and entry.meta.contentPath.len > 0:
    let mdHref = "/" & markdownRelPath(entry.canonicalPath)
    let altLinks =
      "<link rel=\"alternate\" type=\"text/markdown\" href=\"" & mdHref & "\">" &
      "<link rel=\"describedby\" type=\"text/plain\" href=\"" &
        agentIndexHeadHref(cfg, "/llms.txt") & "\">"
    headRegion = headRegion.replace("</head>", altLinks & "</head>")

  proc siteNavigation(): NavigationViewModel =
    ## M6 deliverable 2: EVERY page kind -- including the typed 404 and a
    ## redirect page -- retains the site navigation, so it is built from
    ## the whole content graph regardless of `entry.status`. A page that
    ## isn't a real, matched route (404/redirect) highlights nothing.
    let navPages = buildNavPages(effManifest, loadEntry)
    let activePath = if entry.status == rsOk: entry.canonicalPath else: ""
    buildNavigationViewModel(navPages, activePath, sectionOrder = cfg.sectionOrder,
                             expandAll = cfg.expandAllNavSections,
                             sectionLabels = cfg.sectionLabels)

  proc fallbackHtml(): string =
    ## The HTTP-500 page: normal shell chrome with an error notice in place
    ## of the page body. Navigation is best-effort -- if even the content
    ## graph can't be read, the chrome still renders with an empty nav.
    let nav = try: siteNavigation() except CatchableError: NavigationViewModel()
    let vm = SiteShellViewModel(head: head, pageKind: entry.pageKind,
                                 pageTitle: entry.meta.title, navigation: nav,
                                 siteLogo: cfg.siteLogo, logoHref: cfg.logoHref,
                                 footerHtml: cfg.footerHtml, chrome: chromeOf(cfg),
                                 serverSearch: cfg.search)
    htmlOpen & headRegion & "<body>" & bodyChrome &
      renderErrorFallbackHtml(vm) & "</body></html>"

  try:
    ## M5 deliverable 2 (search UX): the search index is NO LONGER inlined
    ## into the served page. It is emitted by the SSG (`build_site.nim`) as
    ## a SEPARATE, content-hashed `/search-index.<hash>.json` artifact that
    ## the keyboard-triggered overlay (`components/search_view.
    ## renderSearchOverlay`, rendered inside the site frame) fetches lazily
    ## on first open -- so no page ships the whole index in its HTML. The
    ## overlay carries the build-time `defaultSearchIndexUrl` placeholder,
    ## which `build_site.buildSite` rewrites to the hashed path exactly like
    ## the M2 asset-href rewrite. (The previous M4 inline JSON bootstrap
    ## `<script>` island was a data island nothing on the client read; the
    ## live inline search box binds to the compile-time-embedded index in
    ## `main_web.nim`, not to any served HTML payload.)
    ## M8 deliverable 2: the global `[[sym:...]]` resolver, built once from
    ## every `pkSymbolReference` page's parsed source -- the exact same
    ## `references.buildSymbolIndex` map the reference checker validates
    ## symrefs against, so a rendered symref's link and its validation
    ## always agree. A resolved query rewrites to a real symbol-anchor link;
    ## an unknown one renders as inline code (and is caught by the checker).
    let symbolIndex = buildSymbolIndex(effContentDir, effManifest)
    let resolveSymbol = proc(q: string): string = symbolIndex.getOrDefault(q, "")

    var renderFn: proc(): string
    if entry.pageKind == pkMarkdown:
      let contentEntry = loadContentEntry(effContentDir, entry.meta.contentPath)
      let doc = parseMarkdownDocWithPlugins(host, contentEntry.page.body, contentEntry.source.path,
                                  makeContentPathResolver(effManifest), resolveSymbol, firstLine = contentEntry.page.bodyLine)
      let pageTitle = if contentEntry.page.title.len > 0: contentEntry.page.title else: entry.meta.title
      let navPages = buildNavPages(effManifest, loadEntry)
      let navigation = buildNavigationViewModel(navPages, entry.canonicalPath, doc.headingTree,
                                                sectionOrder = cfg.sectionOrder,
                                                expandAll = cfg.expandAllNavSections,
                                                sectionLabels = cfg.sectionLabels)
      ## `layout: minimal` front matter opts a page into the auth-style
      ## minimal-chrome frame (no sidebar/header-nav/TOC/footer); every other
      ## page keeps the full docs chrome, unchanged.
      let minimal = contentEntry.front.layout == "minimal"
      renderFn = proc(): string =
        htmlOpen & headRegion & "<body>" & bodyChrome &
          renderMarkdownPageHtml(pageTitle, doc.blocks, navigation,
            serverSearch = cfg.search,
            siteLogo = cfg.siteLogo, logoHref = cfg.logoHref, footerHtml = cfg.footerHtml,
            chrome = chromeOf(cfg, entry.canonicalPath), minimal = minimal) & "</body></html>"
    elif entry.pageKind == pkApiReference:
      let specRaw = readFile(effContentDir / entry.meta.contentPath)
      let ingest = ingestOpenApi(specRaw, entry.meta.contentPath)
      if entry.layout == lkReference:
        let apiVm = newApiReferenceVM(ingest, entry.meta.title, tryItEnabled = cfg.enableApiTryIt)
        let pageTitle = if apiVm.title().len > 0: apiVm.title() else: entry.meta.title
        renderFn = proc(): string =
          htmlOpen & headRegion & "<body>" & bodyChrome &
            renderApiReferencePageHtml(pageTitle, apiVm,
              serverSearch = cfg.search,
              siteLogo = cfg.siteLogo, logoHref = cfg.logoHref, footerHtml = cfg.footerHtml, chrome = chromeOf(cfg, entry.canonicalPath)) & "</body></html>"
      else:
        let apiVm = buildApiReferenceViewModel(ingest, entry.meta.title)
        let pageTitle = if apiVm.title.len > 0: apiVm.title else: entry.meta.title
        let navPages = buildNavPages(effManifest, loadEntry)
        let navigation = buildNavigationViewModel(navPages, entry.canonicalPath,
                                                  sectionOrder = cfg.sectionOrder,
                                                  expandAll = cfg.expandAllNavSections,
                                                  sectionLabels = cfg.sectionLabels)
        renderFn = proc(): string =
          htmlOpen & headRegion & "<body>" & bodyChrome &
            renderApiReferencePageHtml(pageTitle, apiVm, navigation,
              serverSearch = cfg.search,
              siteLogo = cfg.siteLogo, logoHref = cfg.logoHref, footerHtml = cfg.footerHtml, chrome = chromeOf(cfg, entry.canonicalPath)) & "</body></html>"
    elif entry.pageKind == pkSymbolReference:
      let srcRaw = readFile(effContentDir / entry.meta.contentPath)
      if entry.layout == lkReference:
        var ingest = ingestSymbolArtifact(srcRaw, entry.meta.contentPath)
        resolveSignatureLinks(ingest.module, symbolIndex)
        let mentions = buildSymbolMentions(effContentDir, effManifest, symbolIndex)
        let symVm = newSymbolReferenceVM(ingest, entry.meta.title, mentions, entry.canonicalPath)
        let pageTitle = if entry.meta.title.len > 0: entry.meta.title else: symVm.title()
        renderFn = proc(): string =
          htmlOpen & headRegion & "<body>" & bodyChrome &
            renderSymbolReferencePageHtml(pageTitle, symVm,
              serverSearch = cfg.search,
              siteLogo = cfg.siteLogo, logoHref = cfg.logoHref, footerHtml = cfg.footerHtml, chrome = chromeOf(cfg, entry.canonicalPath)) & "</body></html>"
      else:
        let ingest = parseNimDoc(srcRaw, moduleNameFromPath(entry.meta.contentPath))
        let symVm = buildSymbolReferenceViewModel(ingest, entry.meta.title)
        let pageTitle = if entry.meta.title.len > 0: entry.meta.title else: symVm.title
        let navPages = buildNavPages(effManifest, loadEntry)
        let navigation = buildNavigationViewModel(navPages, entry.canonicalPath,
                                                  sectionOrder = cfg.sectionOrder,
                                                  expandAll = cfg.expandAllNavSections,
                                                  sectionLabels = cfg.sectionLabels)
        renderFn = proc(): string =
          htmlOpen & headRegion & "<body>" & bodyChrome &
            renderSymbolReferencePageHtml(pageTitle, symVm, navigation,
              serverSearch = cfg.search,
              siteLogo = cfg.siteLogo, logoHref = cfg.logoHref, footerHtml = cfg.footerHtml, chrome = chromeOf(cfg, entry.canonicalPath)) & "</body></html>"
    elif entry.pageKind == pkCliReference:
      let specRaw = readFile(effContentDir / entry.meta.contentPath)
      let ingest = ingestCliSpec(specRaw)
      let cliVm = newCliReferenceVM(ingest)
      let pageTitle = if entry.meta.title.len > 0: entry.meta.title
                      elif ingest.spec.program.len > 0: ingest.spec.program & " CLI Reference"
                      else: "CLI Reference"
      renderFn = proc(): string =
        htmlOpen & headRegion & "<body>" & bodyChrome &
          renderCliReferencePageHtml(pageTitle, cliVm,
            serverSearch = cfg.search,
            siteLogo = cfg.siteLogo, logoHref = cfg.logoHref, footerHtml = cfg.footerHtml,
            chrome = chromeOf(cfg, entry.canonicalPath), rawSpecJson = specRaw) & "</body></html>"
    elif entry.pageKind == pkRpcReference:
      let specRaw = readFile(effContentDir / entry.meta.contentPath)
      let ingest = ingestRpcSpec(specRaw, entry.meta.contentPath)
      let rpcVm = newRpcMcpReferenceVM(ingest)
      let pageTitle = if entry.meta.title.len > 0: entry.meta.title
                      elif ingest.spec.title.len > 0: ingest.spec.title
                      else: "RPC / MCP Reference"
      renderFn = proc(): string =
        htmlOpen & headRegion & "<body>" & bodyChrome &
          renderRpcReferencePageHtml(pageTitle, rpcVm,
            serverSearch = cfg.search,
            siteLogo = cfg.siteLogo, logoHref = cfg.logoHref, footerHtml = cfg.footerHtml,
            chrome = chromeOf(cfg, entry.canonicalPath), rawSpecJson = specRaw) & "</body></html>"
    elif entry.pageKind == pkTutorial:
      ## M10 deliverable 1: the route's `contentPath` binds to a
      ## consumer-supplied markdown file whose top-level `##` (H2) sections
      ## are the tutorial's ordered STEPS. The body renders through the same
      ## markdown pipeline as `pkMarkdown`; the tutorial rail (progress,
      ## checkmarks, reset, series prev/next) is derived from the doc's
      ## heading tree. Completion is hydrated with an always-empty `get` on
      ## SSR (no server-side reader state); the JS mount rehydrates from real
      ## `localStorage`. Step derivation never crashes -- a tutorial with no
      ## H2 sections simply renders an empty (0-of-0) rail.
      let contentEntry = loadContentEntry(effContentDir, entry.meta.contentPath)
      let doc = parseMarkdownDocWithPlugins(host, contentEntry.page.body, contentEntry.source.path,
                                  makeContentPathResolver(effManifest), resolveSymbol, firstLine = contentEntry.page.bodyLine)
      let pageTitle = if contentEntry.page.title.len > 0: contentEntry.page.title else: entry.meta.title
      var steps: seq[TutorialStep] = @[]
      for h in doc.headingTree:
        if h.level == 2:
          let sid = if h.id.len > 0: h.id else: slugifyStepId(h.text, steps.len)
          steps.add newTutorialStep(sid, h.text, "#" & sid)
      let tut = newTutorialViewModel(entry.canonicalPath, pageTitle, steps)
      let navPages = buildNavPages(effManifest, loadEntry)
      let navigation = buildNavigationViewModel(navPages, entry.canonicalPath, doc.headingTree,
                                                sectionOrder = cfg.sectionOrder,
                                                expandAll = cfg.expandAllNavSections,
                                                sectionLabels = cfg.sectionLabels)
      renderFn = proc(): string =
        htmlOpen & headRegion & "<body>" & bodyChrome &
          renderTutorialPageHtml(pageTitle, tut, doc.blocks, navigation,
            serverSearch = cfg.search,
            siteLogo = cfg.siteLogo, logoHref = cfg.logoHref, footerHtml = cfg.footerHtml, chrome = chromeOf(cfg)) & "</body></html>"
    else:
      let navigation = siteNavigation()
      let vm = buildShellViewModel(entry, cfg,
        proc(contentPath: string): DocsPage = loadDocsPage(effContentDir / contentPath), navigation)
      renderFn = proc(): string =
        htmlOpen & headRegion & "<body>" & bodyChrome &
          renderSiteFrameHtml(vm) & "</body></html>"
    ## M11 deliverable 1: the final HTML string passes through every
    ## registered `onRender` hook (in registration order) before it leaves
    ## the renderer -- an empty host returns it unchanged.
    ## The image viewer's client script is spliced in as the LAST child of
    ## `<body>`, on EVERY page kind and every route (see
    ## `components/image_viewer`): it is emitted by the framework's own SSR
    ## path rather than by a consumer's client bundle, so every consumer --
    ## including one that ships no client bundle at all, or one whose mount
    ## entry only knows about its own chrome -- inherits full-viewport image
    ## viewing without changing a line of its own code or its markdown.
    ## Unconditional (not "only pages that currently show an image") so a
    ## soft (SPA) navigation into an image-carrying route still has it.
    ## Applied BEFORE the plugin `onRender` hooks, so a hook sees the final
    ## document exactly as it will be served. Under `cfg.scriptPolicy =
    ## spNone` the page carries no executable script, so the viewer is left
    ## out (`components/shell.docsPageScripts` declares it, and the policy
    ## drops it there and from the CSP hashes alike).
    let rendered = renderToString(renderFn)
    let withScripts =
      if cfg.scriptPolicy == spNone: rendered
      else: withImageViewerScript(rendered)
    let html = ensureViewportMeta(host.applyOnRender(withScripts))
    info "docs_route_rendered", path = path, status = status
    result = (status, html)
  except CatchableError as e:
    # Static builders need the original diagnostic and must not publish a
    # fallback page as successful content. HTTP callers retain the default.
    if strictRenderErrors: raise
    ## M6 deliverable 2: a body-render failure returns a real HTTP 500
    ## fallback page (with chrome) instead of re-raising.
    error "docs_render_error", path = path, contentPath = entry.meta.contentPath,
      error = e.msg
    result = (500, ensureViewportMeta(renderToString(fallbackHtml)))

proc renderRoute*(path: string; contentDir: string = "tests/fixtures/mini-site";
                   manifest: RouteManifest = buildManifestFromContent(contentDir);
                   cfg: DocsConfig = docsConfig();
                   versions: VersionCatalog = VersionCatalog();
                   locales: LocaleCatalog = LocaleCatalog();
                   translations: TranslationTable = TranslationTable();
                   host: PluginHost = PluginHost(); strictRenderErrors: bool = false):
    tuple[status: int, html: string] =
  ## Renders the requested `path` to `(status, html)` against `manifest`,
  ## exactly as `renderPath` documents. A path no route matches renders the
  ## manifest's typed not-found page with status 404 and logs the warning
  ## event `docs_route_not_found` with the path.
  renderPath(path, contentDir, manifest, cfg, versions, locales, translations,
             host, strictRenderErrors, logNotFound = true)

proc renderNotFoundPage*(contentDir: string = "tests/fixtures/mini-site";
                         manifest: RouteManifest = buildManifestFromContent(contentDir);
                         cfg: DocsConfig = docsConfig();
                         host: PluginHost = PluginHost(); strictRenderErrors: bool = false):
    tuple[status: int, html: string] =
  ## Renders the manifest's typed not-found page on purpose, as `buildSite`
  ## does to write `404.html`: `renderRoute` of `notFoundProbePath`, through
  ## every one of its steps, except that it logs no `docs_route_not_found`
  ## warning, because no reader asked for a missing page. The status is 404;
  ## a manifest with a pattern that matches any path has no not-found page,
  ## and the result is then that route's page with its own status, which a
  ## caller must check.
  renderPath(notFoundProbePath, contentDir, manifest, cfg, VersionCatalog(),
             LocaleCatalog(), TranslationTable(), host, strictRenderErrors,
             logNotFound = false)
