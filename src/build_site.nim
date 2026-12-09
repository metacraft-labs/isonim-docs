## isonim-docs static site generator (SSG).
##
## Renders every route in `manifest` (by default, auto-discovered from
## `contentDir`) through the shared `renderRoute` (the exact same SSR path
## the server and the renderRoute tests use) to static HTML, using
## clean-URL `<route>/index.html` output. This is the production-build
## entry (M4 deliverable 5): one component codebase → SSG here, SSR via
## `ssr.nim`, SPA via `main_web.nim`.

when defined(js):
  {.error: "build_site.nim is a C-target (SSG) entry; not for the JS target".}

import std/[os, strutils, sets]
import chronicles
import ./ssr
import ./core/routes
import ./core/config
import ./core/plugin
import ./core/references
import ./core/search_vm
import ./components/search_view
import ./components/image_viewer
import ./core/base_path
import ./core/llms_txt
import isonim/static/assets
import isonim/static/exporter
import isonim/static/sitemap
import isonim/static/robots
import isonim/static/urls

type
  HostRootFiles* = object
    ## The content of the root-only files of a build: the files a static host
    ## reads only at the root of a deployment. A site mounted under a host
    ## site (`DocsConfig.mountedUnderHost`) does not write them; `buildSite`
    ## hands them to the caller through its `rootFiles` parameter, and the
    ## host writes one root `sitemap.xml`, `robots.txt`, `llms.txt`,
    ## `llms-full.txt` and `_headers` for the whole deployment. The content is
    ## what the framework generates; a file of the same name a site supplies
    ## through `publicDir` is not reflected here.
    pageUrls*: seq[string]
      ## The canonical URL of every real (non-redirect) route, in the route
      ## manifest's order: exactly the `<loc>` list of the `sitemap.xml` the
      ## build writes when it owns its root. Each is the page's URL and ends
      ## in "/" (`routes.routeUrl`).
    llmsTxt*: string
      ## The `llms.txt` index (`llmstxt.org`); empty unless `emitLlmsTxt`.
    llmsFullTxt*: string
      ## The `llms-full.txt` corpus; empty unless `emitLlmsTxt`.
    headers*: string
      ## The static-host `_headers` rules (`Link` advertising the indexes,
      ## content types of the indexes and the `.md` mirrors); empty unless
      ## `emitLlmsTxt`.

const notFoundFileName* = "404.html"
  ## The file the build writes the typed not-found page to, at the root of
  ## its output directory: the name GitHub Pages, Cloudflare Pages and
  ## Netlify serve for a path they cannot find.

const bundledDefaultStylesheet = staticRead("../assets/style.css")
  ## The framework's own content-agnostic, token-driven stylesheet,
  ## embedded at compile time so `buildSite` can provision it as a
  ## fallback whenever the site being built ships no (non-empty)
  ## `assets/style.css` of its own -- the last-resort guarantee that a
  ## declared `stylesheetHref` can never dangle (M1 corrective
  ## deliverable 1). Single source of truth: it IS `assets/style.css`,
  ## so the fallback can never drift from the framework's real stylesheet.

const publishedClientBundleFlags* =
  "--stackTrace:off --lineTrace:off --excessiveStackTrace:off"
  ## The `nim js` switches of the client bundle a static build publishes.
  ## A debug compile (Nim's default) keeps a frame record per procedure
  ## naming its source file by absolute path, which would publish the build
  ## machine's directory layout; the frames also make the bundle about half
  ## as large again. These three switches remove exactly that and nothing
  ## else: unlike `-d:release` they change no `when defined(release)`
  ## branch, so the published client runs the code its tests ran. They are
  ## passed on the command line, which Nim applies after every
  ## `config.nims`, so a site's configuration cannot turn the traces back
  ## on. The development server keeps the debug bundle: it is served only
  ## to the developer.
  ## See specs/features/static-asset-pipeline.org, "The Client Bundle".
  ## Nim's switches: https://nim-lang.org/docs/nimc.html

