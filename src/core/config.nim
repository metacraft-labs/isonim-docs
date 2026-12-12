## isonim-docs Layer 3 — deterministic, headless-testable site config.
##
## Pure data, no platform imports -- per the IsoNim cross-platform
## architecture rules in AGENTS.md, works identically under `nim c` and
## `nim js`.

import std/tables
import isonim/static/csp
import isonim/static/scripts
import isonim/static/urls
import ./base_path

# Moved to `isonim/static` (the CSP types and constructors, the site-URL
# join and the script policy), re-exported so every existing import of
# this module keeps compiling and seeing the same types.
export CspDirective, CspConfig, defaultCspConfig, strictCspConfig
export ScriptPolicy
export joinSiteUrl

type
  SearchMode* = enum
    ## M12 deliverable 2: which path the search box's queries take. The
    ## framework default is `smClientIndex` (every pre-M12 behaviour: rank
    ## the compile-time-embedded / lazily-fetched client index in the
    ## browser). A consumer opts into `smServerApi` to instead send each
    ## (debounced) query to a server search endpoint -- for corpora too
    ## large to ship as a client index. Kept as a plain string-backed enum
    ## (not a bool) so the on-page `data-search-mode` attribute the client
    ## reads is self-describing and a third mode could be added without a
    ## flag-day rename.
    smClientIndex = "client"
    smServerApi = "server"

  ServerSearchConfig* = object
    ## The consumer-supplied search toggle (M12 deliverable 2). Pure data,
    ## content-agnostic: the framework default (`defaultServerSearchConfig`)
    ## leaves `mode == smClientIndex`, so search behaves exactly as it did
    ## before M12 unless a site turns the server path on. `endpoint` is the
    ## server API path the client `fetch`es in `smServerApi` mode;
    ## `debounceMs` is how long a query must stay unchanged before the
    ## client sends its request (see `server_search_vm`).
    mode*: SearchMode
    endpoint*: string
    debounceMs*: int

  AnalyticsProvider* = enum
    ## Which analytics adapter a site uses (M12 deliverable 3). `apNone`
    ## (the framework default) emits nothing -- analytics is opt-in. String-
    ## backed so the value is self-describing in any config/debug output.
    apNone = "none"
    apBeacon = "beacon"   ## generic first-party beacon POST (no vendor)
    apCustom = "custom"   ## consumer-supplied raw provider snippet

  AnalyticsConfig* = object
    ## Consumer analytics configuration (M12 deliverable 3). `apNone` (the
    ## default) emits no snippet at all. `endpoint`/`siteId` parameterize the
    ## built-in first-party beacon; `customScript` is the raw JS body for
    ## `apCustom`. `honorDnt` (default true) gates the emitted script behind
    ## a runtime Do-Not-Track check (`core/analytics.nim`).
    provider*: AnalyticsProvider
    endpoint*: string
    siteId*: string
    customScript*: string
    honorDnt*: bool

  DocsConfig* = object
    siteTitle*: string
    siteDescription*: string
    defaultRoute*: string
    stylesheetHref*: string
    baseUrl*: string ## M6 deliverable 1 (SEO): the site's absolute base
                     ## URL (e.g. "https://docs.example.com"), consumer-
                     ## supplied so the framework stays content-agnostic --
                     ## used to build absolute canonical/OpenGraph URLs and
                     ## the SSG's `sitemap.xml`/`robots.txt`. Left empty by
                     ## the framework default (`docsConfig()`), in which
                     ## case canonical/og URLs fall back to root-relative
                     ## route paths rather than being fabricated against a
                     ## hardcoded host.
    basePath*: string ## OPTIONAL URL prefix for project-subpath hosting (e.g.
                     ## `/isonim-docs` when served at
                     ## `https://<org>.github.io/isonim-docs/`). Empty (the
                     ## framework default) = root hosting, byte-identical output.
                     ## When set, `buildSite` prefixes every internal
                     ## root-relative URL it emits (page href/src/search-index
                     ## attr, stylesheet `url(...)`, search-index routePaths) so
                     ## the published site resolves under the subpath. Set
                     ## `baseUrl` to include the same subpath so canonical/
                     ## sitemap URLs stay correct. See `core/base_path`.
    search*: ServerSearchConfig ## M12 deliverable 2's addition: the
                     ## client-index-vs-server-API search toggle. Defaults
                     ## (via `docsConfig()`) to `defaultServerSearchConfig()`
                     ## -- i.e. the client-index path, so every pre-M12 call
                     ## site keeps its exact prior behaviour.
    csp*: CspConfig  ## M12 deliverable 3: the build-time Content-Security-
                     ## Policy. Defaults (via `docsConfig()`) to
                     ## `defaultCspConfig()` -- DISABLED -- so an
                     ## unconfigured site's `<head>` is byte-for-byte
                     ## unchanged. A consumer opts into a policy;
                     ## `core/csp.nim` hashes the page's inline scripts into
                     ## it.
    analytics*: AnalyticsConfig ## M12 deliverable 3: the privacy-respecting
                     ## analytics hook. Defaults to `defaultAnalyticsConfig()`
                     ## -- `apNone`, i.e. no snippet emitted -- so analytics
                     ## is strictly opt-in and DNT-honoring when enabled
                     ## (`core/analytics.nim`).
    siteLogo*: string ## metacraft-theme M3 (Gap A): OPTIONAL logo the shell
                     ## renders as an `<img class="docs-logo">` inside
                     ## `.docs-header`, ahead of the plain `.docs-title` text.
                     ## Empty by the framework default (`docsConfig()`), so the
                     ## header is byte-for-byte the pre-M3 markup unless a
                     ## consumer sets it. Content-agnostic: the framework only
                     ## emits whatever asset path/URL the consumer supplies.
    logoHref*: string ## metacraft-theme M3 (Gap A): OPTIONAL link target the
                     ## logo `<img>` is wrapped in (`<a class="docs-logo-link">`)
                     ## when BOTH it and `siteLogo` are set -- e.g. a home link.
                     ## Empty by default; a bare (un-linked) logo when unset.
    footerHtml*: string ## metacraft-theme M3 (Gap F): OPTIONAL raw HTML the
                     ## shell renders inside the otherwise-empty `.docs-footer`
                     ## (e.g. a copyright/attribution line). Empty by the
                     ## framework default, so the footer stays byte-for-byte the
                     ## pre-M3 empty `<footer>`. Emitted VERBATIM (trusted site
                     ## config, not user content); an SSR-string hook, since raw
                     ## HTML has no generic-renderer node representation.
    sectionOrder*: seq[string]
                     ## OPTIONAL explicit ordering of the sidebar's TOP-LEVEL
                     ## sections, by section key (e.g. @["getting_started",
                     ## "usage_guide", "reference"]). Sections not listed -- and
                     ## the whole nav when this is empty (the framework default)
                     ## -- fall back to alphabetical, so existing sites are
                     ## unchanged. Lets a site match a hand-authored nav order
                     ## (e.g. the WebFlow docs organization) without renaming
                     ## dirs or leaking order into URLs.
    sectionLabels*: Table[string, string]
                     ## OPTIONAL display labels for sections, keyed by section
                     ## key: the content directory's path from the content
                     ## root, segments joined with '/' ("api",
                     ## "guide/advanced"). A section listed here is shown under
                     ## its label in the sidebar heading, the breadcrumb section
                     ## crumb and the `llms.txt` section heading -- e.g.
                     ## `{"api": "API Reference"}.toTable` for a name
                     ## `navigation_vm.humanizeKey` cannot produce ("Api"). An
                     ## unlisted section keeps its humanized key, so the empty
                     ## default leaves every site unchanged. URLs never change:
                     ## the directory name still forms the route.
    headerLinks*: seq[tuple[label, href: string]]
                     ## metacraft-theme-parity M1 (Gap B): OPTIONAL nav buttons
                     ## rendered at the RIGHT of `.docs-header` (WebFlow
                     ## `.ct-nav-btn` -- Sign In/Support/FAQ). Empty by the
                     ## framework default, so the header is byte-for-byte the
                     ## pre-M1 markup unless a consumer sets it.
    sidebarLinks*: seq[tuple[label, href, icon: string]]
                     ## metacraft-theme-parity M1 (Gap C): OPTIONAL external
                     ## links rendered with an `<img>` icon at the BOTTOM of
                     ## `.docs-nav-sidebar` (WebFlow `.link-with-icon` --
                     ## Github/Twitter). `icon` is the asset path/URL. Empty by
                     ## the framework default -> nothing emitted.
    sidebarThemeToggle*: bool
                     ## metacraft-theme-parity M1 (Gap C): OPTIONAL theme-toggle
                     ## PLACEMENT switch. `false` (the framework default) keeps
                     ## the toggle in the header, unchanged. `true` moves the
                     ## single `#docs-theme-toggle` into a pill at the bottom of
                     ## `.docs-nav-sidebar` (WebFlow `.theme-switch`) and the
                     ## header stops emitting it (exactly one toggle either way,
                     ## so the JS click wiring still binds to the same id).
    pageTitleInContent*: bool
                     ## metacraft-theme-parity M1: OPTIONAL content-page header
                     ## layout. `false` (the framework default) keeps the page
                     ## title only in the header, unchanged. `true` renders the
                     ## page `title` as an `<h1 class="docs-md-title">` at the top
                     ## of `.docs-main` AND makes the header stop emitting the
                     ## `.docs-title` (header = logo + search + nav + toggle),
                     ## matching WebFlow.
    lastUpdated*: string
                     ## metacraft-theme-parity M1: OPTIONAL "Last updated" date
                     ## text rendered in a `.docs-md-meta` line under the content
                     ## `<h1>` (only when `showLastUpdated` and
                     ## `pageTitleInContent` are both on). Empty -> no meta line.
    showLastUpdated*: bool
                     ## metacraft-theme-parity M1: master switch for the
                     ## `lastUpdated` meta line. `false` (default) -> no line.
    needHelp*: tuple[heading: string, links: seq[tuple[label, href, icon: string]]]
                     ## metacraft-theme-parity M1: OPTIONAL "Need some help?"
                     ## block (WebFlow `.footer` region) rendered as a
                     ## `.docs-need-help` section ABOVE `.docs-footer`. Empty
                     ## `heading` + empty `links` (the framework default) -> the
                     ## block is not emitted at all, so the page is byte-for-byte
                     ## the pre-M1 markup unless a consumer sets it.
    appScriptHref*: string
                     ## M1 (client-JS bundle): OPTIONAL src of the compiled
                     ## client-side app bundle (the `nim js` build of a
                     ## consumer's own `main*.nim` mount entry). Empty by the
                     ## framework default (`docsConfig()`), so no `<script>` is
                     ## injected and the SSR/SSG head is byte-for-byte the
                     ## pre-M1 markup. When set, `shell.renderSecureDocumentHeadHtml`
                     ## injects a single `<script src="..." defer></script>` into
                     ## `<head>` on EVERY page (SSR, dev, and SSG), making the
                     ## page interactive as PROGRESSIVE ENHANCEMENT -- the SSR
                     ## HTML stays complete/valid without it. `buildSite`, when
                     ## given a `clientEntry`, compiles that entry to
                     ## `assets/app.js` and the asset-hash pass rewrites this
                     ## placeholder to the content-hashed filename, exactly like
                     ## the stylesheet + search-index hrefs.
    expandAllNavSections*: bool
                     ## M1 (robust no-JS nav): when `true`, EVERY sidebar
                     ## section renders default-expanded (WebFlow shows all its
                     ## top-level blocks open), so the real `<a>` links are
                     ## visible and navigable on a plain page load even before /
                     ## without the client JS -- and JS click-to-collapse stays
                     ## an enhancement on top. `false` (the framework default)
                     ## keeps the pre-M1 behaviour: only the active route's
                     ## ancestor sections auto-expand, so on a section-less home
                     ## page every named section is collapsed.
    scriptPolicy*: ScriptPolicy
                     ## Which scripts a page carries (`isonim/static/scripts`).
                     ## `spDeclared` (the zero value, so every existing config
                     ## keeps it) emits the framework's scripts as before: the
                     ## theme no-flash bootstrap, the configured analytics
                     ## snippet, the app bundle when `appScriptHref` is set, and
                     ## the image viewer. `spNone` (opt-in) emits no executable
                     ## script except a configured analytics snippet: no theme
                     ## bootstrap (the stylesheet then has to follow
                     ## `prefers-color-scheme` on its own), no image viewer, no
                     ## app bundle. The JSON-LD block is data and stays either way.
    emitLlmsTxt*: bool
                     ## OPTIONAL agent-discovery surface (`llmstxt.org`). `false`
                     ## (the framework default) emits nothing, keeping existing
                     ## builds byte-identical. `true` emits `/llms.txt` and
                     ## `/llms-full.txt` (unless consumer-supplied in `publicDir`),
                     ## `_headers` advertising `rel="llms-txt"`, a pointer in
                     ## `robots.txt`, and live plain-text routes in `DevServer`.
    mountedUnderHost*: bool
                     ## OPTIONAL: the site is served under a path of a larger
                     ## host site (e.g. `https://example.com/docs/`), and the
                     ## host owns the deployment root. `false` (the framework
                     ## default) keeps the output byte-identical. `true` makes
                     ## `buildSite` write none of the root-only files
                     ## (`sitemap.xml`, `robots.txt`, and with `emitLlmsTxt`
                     ## also `llms.txt`, `llms-full.txt` and `_headers`) into
                     ## its output directory; it returns their content through
                     ## its `rootFiles` parameter for the host to write at the
                     ## root. The agent indexes are then referenced at the root
                     ## of `baseUrl`'s origin (`/llms.txt`), where the host
                     ## serves them, not under `basePath`. Set `basePath` to the
                     ## mount path and `baseUrl` to the mount's absolute URL.
    enableApiTryIt*: bool
                     ## Opt-in interactive REST Try-It execution UI (default
                     ## `false` so static-only sites ship zero outbound-fetch UI).

