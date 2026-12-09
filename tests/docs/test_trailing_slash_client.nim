## Page URLs end in "/" in every renderer -- dual-target: both `nim c -r`
## and `nim js -r` must pass.
##
## The client bundle renders the same views the static build does, through
## the DOM renderer, and serializes and reads the same search index. This
## suite checks each view that turns a route into a link, through the tree
## renderer (`MockRenderer`, the shape the browser's `WebRenderer` builds)
## and the HTML string renderer, on both targets: the sidebar, breadcrumbs
## and previous/next links, search results, tutorial series links, an alias
## redirect page, links in Markdown content, the version selector and
## banner, the language switcher and the `hreflang` alternates, the search
## index serialization and the code-symbol index. It also pins `routeUrl`
## itself, and the forms that must not change: the root, files, fragments,
## external links, and links an author wrote root-relative. See "Route
## Identity and Page URLs" in specs/features/routing-and-state-management.org.
##
## `MockRenderer` is isonim's in-memory renderer, used here rather than a
## browser because the views are generic over the renderer: the tree it
## builds is the one `WebRenderer` builds in the browser, and it runs on both
## targets with no DOM. The soft-navigation `pushState` URL is checked in a
## real (shimmed) DOM by `test_soft_nav_browser_mount.nim`.

import std/[unittest, strutils, tables]
import isonim/testing/mock_dom
import isonim/content/markdown
import ../../src/core/routes
import ../../src/core/navigation_vm
import ../../src/core/search_vm
import ../../src/core/tutorial_vm
import ../../src/core/shell_vm
import ../../src/core/version_vm
import ../../src/core/i18n_vm
import ../../src/core/nimdoc
import ../../src/core/symbol_reference_vm
import ../../src/components/navigation_view
import ../../src/components/search_view
import ../../src/components/tutorial
import ../../src/components/shell
import ../../src/components/markdown_view
import ../../src/components/version_selector
import ../../src/components/language_switcher
import ./helpers/mock_tree

proc hrefs(r: MockRenderer; root: MockNode): seq[string] =
  for a in findAllByTag(root, "a"):
    result.add getAttribute(r, a, "href")

proc htmlHrefs(html: string): seq[string] =
  var i = html.find("href=\"")
  while i >= 0:
    let start = i + "href=\"".len
    let stop = html.find('"', start)
    result.add html[start ..< stop]
    i = html.find("href=\"", stop)

proc navFixture(): NavigationViewModel =
  ## A home page, a section with an index page and two pages, and an
  ## external link in the sidebar.
  let pages = @[
    NavPage(routePath: "/", title: "Home", section: "", order: 0, slug: "index"),
    NavPage(routePath: "https://example.org/x", title: "Elsewhere", section: "",
            order: 1, slug: "elsewhere"),
    NavPage(routePath: "/guide", title: "Guide", section: "guide", order: 0, slug: "index"),
    NavPage(routePath: "/guide/alpha", title: "Alpha", section: "guide", order: 1, slug: "alpha"),
    NavPage(routePath: "/guide/beta", title: "Beta", section: "guide", order: 2, slug: "beta"),
  ]
  buildNavigationViewModel(pages, "/guide/alpha")

suite "routeUrl: the one place a route becomes a URL (Tier 1, dual-target)":
  test "a route gains a trailing slash, before any query or fragment":
    check routeUrl("/guide/dsl") == "/guide/dsl/"
    check routeUrl("/api/async#effects") == "/api/async/#effects"
    check routeUrl("/search?q=x") == "/search/?q=x"
    check routeUrl("/a?q=1#f") == "/a/?q=1#f"
    check routeUrl("/docs") == "/docs/"

  test "negative control: the root, slashed paths and non-paths are unchanged":
    check routeUrl("/") == "/"
    check routeUrl("/#top") == "/#top"
    check routeUrl("/guide/") == "/guide/"
    check routeUrl(routeUrl("/guide/x")) == "/guide/x/"
    check routeUrl("") == ""
    check routeUrl("#local") == "#local"
    check routeUrl("https://example.org/x") == "https://example.org/x"
    check routeUrl("//cdn.example.org/x") == "//cdn.example.org/x"
    check routeUrl("mailto:a@example.org") == "mailto:a@example.org"

  test "negative control: the route identity and the matcher keep both forms":
    check normalizeRoutePath("/guide/dsl/") == "/guide/dsl"
    let manifest = newRouteManifest(@[newRouteEntry("/guide/dsl", pkMarkdown)])
    check matchRoute(manifest, "/guide/dsl").entry.canonicalPath == "/guide/dsl"
    check matchRoute(manifest, "/guide/dsl/").entry.canonicalPath == "/guide/dsl"
    check manifest.entries[0].canonicalPath == "/guide/dsl"

  test "isPageRoutePath tells a page from a file":
    check isPageRoutePath("/")
    check isPageRoutePath("/guide/x")
    check isPageRoutePath("/guide/")
    check not isPageRoutePath("/guide/x.md")
    check not isPageRoutePath("/assets/style.css")
    check not isPageRoutePath("")