proc compileClientBundle(outDir, clientEntry: string) =
  ## M1 (client-JS bundle): compile the consumer's `nim js` mount entry
  ## (`clientEntry`, e.g. `src/main.nim`) to `outDir/assets/app.js` so the
  ## SSG ships a real, interactive client bundle. Runs BEFORE
  ## `hashAndPurgeAssets`, so the emitted `app.js` is content-hashed and the
  ## `/assets/app.js` placeholder every page carries (via
  ## `DocsConfig.appScriptHref`) is rewritten to the cache-busted filename,
  ## exactly like the stylesheet + search index. The build CWD is the
  ## consumer's own package dir, so the consumer's `config.nims` (which sets
  ## the framework/isonim `--path`s) governs the `nim js` compile just like
  ## the `nim c` build that invoked this. A non-zero exit aborts the build --
  ## a broken client entry is a real build failure, never silently shipped.
  ##
  ## The bundle is published, so it is compiled without stack traces, line
  ## traces or full-path traces (`publishedClientBundleFlags`): a debug
  ## compile records the absolute path of every source file in the bundle.
  ## See specs/features/static-asset-pipeline.org, "The Client Bundle".
  createDir(outDir / "assets")
  let appJs = outDir / "assets" / "app.js"
  let skipParent =
    if fileExists(clientEntry.parentDir / "config.nims"): "--skipParentCfg "
    else: ""
  let cmd = "nim js " & skipParent & publishedClientBundleFlags &
    " --hints:off -o:" & quoteShell(appJs) & " " & quoteShell(clientEntry)
  info "ssg_client_bundle_compiling", entry = clientEntry, output = appJs
  let code = execShellCmd(cmd)
  doAssert code == 0,
    "build_site: client bundle compile failed (`" & cmd & "` exited " & $code & ")"
  doAssert fileExists(appJs) and getFileSize(appJs) > 0,
    "build_site: " & appJs & " (compiled client bundle) must exist and be non-empty"
  info "ssg_client_bundle_compiled", output = appJs, bytes = getFileSize(appJs)

proc copyAssetsVerbatim(outDir, assetsDir: string; docsTokensCss = "";
                        basePath = "") =
  ## Verbatim-copies `assetsDir` (the framework's or a consumer's own
  ## `assets/`, holding at minimum `style.css`) into `outDir/assets/`.
  ## If no non-empty `style.css` lands (the site ships no `assets/` dir,
  ## or one without a stylesheet), the framework's own bundled default is
  ## provisioned in its place -- so `stylesheetHref` is made structurally
  ## unable to dangle (M2/M1 corrective deliverable 1), not merely
  ## asserted after the fact. The trailing `doAssert` then only documents
  ## an invariant the provisioning already guarantees. This is the
  ## pre-hash copy; `hashAndPurgeAssets` below turns it into the real
  ## deliverable-3 pipeline (hashed filenames, manifest, purge).
  ##
  ## `docsTokensCss` (metacraft-theme M1 deliverable 3) is an OPTIONAL,
  ## consumer-supplied block of `:root{ --docs-*: ... }` token CSS emitted
  ## by `core/docs_tokens.emitTokensCss`. When non-empty it is PREPENDED to
  ## `style.css` before the hash/purge step, so the docs token layer rides
  ## the existing pipeline unchanged as part of the single, hashed
  ## stylesheet the pages already reference (no extra asset, no `@import`
  ## that hashing would break). When empty (the framework default) nothing
  ## is prepended and the output is byte-identical to before -- the
  ## emitter is strictly opt-in.
  if dirExists(assetsDir):
    copyDir(assetsDir, outDir / "assets")
  let cssPath = outDir / "assets" / "style.css"
  if not (fileExists(cssPath) and getFileSize(cssPath) > 0):
    ## No consumer-supplied stylesheet landed -- whether the site ships
    ## no `assets/` dir at all, or an `assets/` dir without a (non-empty)
    ## `style.css`. Provision the framework's own bundled default so the
    ## build proceeds with a real, on-disk stylesheet instead of aborting;
    ## this is what makes a declared `stylesheetHref` structurally unable
    ## to dangle (M1 corrective deliverable 1).
    createDir(outDir / "assets")
    writeFile(cssPath, bundledDefaultStylesheet)
    info "ssg_default_stylesheet_provisioned", path = cssPath,
      bytes = bundledDefaultStylesheet.len
  doAssert fileExists(cssPath) and getFileSize(cssPath) > 0,
    "build_site: " & cssPath & " must exist and be non-empty " &
    "(stylesheetHref must never dangle) -- checked " & assetsDir & "/style.css"
  ## Consumer OVERRIDES (dedup deliverable): a site that relies on the
  ## framework's bundled default stylesheet (ships no `style.css` of its own)
  ## may still carry a small, site-specific `assets/overrides.css`. It is
  ## APPENDED after the base stylesheet (default or consumer-supplied) so its
  ## rules win by cascade order, then folded into `style.css` and the standalone
  ## file removed -- so the whole theme still rides the single hashed stylesheet
  ## the pages reference (no extra asset, no `@import` the hash step would
  ## break). This lets a consumer drop the ~1800-line stylesheet copy and keep
  ## only its genuine deltas. Empty/absent => byte-identical to before.
  let overridesPath = outDir / "assets" / "overrides.css"
  if fileExists(overridesPath) and getFileSize(overridesPath) > 0:
    let overridesCss = readFile(overridesPath)
    writeFile(cssPath, readFile(cssPath) & "\n" & overridesCss)
    removeFile(overridesPath)
    info "ssg_style_overrides_appended", path = cssPath, bytes = overridesCss.len
  if docsTokensCss.len > 0:
    writeFile(cssPath, docsTokensCss & "\n" & readFile(cssPath))
    info "ssg_docs_tokens_prepended", path = cssPath, bytes = docsTokensCss.len
  ## Base-path prefixing for project-subpath hosting (empty = no-op, byte-
  ## identical). Rewrite every root-relative `url(...)` in the emitted CSS
  ## BEFORE `hashAndPurgeAssets` runs, so the content hash reflects the final
  ## bytes. Applies to every `*.css` the site actually ships under `assets/`.
  let base = normalizeBasePath(basePath)
  if base.len > 0 and dirExists(outDir / "assets"):
    for cssFile in walkDirRec(outDir / "assets"):
      if cssFile.toLowerAscii.endsWith(".css"):
        writeFile(cssFile, applyBasePathCss(readFile(cssFile), base))

