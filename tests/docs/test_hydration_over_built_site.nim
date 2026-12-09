## Tier 3 (JS browser mount) suite: the SPA client hydrating the HTML a real
## static build wrote -- JS-target only.
##
## The server renders a page with the URLs the build gives it: the search
## overlay names the content-hashed index the build wrote
## (`data-search-index-url="<base>/search-index.<hash>.json"`), and under a
## base path every docs URL has the base path in front once while the host's
## links keep their own. Hydration must leave the page with exactly those
## URLs: the client renders from route-space ViewModels and writes its own
## attribute values over the server's, so a value the client cannot derive
## (the hashed index name) or derives differently (a base path added twice,
## or not at all) shows up only when the client runs over the server's
## actual output. See "Hydration Keeps the Server's URLs" in
## specs/features/isomorphic-rendering-engine.org.
##
## The pages are a real `buildSite` output of `tests/fixtures/mini-site/`
## (the content `src/main_web.nim` embeds), built by
## `tests/docs/build_hydration_sites.nim` under the configurations of
## `helpers/hydration_site.nim`. The build to read is chosen at compile time,
## so the `Justfile` runs this suite twice: `-d:hydrationVariant=docs` (base
## path `/docs`, mounted under a host, with host links in the header and the
## footer) and `-d:hydrationVariant=root` (served at the domain root).
## `-d:hydrationSiteDir` names the directory the builds were written to.
##
## The DOM is `helpers/built_page_dom.nim`'s: it parses the built page and
## serves the built site to `fetch` (see its MOCK POLICY). The navigation
## state of `main_web` lives for the page, so each run hydrates one page once
## and the tests below run in order against that one mount.

when not defined(js):
  {.error: "test_hydration_over_built_site must be compiled with the JS backend".}

import ./helpers/built_page_dom
{.emit: builtPageDomShim.}

import std/[unittest, strutils, os]
import isonim/web/dom_api
import ../../src/core/base_path
import ../../src/components/search_view
import ../../src/main_web
import ./helpers/hydration_site

const
  hydrationVariant {.strdefine.} = "root"
    ## The build this run hydrates: `root` or `docs`.
  hydrationSiteDir {.strdefine.} = "build/hydration-sites"
    ## Where `build_hydration_sites` wrote the builds.

let cfg = hydrationSiteConfig(hydrationVariant)
let base = normalizeBasePath(cfg.basePath)
let siteDir = hydrationSiteDir / hydrationVariant

proc loadPage(file: cstring): Element {.importcpp: "__docsLoadPage(#)".}
proc parsePage(file: cstring): Element {.importcpp: "__docsParsePage(#)".}
proc serveSite(dir, base: cstring) {.importcpp: "__docsServeSite(#, #)".}
proc fetchedUrls(): cstring {.importcpp: "__docsFetchedUrls()".}
proc startAt(path: cstring) {.importcpp: "__docsStartAt(#)".}
proc builtFileExists(path: cstring): bool {.importcpp: "require('fs').existsSync(#)".}
  ## Whether the build wrote a file at `path` (Node.js `fs`; `std/os` has no
  ## file system on the JS target).
proc sameNode(a, b: Node): bool {.importcpp: "(# === #)".}
proc hasAttr(n: Node; name: cstring): bool {.importcpp: "#.hasAttribute(#)".}
proc dispatchClickEvent(e: Element) {.importcpp:
  "#.dispatchEvent({type: 'click', button: 0, preventDefault: function(){}})".}
proc setValue(e: Element; v: cstring) {.importcpp: "#.value = #".}
proc dispatchInputEvent(e: Element) {.importcpp: "#.dispatchEvent({type: 'input'})".}
proc dispatchDocCmdK() {.importcpp:
  "document.dispatchEvent({type: 'keydown', key: 'k', metaKey: true, ctrlKey: false, shiftKey: false, preventDefault: function(){}})".}

proc tagOf(n: Node): string =
  var t: cstring
  {.emit: [t, " = ", n, ".localName;"].}
  $t

proc attrOf(n: Node; name: cstring): string =
  ## `name`'s value on `n`; "" when it is absent or `n` is nil.
  if not n.isNodeNil and hasAttr(n, name):
    var v: cstring
    {.emit: [v, " = ", n, ".getAttribute(", name, ");"].}
    $v
  else: ""

proc findAll(root: Node; matches: proc(n: Node): bool): seq[Element] =
  if root.isNodeNil: return
  if root.nodeType == 1 and matches(root):
    result.add Element(root)
  for c in root.childNodes:
    result.add findAll(c, matches)

proc byClass(root: Node; cls: string): seq[Element] =
  findAll(root, proc(n: Node): bool = attrOf(n, "class") == cls)

proc frameOf(body: Element): Element =
  ## The page frame (`.docs-frame`, the full-chrome layout) in `body`.
  let frames = byClass(Node(body), "docs-frame")
  if frames.len > 0: frames[0] else: nil

proc overlayOf(root: Node): Element =
  let overlays = byClass(root, searchOverlayClass)
  if overlays.len == 1: overlays[0] else: nil

proc urlAttrs(root: Node): seq[string] =
  ## Every URL attribute (`base_path.htmlUrlAttrs`) under `root`, in document
  ## order, as `<tag> <attr>=<value>`, with ` host` after a host link's.
  for el in findAll(root, proc(n: Node): bool = true):
    for attr in htmlUrlAttrs:
      if hasAttr(Node(el), cstring(attr)):
        var entry = tagOf(Node(el)) & " " & attr & "=" & attrOf(Node(el), cstring(attr))
        if hasAttr(Node(el), cstring(hostLinkAttr)): entry.add " host"
        result.add entry