suite "navigation links end in / (Tier 2, dual-target)":
  test "tree renderer: sidebar, breadcrumbs and previous/next":
    let r = MockRenderer()
    let links = hrefs(r, renderNavigation[MockRenderer, MockNode](r, navFixture()))
    check "/guide/" in links            # breadcrumb section crumb, sidebar, previous
    check "/guide/alpha/" in links      # sidebar (active)
    check "/guide/beta/" in links       # sidebar, next
    check "/" in links                  # Home crumb and sidebar: the root stays "/"
    check "https://example.org/x" in links   # an external sidebar link is unchanged
    check "/guide/beta" notin links
    check "/guide" notin links
    let adj = hrefs(r, renderAdjacent[MockRenderer, MockNode](r,
      AdjacentPage(title: "Guide", routePath: "/guide"),
      AdjacentPage(title: "Beta", routePath: "/guide/beta")))
    check adj == @["/guide/", "/guide/beta/"]

  test "HTML renderer: sidebar, breadcrumbs and previous/next":
    let html = renderNavigationHtml(navFixture())
    check html.contains("<a href=\"/guide/\">Guide</a>")
    check html.contains("href=\"/guide/alpha/\"")
    check html.contains("<a href=\"/\">Home</a>")
    check html.contains("href=\"https://example.org/x\"")
    check renderAdjacentHtml(AdjacentPage(title: "Guide", routePath: "/guide"),
                             AdjacentPage(title: "Beta", routePath: "/guide/beta")) ==
      "<nav class=\"docs-nav-adjacent\" aria-label=\"pagination\">" &
      "<a class=\"docs-nav-prev\" href=\"/guide/\">Guide</a>" &
      "<a class=\"docs-nav-next\" href=\"/guide/beta/\">Beta</a></nav>"
    for href in htmlHrefs(html):
      if href.startsWith("/"):
        check href.endsWith("/") or '#' in href

suite "search links and the serialized index end in / (Tier 2, dual-target)":
  proc resultsVm(): SearchViewModel =
    SearchViewModel(query: "alpha", cursor: 0, isOpen: true, results: @[
      SearchResult(routePath: "/guide/alpha", title: "Alpha", section: "guide",
                   summary: "The alpha page.", score: 10),
      SearchResult(routePath: "/", title: "Home", section: "", summary: "Home.", score: 5)])

  test "tree renderer: inline results and the overlay":
    let r = MockRenderer()
    check hrefs(r, renderSearchResultsContent[MockRenderer, MockNode](r, resultsVm())) ==
      @["/guide/alpha/", "/"]
    check hrefs(r, renderSearchOverlayResultsContent[MockRenderer, MockNode](r, resultsVm())) ==
      @["/guide/alpha/", "/"]

  test "HTML renderer: inline results and the overlay":
    check htmlHrefs(renderSearchResultsContentHtml(resultsVm())) == @["/guide/alpha/", "/"]
    check htmlHrefs(renderSearchOverlayResultsContentHtml(resultsVm())) == @["/guide/alpha/", "/"]

  test "the serialized index carries each page's URL, and reads back unchanged":
    let index = SearchIndex(entries: @[
      SearchEntry(routePath: "/guide/alpha", title: "Alpha", aliases: @["/old-alpha"]),
      SearchEntry(routePath: "/", title: "Home")])
    let json = searchIndexToJson(index)
    check json.contains("\"routePath\":\"/guide/alpha/\"")
    check json.contains("\"routePath\":\"/\"")
    check json.contains("\"aliases\":[\"/old-alpha\"]")  # old routes, not links
    check renderSearchBootstrapHtml(index).contains("\"routePath\":\"/guide/alpha/\"")
    let parsed = parseSearchIndexJson(json)
    check parsed.entries[0].routePath == "/guide/alpha/"
    # A result from the read-back index still links its URL once.
    let vm = setQuery(newSearchViewModel(), parsed, "alpha")
    check htmlHrefs(renderSearchResultsContentHtml(vm)) == @["/guide/alpha/"]