proc hashAndPurgeStylesheet(outDir: string, usedClasses: HashSet[string]):
    seq[tuple[fromHref, toHref: string]] =
  ## M2 corrective deliverable 3: purges `style.css` against the classes
  ## actually used across every rendered page, then content-hashes every
  ## file under `outDir/assets` in place and writes `asset-manifest.json`
  ## (`isonim/static/assets.hashAndPurgeAssets`, which visits the files in
  ## sorted order). Returns the `/assets/<name>` -> `/assets/<hashed name>`
  ## href rewrites the caller applies to the already-rendered HTML.
  result = hashAndPurgeAssets(outDir, usedClasses, purgeFiles = ["style.css"])
  for (fromHref, toHref) in result:
    if fromHref == "/assets/style.css":
      let hashedAbs = outDir / toHref.strip(leading = true, trailing = false, chars = {'/'})
      doAssert fileExists(hashedAbs) and getFileSize(hashedAbs) > 0,
        "build_site: " & hashedAbs & " (purged+hashed stylesheet) must " &
        "exist and be non-empty -- stylesheetHref must never dangle"

proc collectSeoWarnings*(manifest: RouteManifest): seq[string] =
  ## M6 deliverable 1: a page lacking a description (or a title) is a real
  ## SEO gap, so it is surfaced as an observable build WARNING rather than
  ## silently shipped -- but never a hard failure (authored content
  ## shouldn't fail a build over a missing meta field). Pure over the
  ## manifest's typed metadata, so it is independently testable; `buildSite`
  ## both logs each warning and (when given a `warnings` collection)
  ## returns them for a caller/test to assert on.
  for entry in manifest.entries:
    if entry.pageKind == pkRedirect:
      continue ## redirect/alias entries have no page + no meta of their own
    if entry.meta.description.len == 0:
      result.add "page '" & entry.canonicalPath & "' is missing a description"
    if entry.meta.title.len == 0:
      result.add "page '" & entry.canonicalPath & "' is missing a title"

proc collectMountWarnings*(cfg: DocsConfig): seq[string] =
  ## A site mounted under a host (`cfg.mountedUnderHost`) with a base path
  ## links the host-root `llms.txt` from each page's head by an absolute URL
  ## built from the origin of `baseUrl` (`llms_txt.agentIndexHeadHref`),
  ## because the base-path pass prefixes every root-relative page link with
  ## the mount path. Without an http(s) `baseUrl` there is no origin to build
  ## it from: the link stays root-relative and ends up naming
  ## `<basePath>/llms.txt`, which the host does not serve. The build can still
  ## complete, so, like a missing description, this is a warning and not a
  ## failure; pure over the config so it is testable on its own.
  if cfg.mountedUnderHost and cfg.emitLlmsTxt and
      normalizeBasePath(cfg.basePath).len > 0 and webOrigin(cfg.baseUrl).len == 0:
    result.add "mountedUnderHost with basePath '" & cfg.basePath &
      "' needs an absolute http(s) baseUrl, not '" & cfg.baseUrl &
      "': each page's describedby link would name the mount instead of the host's /llms.txt"