const
  defaultSearchEndpoint* = "/api/search"
    ## The framework-default server search endpoint path a `smServerApi`
    ## site's client posts queries to (consumers override it). The SSG /
    ## dev server need not know about it -- it is emitted into the page as
    ## the overlay's `data-search-endpoint` for the client to read.
  defaultSearchDebounceMs* = 200
    ## The default keystroke-coalescing window (ms) before a server search
    ## request fires -- long enough that fast typing sends one request, not
    ## one per character, short enough to feel live.
  defaultAppScriptUrl* = "/assets/app.js"
    ## The placeholder src `buildSite` sets on `DocsConfig.appScriptHref` when
    ## a `clientEntry` is compiled but the consumer left `appScriptHref`
    ## unset. The asset-hash pass rewrites it to the content-hashed
    ## `/assets/app.<hash>.js`, exactly like `search_view.defaultSearchIndexUrl`.

proc defaultServerSearchConfig*(): ServerSearchConfig =
  ## The framework's content-agnostic search-toggle default: the
  ## client-index path (M12 deliverable 2's "when toggled off, the existing
  ## client index path must still work"). `endpoint`/`debounceMs` carry
  ## sane values a site that flips `mode` to `smServerApi` inherits without
  ## having to restate them.
  ServerSearchConfig(mode: smClientIndex, endpoint: defaultSearchEndpoint,
    debounceMs: defaultSearchDebounceMs)