suite "tutorial, redirect, content and symbol links end in / (Tier 2, dual-target)":
  test "tutorial series previous/next, both renderers":
    let vm = newTutorialViewModel("t", "Two", @[newTutorialStep("a", "A")],
      prev = SeriesLink(routePath: "/tutorials/one", title: "One"),
      next = SeriesLink(routePath: "/tutorials/three", title: "Three"))
    let r = MockRenderer()
    let links = hrefs(r, renderTutorial[MockRenderer, MockNode](r, vm))
    check "/tutorials/one/" in links
    check "/tutorials/three/" in links
    let html = renderTutorialHtml(vm)
    check html.contains("href=\"/tutorials/one/\"")
    check html.contains("href=\"/tutorials/three/\"")
    check not html.contains("href=\"/tutorials/three\"")

  test "an alias redirect page links its target's URL, both renderers":
    let vm = SiteShellViewModel(pageKind: pkRedirect, pageTitle: "Redirecting…",
                                redirectTo: "/guide/beta")
    let r = MockRenderer()
    let root = renderSiteFrame[MockRenderer, MockNode](r, vm)
    let a = findWhere(root, proc(n: MockNode): bool =
      n.kind == mnkElement and n.tag == "a" and
        getAttribute(r, n, "class") == "docs-redirect-link")
    require a != nil
    check getAttribute(r, a, "href") == "/guide/beta/"
    check textContent(a) == "/guide/beta/"
    check renderSiteFrameHtml(vm).contains(
      "href=\"/guide/beta/\">/guide/beta/</a>")

  test "Markdown links to pages end in /, links to files and authored links do not":
    let spans = @[
      InlineSpan(kind: ikLink, text: "beta", href: "/guide/beta#second", isRelative: true),
      InlineSpan(kind: ikLink, text: "home", href: "/", isRelative: true),
      InlineSpan(kind: ikLink, text: "diagram", href: "/guide/diagram.svg", isRelative: true),
      InlineSpan(kind: ikLink, text: "same page", href: "#local", isRelative: false),
      InlineSpan(kind: ikLink, text: "authored", href: "/as/written", isRelative: false),
      InlineSpan(kind: ikLink, text: "site", href: "https://example.org/x", isRelative: false)]
    let expected = @["/guide/beta/#second", "/", "/guide/diagram.svg", "#local",
                     "/as/written", "https://example.org/x"]
    let r = MockRenderer()
    let p = r.createElement("p")
    appendInlineSpans[MockRenderer, MockNode](r, p, spans)
    check hrefs(r, p) == expected
    check htmlHrefs(spansHtml(spans)) == expected

  test "code-symbol references link the symbol page's URL":
    var index = initTable[string, string]()
    let ingest = parseNimDoc("proc greet*(name: string): string = name\n", "hello")
    addSymbolIndexEntries(index, ingest.module, "/api/hello")
    check index.len > 0
    var anyHref = ""
    for key, href in index:
      check href.startsWith("/api/hello/#")
      anyHref = href
    let spans = @[InlineSpan(kind: ikSymRef, text: "greet", href: anyHref,
                             isRelative: true)]
    check htmlHrefs(spansHtml(spans))[0].startsWith("/api/hello/#")

suite "version and language links end in / (Tier 2, dual-target)":
  proc versions(): VersionCatalog =
    newVersionCatalog(@[newVersionInfo("2.0"), newVersionInfo("1.2")], latestId = "2.0")

  proc locales(): LocaleCatalog =
    newLocaleCatalog(@[newLocaleInfo("en"), newLocaleInfo("de", "Deutsch", "de-DE")], "en")

  test "version selector and outdated banner, both renderers":
    let res = resolveVersionedPath(versions(), "/v1.2/guide/x")
    let sel = buildVersionSelector(versions(), res)
    let banner = buildVersionBanner(versions(), res)
    let r = MockRenderer()
    check hrefs(r, renderVersionSelector[MockRenderer, MockNode](r, sel)) ==
      @["/guide/x/", "/v1.2/guide/x/"]
    check hrefs(r, renderVersionBanner[MockRenderer, MockNode](r, banner)) == @["/guide/x/"]
    check htmlHrefs(renderVersionSelectorHtml(sel)) == @["/guide/x/", "/v1.2/guide/x/"]
    check htmlHrefs(renderVersionBannerHtml(banner)) == @["/guide/x/"]
    let rootSel = buildVersionSelector(versions(), resolveVersionedPath(versions(), "/v1.2"))
    check htmlHrefs(renderVersionSelectorHtml(rootSel)) == @["/", "/v1.2/"]

  test "language switcher and hreflang alternates":
    let res = resolveLocalePath(locales(), "/de/guide/x")
    let sw = buildLanguageSwitcher(locales(), res)
    let r = MockRenderer()
    check hrefs(r, renderLanguageSwitcher[MockRenderer, MockNode](r, sw)) ==
      @["/guide/x/", "/de/guide/x/"]
    check htmlHrefs(renderLanguageSwitcherHtml(sw)) == @["/guide/x/", "/de/guide/x/"]
    check buildHreflangAlternates(locales(), "/guide/x", "https://docs.example.com") == @[
      ("en", "https://docs.example.com/guide/x/"),
      ("de-DE", "https://docs.example.com/de/guide/x/"),
      ("x-default", "https://docs.example.com/guide/x/")]
    check buildHreflangAlternates(locales(), "/") == @[
      ("en", "/"), ("de-DE", "/de/"), ("x-default", "/")]