proc writeSitemapAndRobots(outDir: string; manifest: RouteManifest; cfg: DocsConfig;
                           rootFiles: ref HostRootFiles) =
  ## M6 deliverable 1: emit `sitemap.xml` (every real, non-redirect route
  ## as the page's absolute URL, `routes.routeUrl` joined onto `cfg.baseUrl`,
  ## so every `<loc>` ends in "/") and a sensible default
  ## `robots.txt` (allow all + a `Sitemap:` line) into the output dir. A
  ## consumer-supplied `robots.txt` (copied verbatim from `publicDir`)
  ## wins: it is never overwritten. The sitemap lists the routes in the
  ## manifest's own order (`isonim/static/sitemap.renderSitemap` keeps the
  ## order it is given); robots.txt is `isonim/static/robots`' default policy.
  ## The sitemap's URLs go to `rootFiles` when the caller asked for them; a
  ## site mounted under a host (`cfg.mountedUnderHost`) writes neither file,
  ## because both belong to the host's root.
  var entries: seq[SitemapEntry] = @[]
  for entry in manifest.entries:
    if entry.pageKind == pkRedirect:
      continue
    entries.add sitemapEntry(cfg.baseUrl, routeUrl(entry.canonicalPath))
  if not rootFiles.isNil:
    for e in entries:
      rootFiles.pageUrls.add e.loc
  if cfg.mountedUnderHost:
    info "ssg_root_files_returned_to_host", file = "sitemap.xml", urls = entries.len
    return
  let sitemap = renderSitemap(entries)
  writeFile(outDir / "sitemap.xml", sitemap)
  info "ssg_sitemap_written", path = outDir / "sitemap.xml", bytes = sitemap.len

  let robotsPath = outDir / "robots.txt"
  if not fileExists(robotsPath):
    var robots = renderRobots(sitemapUrlFor(cfg.baseUrl))
    if cfg.emitLlmsTxt:
      let root = cfg.baseUrl.strip(leading = false, trailing = true, chars = {'/'})
      let llmsUrl = if root.len > 0: root & "/llms.txt" else: "/llms.txt"
      robots.add "# Agent discovery (llmstxt.org): " & llmsUrl & "\n"
    writeFile(robotsPath, robots)
    info "ssg_robots_written", path = robotsPath, bytes = robots.len

proc writeAgentDiscoveryFiles(outDir, contentDir: string;
                              manifest: RouteManifest; cfg: DocsConfig;
                              rootFiles: ref HostRootFiles) =
  ## Emit default `llms.txt`, `llms-full.txt`, per-route raw `.md` topic files,
  ## and `_headers` when `cfg.emitLlmsTxt` is enabled, without overwriting files
  ## a consumer placed in `publicDir`. The bodies of the three root-only files
  ## go to `rootFiles` when the caller asked for them. A site mounted under a
  ## host (`cfg.mountedUnderHost`) writes only the `.md` mirrors, which sit
  ## beside their pages; the root-only files belong to the host's root.
  if not cfg.emitLlmsTxt:
    return
  for entry in manifest.entries:
    if entry.pageKind == pkRedirect or entry.status != rsOk or entry.meta.contentPath.len == 0:
      continue
    let mdBody = renderPageMarkdown(contentDir, entry)
    for relPath in markdownMirrorRelPaths(entry.canonicalPath):
      let mdPath = outDir / relPath
      if not fileExists(mdPath):
        createDir(mdPath.parentDir)
        writeFile(mdPath, mdBody)
  if not rootFiles.isNil:
    rootFiles.llmsTxt = renderLlmsTxt(cfg, manifest)
    rootFiles.llmsFullTxt = renderLlmsFullTxt(cfg, contentDir, manifest)
    rootFiles.headers = renderLlmsHeaders(cfg.basePath, cfg.mountedUnderHost)
  if cfg.mountedUnderHost:
    info "ssg_root_files_returned_to_host", file = "llms.txt, llms-full.txt, _headers"
    return
  let llmsPath = outDir / "llms.txt"
  if not fileExists(llmsPath):
    let body = renderLlmsTxt(cfg, manifest)
    writeFile(llmsPath, body)
    info "ssg_llms_txt_written", path = llmsPath, bytes = body.len
  let llmsFullPath = outDir / "llms-full.txt"
  if not fileExists(llmsFullPath):
    let body = renderLlmsFullTxt(cfg, contentDir, manifest)
    writeFile(llmsFullPath, body)
    info "ssg_llms_full_txt_written", path = llmsFullPath, bytes = body.len
  let headersPath = outDir / "_headers"
  if not fileExists(headersPath):
    let headers = renderLlmsHeaders(cfg.basePath)
    writeFile(headersPath, headers)
    info "ssg_headers_written", path = headersPath, bytes = headers.len