proc tagSequence(root: Node): seq[string] =
  for el in findAll(root, proc(n: Node): bool = true):
    result.add tagOf(Node(el))

proc pageFile(url: string): string =
  ## The file the build wrote the page at `url` (`/guide/alpha/`) to.
  siteDir / url.strip(chars = {'/'}) / "index.html"

proc rootRelativeUrls(entries: seq[string]): seq[string] =
  ## The root-relative values among `urlAttrs` entries that are not host links.
  for e in entries:
    if e.endsWith(" host"): continue
    let value = e.split('=', 1)[1]
    if value.startsWith("/") and not value.startsWith("//"):
      result.add value

serveSite(cstring(siteDir), cstring(base))
let mountedUrl = "/guide/alpha/"
let otherUrl = "/guide/beta/"
let serverBody = parsePage(cstring(pageFile(mountedUrl)))
  ## A second parse of the page, which no client touches: what the server sent.
let serverFrame = frameOf(serverBody)
let serverUrls = urlAttrs(Node(serverFrame))
let serverTags = tagSequence(Node(serverFrame))
let serverIndexUrl = attrOf(Node(overlayOf(Node(serverFrame))), cstring(searchIndexUrlAttr))

let body = loadPage(cstring(pageFile(mountedUrl)))
let pageFrame = frameOf(body)
let pageOverlay = overlayOf(Node(pageFrame))
startAt(cstring(base & mountedUrl))
var hydrated: Node = Node(pageFrame)
var hydrationError = ""
  ## What hydration raised, if it did: reported by the first test, so the
  ## tests after it still report on the page as hydration left it.
try:
  hydrated = hydrateRouteApp(body, base & mountedUrl, cfg = cfg)
except:
  hydrationError = getCurrentExceptionMsg()
  if hydrationError.len == 0: hydrationError = "an exception without a message"

suite "hydration over a built page keeps the server's URLs (JS-target, " & hydrationVariant & " build)":
  test "the built page names the content-hashed index the build wrote":
    check not Node(serverFrame).isNodeNil
    let prefix = base & "/search-index."
    check serverIndexUrl.startsWith(prefix)
    check serverIndexUrl.endsWith(".json")
    let hash = serverIndexUrl[min(prefix.len, serverIndexUrl.len) .. ^1].replace(".json", "")
    check hash.len > 0
    check hash.allCharsInSet(HexDigits)
    # The URL is the build's file, not the placeholder.
    check serverIndexUrl != base & defaultSearchIndexUrl
    check builtFileExists(cstring(siteDir / serverIndexUrl.substr(base.len)))

  test "hydration completes":
    check hydrationError == ""

  test "hydration reuses the server's frame and overlay":
    check not Node(pageFrame).isNodeNil
    check not Node(pageOverlay).isNodeNil
    check sameNode(hydrated, Node(pageFrame))
    check sameNode(Node(overlayOf(hydrated)), Node(pageOverlay))

  test "after hydration the overlay names the index the server named":
    check attrOf(Node(overlayOf(hydrated)), cstring(searchIndexUrlAttr)) == serverIndexUrl

  test "after hydration the frame has the server's elements":
    check tagSequence(hydrated) == serverTags

  test "after hydration every URL equals the server's":
    let urls = urlAttrs(hydrated)
    check urls == serverUrls
    if urls != serverUrls:
      echo "server:   ", serverUrls
      echo "hydrated: ", urls

  test "no URL has the base path twice or lost it, and host links keep theirs":
    let urls = urlAttrs(hydrated)
    check rootRelativeUrls(urls).len > 0
    for value in rootRelativeUrls(urls):
      if base.len > 0:
        check not value.startsWith(base & base & "/")
        check value.startsWith(base & "/")
    var hostHrefs: seq[string] = @[]
    for e in urls:
      if e.endsWith(" host"):
        hostHrefs.add e.split('=', 1)[1].replace(" host", "")
    if hydrationVariant == "docs":
      check hostHrefs == @hydrationHostLinkHrefs
    else:
      check hostHrefs.len == 0

  test "opening the overlay fetches that index, and its results work":
    dispatchDocCmdK()
    check $fetchedUrls() == serverIndexUrl
    let inputs = byClass(hydrated, searchOverlayInputClass)
    check inputs.len == 1
    if inputs.len == 1:
      setValue(inputs[0], "beta")
      dispatchInputEvent(inputs[0])
      let links = byClass(Node(overlayOf(hydrated)), searchResultLinkClass)
      check links.len > 0
      if links.len > 0:
        check attrOf(Node(links[0]), "href") == base & otherUrl

  test "a soft navigation renders the next page with the server's URLs":
    let links = findAll(hydrated, proc(n: Node): bool =
      tagOf(n) == "a" and attrOf(n, "href") == base & otherUrl and
        attrOf(n, "class") == "")
    check links.len > 0
    if links.len > 0:
      dispatchClickEvent(links[0])
      let swapped = frameOf(body)
      check not Node(swapped).isNodeNil
      let nextServer = frameOf(parsePage(cstring(pageFile(otherUrl))))
      check urlAttrs(Node(swapped)) == urlAttrs(Node(nextServer))
      check attrOf(Node(overlayOf(Node(swapped))), cstring(searchIndexUrlAttr)) == serverIndexUrl
      dispatchDocCmdK()
      for url in ($fetchedUrls()).splitWhitespace:
        check url == serverIndexUrl