proc defaultAnalyticsConfig*(): AnalyticsConfig =
  ## The framework's content-agnostic default: analytics OFF (`apNone`),
  ## DNT honored if ever enabled. A site opts in with its own config.
  AnalyticsConfig(provider: apNone, honorDnt: true)

type
  DocsChrome* = object
    ## metacraft-theme-parity M1: the bundle of OPTIONAL chrome hooks the SSR
    ## header/sidebar/content/footer renderers consume, derived once from a
    ## `DocsConfig` by `chromeOf`. A default-constructed `DocsChrome()` (every
    ## field empty/false) is the framework default: passed to the renderers it
    ## makes them emit byte-for-byte the pre-M1 markup. Bundled into one object
    ## (rather than a fresh positional parameter per hook) so threading it
    ## through the page renderers is one argument, and the "unset == no-op"
    ## default is a single zero value.
    headerLinks*: seq[tuple[label, href: string]]
    sidebarLinks*: seq[tuple[label, href, icon: string]]
    sidebarThemeToggle*: bool
    pageTitleInContent*: bool
    lastUpdated*: string
    showLastUpdated*: bool
    needHelp*: tuple[heading: string, links: seq[tuple[label, href, icon: string]]]
    hostLinks*: bool
      ## Whether the logo link and the header links are the host's links of
      ## a mounted site (`marksHostLinks`): the renderers then mark those
      ## `<a>` elements with `base_path.hostLinkAttr`, so the base-path pass
      ## keeps their URLs. `false` (the default) emits no marker.
    activeRoute*: string
      ## Optional canonical path of the current page so header nav links that
      ## match it carry `aria-current="page"`. Empty by default (byte-identical).