proc buildSite*(outDir = "public"; contentDir = "tests/fixtures/mini-site";
                 manifest: RouteManifest = buildManifestFromContent(contentDir);
                 cfg: DocsConfig = docsConfig(); assetsDir = "assets";
                 publicDir = ""; warnings: ref seq[string] = nil;
                 host: PluginHost = PluginHost(); docsTokensCss = "";
                 clientEntry = ""; rootFiles: ref HostRootFiles = nil): int =
  ## Statically generates the whole site; returns the page count.
  ## `manifest`'s framework default (M1 corrective deliverable 2)
  ## auto-discovers the route table from `contentDir`, exactly like
  ## `renderRoute`'s own default -- passing an explicit `manifest` (e.g.
  ## the hand-authored `docsRouteManifest()`) still fully overrides it.
  ## `cfg` defaults to the framework's own content-agnostic `docsConfig()`
  ## (M1 corrective deliverable 3); a real site passes its own
  ## `DocsConfig` explicitly. `publicDir`, if present, is a consumer's
  ## own passthrough dir (favicons, robots.txt, ...) copied verbatim
  ## into `outDir` -- unlike `assetsDir`, never hashed or purged. M6
  ## deliverable 1: `warnings`, if given, receives the observable SEO
  ## build warnings (a page missing description/title) this build produced
  ## -- they are always logged via the structured `ssg_*` logger too,
  ## never silent, and never a hard failure. It also receives the
  ## configuration warnings of `collectMountWarnings`.
  ## `rootFiles`, if given, receives the content of the root-only files
  ## (`HostRootFiles`: the sitemap's URLs and, with `emitLlmsTxt`, the
  ## `llms.txt`, `llms-full.txt` and `_headers` bodies), whatever
  ## `cfg.mountedUnderHost` says. With `mountedUnderHost` the build writes
  ## none of those files (nor `robots.txt`) into `outDir`, so a site mounted
  ## under a host passes `rootFiles` and the host writes them at its root.
  ## It is reset at the start of the build, so it never carries a previous
  ## build's content.
  ## The typed not-found page is written as `404.html` (`notFoundFileName`)
  ## at the root of `outDir`, unless `publicDir` supplies one; it is not a
  ## route and is not counted.
  ## Every file of `contentDir` that a published page links to by a relative
  ## link is copied to the path the rendered link names
  ## (`references.linkedContentFiles`); no other content file is.
  ## M11 deliverable 1: resolve the config through every `onConfig` hook
  ## ONCE, at the start of the build, so every downstream artifact
  ## (rendered pages, sitemap, robots) sees the same plugin-adjusted
  ## config. An empty host leaves `cfg` untouched.
  var cfg = cfg
  applyOnConfig(host, cfg)
  if not rootFiles.isNil:
    rootFiles[] = HostRootFiles()

  ## Content renderers can activate links/anchors that default parsing leaves
  ## literal. Validate using the complete explicit host before publication.
  ## Empty, parser-only and lifecycle-only hosts retain existing build behavior.
  if host.hasContentRenderers:
    validateContentGraph(contentDir, manifest, host = host)

  ## Base-path prefix for project-subpath hosting (empty = root hosting, output
  ## byte-identical to before). Resolved once, after `onConfig`, so every
  ## artifact (CSS, search index, page HTML) is prefixed consistently.
  let base = normalizeBasePath(cfg.basePath)

  ## Atomic output (`isonim/static/exporter`): the whole site is built in a
  ## staging directory next to `outDir`, which replaces `outDir` by rename
  ## only once the build is complete. A build that fails part-way leaves the
  ## previous `outDir` as it was (and removes the staging directory), so a
  ## server or dev loop serving `outDir` never sees a half-written site.
  let staging = beginStaging(outDir)
  let stage = staging.path
  var committed = false
  defer:
    if not committed: discardStaging(staging)
  copyAssetsVerbatim(stage, assetsDir, docsTokensCss, cfg.basePath)
  if dirExists(publicDir):
    copyDir(publicDir, stage)

  ## M1 (client-JS bundle): compile the consumer's `nim js` mount entry into
  ## `assets/app.js` (hashed below) and make sure every page injects it. When
  ## `appScriptHref` is unset the framework default placeholder is used, which
  ## the asset-hash pass then rewrites to the cache-busted filename.
  if clientEntry.len > 0:
    if cfg.appScriptHref.len == 0:
      cfg.appScriptHref = defaultAppScriptUrl
    compileClientBundle(stage, clientEntry)

  ## M6 deliverable 1: surface missing description/title as observable
  ## warnings (logged + optionally returned), before rendering anything.
  let seoWarnings = collectSeoWarnings(manifest)
  for w in seoWarnings:
    warn "ssg_seo_warning", detail = w
  let mountWarnings = collectMountWarnings(cfg)
  for w in mountWarnings:
    warn "ssg_mount_warning", detail = w
  if not warnings.isNil:
    warnings[] = seoWarnings & mountWarnings

  ## Render every route once, up front, so the purge step below sees
  ## every class used anywhere on the site before any asset is hashed.
  var pages: seq[tuple[routePath, html: string]] = @[]
  var usedClasses = initHashSet[string]()
  for entry in manifest.entries:
    if entry.pageKind == pkRedirect:
      continue ## alias/redirect entries have no static page of their own
    let routePath = entry.canonicalPath
    let (status, html) = renderRoute(routePath, contentDir, manifest, cfg, host = host, strictRenderErrors = true)
    pages.add (routePath, html)
    usedClasses.incl extractUsedClasses(html)
    info "ssg_page_rendered", route = routePath, status = status, bytes = html.len

  ## The typed not-found page, written as `404.html` (the file static hosts
  ## serve for a path they cannot find). It is rendered here, with the pages,
  ## so its classes (`.docs-not-found`, ...) take part in the purge below and
  ## its stylesheet keeps their rules; it then goes through the same href
  ## rewrites and base-path pass as every page. It is not a route: it is not
  ## counted, listed in the sitemap or indexed for search. A `404.html` the
  ## site supplies through `publicDir` is kept, and so is the absence of one
  ## when a route of the manifest matches every path (no not-found page).
  ## `renderNotFoundPage` logs no missed-route warning: rendering this page is
  ## deliberate, and a warning on every build would hide the real misses.
  var notFoundHtml = ""
  if not fileExists(stage / notFoundFileName):
    let (nfStatus, nfHtml) = renderNotFoundPage(contentDir, manifest, cfg,
                                                host = host, strictRenderErrors = true)
    if nfStatus == 404:
      notFoundHtml = nfHtml
      usedClasses.incl extractUsedClasses(nfHtml)
      info "ssg_not_found_page_rendered", bytes = nfHtml.len

  ## Safelist the client-injected live-search result classes (see
  ## `search_view.searchRuntimeClasses`): they aren't in any static page's
  ## HTML, so without this the purge would strip their styling and live
  ## search results would render unstyled.
  for cls in searchRuntimeClasses:
    usedClasses.incl cls

  ## Safelist the image viewer's overlay classes (see
  ## `image_viewer.imageViewerRuntimeClasses`) for the same reason: the
  ## full-viewport overlay is BUILT BY THE CLIENT when a reader opens an
  ## image, so it appears in no static page and the purge would otherwise
  ## strip its rules and ship an unstyled full-screen overlay.
  for cls in imageViewerRuntimeClasses:
    usedClasses.incl cls

  var hrefRewrites = hashAndPurgeStylesheet(stage, usedClasses)

  ## M5 deliverable 2 (deferred search index): emit the real, site-wide
  ## search index as a SEPARATE, content-hashed `search-index.<hash>.json`
  ## artifact at the site root (never inlined into any page's HTML), and
  ## register the placeholder->hashed rewrite so every page's search
  ## overlay `data-search-index-url` points at the cache-busted artifact --
  ## exactly the same content-hash + href-rewrite pipeline the stylesheet
  ## already goes through above. The overlay then fetches this lazily on
  ## first open (see `main_web.wireSearchOverlay`).
  let searchIndexJson = applyBasePathSearchIndex(
    searchIndexToJson(buildRealSearchIndex(contentDir, manifest)), base)
  let searchIndexHashedName = "search-index." & contentHash(searchIndexJson) & ".json"
  writeFile(stage / searchIndexHashedName, searchIndexJson)
  hrefRewrites.add (defaultSearchIndexUrl, "/" & searchIndexHashedName)
  info "ssg_search_index_written", path = outDir / searchIndexHashedName,
    bytes = searchIndexJson.len

  ## M6 deliverable 1: sitemap.xml (all routes) + a default robots.txt.
  ## With `cfg.mountedUnderHost` both write only what is not root-only (the
  ## `.md` mirrors) and hand the rest to `rootFiles`.
  writeSitemapAndRobots(stage, manifest, cfg, rootFiles)
  writeAgentDiscoveryFiles(stage, contentDir, manifest, cfg, rootFiles)

  proc finalizePage(html: string): string =
    ## A rendered page as it is written: the placeholder->hashed asset URLs
    ## rewritten, then the base path added. Base-path prefix LAST, so the
    ## hashed `href`/`src`/search-index URLs are prefixed too (empty base =
    ## no-op, byte-identical).
    result = html
    for (fromHref, toHref) in hrefRewrites:
      result = result.replace(fromHref, toHref)
    result = applyBasePathHtml(result, base)

  var sitePages: seq[SitePage] = @[]
  for (routePath, html) in pages:
    let finalHtml = finalizePage(html)
    # Docs routes have always been directory URLs, even a slug with
    # a .html suffix. The generic exporter also supports file routes.
    let directoryRoute = routePath.strip(leading = false, trailing = true, chars = {'/'}) & "/"
    sitePages.add SitePage(route: directoryRoute, html: finalHtml)
    info "ssg_page_written", path = outDir / outputRelPath(directoryRoute), bytes = finalHtml.len
  ## Clean-URL files (`/` -> `index.html`, `/guide/dsl` ->
  ## `guide/dsl/index.html`), written in route order; two routes that map to
  ## the same file are an error instead of a silent overwrite.
  var siteFiles: seq[SiteFile] = @[]
  if notFoundHtml.len > 0:
    let finalNotFound = finalizePage(notFoundHtml)
    siteFiles.add SiteFile(path: notFoundFileName, content: finalNotFound)
    info "ssg_not_found_page_written", path = outDir / notFoundFileName, bytes = finalNotFound.len
  ## The content files the published pages link to (a download, a diagram),
  ## copied byte for byte to the path each rendered link names: a relative
  ## link resolves to a path from the content root, which is the same path
  ## below the output root, and the base-path pass prefixes the link and not
  ## the file. They are not hashed, because the link names them by their own
  ## name. A content file no published page links is not copied. A copy and
  ## a page of the same path are an `ExportError`, as two pages are; a file
  ## `publicDir` supplied at the same path is replaced. See "Relative Links"
  ## in specs/features/cross-link-resolution-system.org.
  for rel in linkedContentFiles(contentDir, manifest, host):
    let content = readFile(contentDir / rel)
    siteFiles.add SiteFile(path: rel, content: content)
    info "ssg_content_file_copied", path = outDir / rel, bytes = content.len
  let report = writeSiteTree(stage, sitePages, siteFiles)
  commitStaging(staging, outDir)
  committed = true
  let count = report.pages.len
  info "ssg_complete", pages = count, outDir = outDir

  ## M11 deliverable 1: notify every `onBuildComplete` hook now that the
  ## whole static site is on disk (page count + output dir). Observation
  ## only -- an empty host is a no-op.
  applyOnBuildComplete(host, BuildInfo(pageCount: count, outDir: outDir))
  count

when isMainModule:
  ## The framework's own production build: builds the checked-in
  ## `tests/fixtures/mini-site/` under the framework's own
  ## content-agnostic defaults (M1 corrective deliverable 5). A real
  ## site's build entry (e.g. `../isonim/docs/users/src/build.nim`) calls
  ## `buildSite` with its own `contentDir`/`cfg` instead.
  let n = buildSite()
  echo "SSG: rendered ", n, " static pages into ./public/"