proc marksHostLinks*(cfg: DocsConfig): bool =
  ## Whether the pages of `cfg` mark the host's links -- the logo link
  ## (`logoHref`), the header links (`headerLinks`) and the `<a>` elements in
  ## `footerHtml` -- with `base_path.hostLinkAttr`, so the base-path pass
  ## leaves their URLs as the configuration gives them: a site mounted under
  ## a host (`mountedUnderHost`) with a non-empty base path. Without a base
  ## path there is nothing to keep, so no marker is emitted and the output is
  ## byte-identical to a build with the switch off.
  cfg.mountedUnderHost and normalizeBasePath(cfg.basePath).len > 0

proc withHostLinksMarked*(cfg: DocsConfig): DocsConfig =
  ## `cfg` as the page renderers take it: when `marksHostLinks(cfg)`, every
  ## `<a>` element of `footerHtml` carries `base_path.hostLinkAttr`
  ## (`base_path.markHostLinks`). Otherwise `cfg` unchanged. The logo and
  ## header links are marked by the renderers, from `DocsChrome.hostLinks`.
  result = cfg
  if marksHostLinks(cfg):
    result.footerHtml = markHostLinks(cfg.footerHtml)

proc chromeOf*(cfg: DocsConfig; activeRoute = ""): DocsChrome =
  ## Projects a `DocsConfig`'s M1 chrome hooks into the `DocsChrome` bundle the
  ## SSR renderers take. The framework-default `docsConfig()` leaves every one
  ## of these fields empty/false, so `chromeOf(docsConfig())` is a plain
  ## `DocsChrome()` -- i.e. the byte-identical no-op default.
  DocsChrome(
    headerLinks: cfg.headerLinks,
    sidebarLinks: cfg.sidebarLinks,
    sidebarThemeToggle: cfg.sidebarThemeToggle,
    pageTitleInContent: cfg.pageTitleInContent,
    lastUpdated: cfg.lastUpdated,
    showLastUpdated: cfg.showLastUpdated,
    needHelp: cfg.needHelp,
    hostLinks: marksHostLinks(cfg),
    activeRoute: activeRoute,
  )

proc docsConfig*(): DocsConfig =
  ## The framework's own content-agnostic default `DocsConfig` -- carries
  ## no site-specific branding (M1 corrective deliverable 3). A real site
  ## supplies its own `DocsConfig` (e.g. `../isonim/docs/users/src/docs_config.isonimDocsConfig()`
  ## for the current isonim-docs site, or a future consumer package's own
  ## const/config file) and passes it explicitly wherever a `DocsConfig`
  ## default parameter is accepted -- this proc is only ever the
  ## fallback when no such override is given.
  DocsConfig(
    siteTitle: "Documentation",
    siteDescription: "Documentation site.",
    defaultRoute: "/",
    stylesheetHref: "/assets/style.css",
    search: defaultServerSearchConfig(),
    csp: defaultCspConfig(),
    analytics: defaultAnalyticsConfig(),
  )
