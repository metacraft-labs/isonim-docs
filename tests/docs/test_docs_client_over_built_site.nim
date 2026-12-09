## Tier 3 (JS browser mount) suite: the static client (`src/docs_client.nim`)
## mounted on the HTML a real static build wrote -- JS-target only.
##
## The static client does not render the page: it wires the server's
## elements in place (`mountStaticDocsClient`). Mounting it must therefore
## leave every URL the server rendered as it is, the overlay's
## content-hashed `data-search-index-url` and the host links included. Its
## own output, the inline search results, is checked under a base path by
## `test_docs_client_base_path.nim`. See "Hydration Keeps the Server's URLs"
## in specs/features/isomorphic-rendering-engine.org.
##
## The pages and the DOM are those of `test_hydration_over_built_site.nim`
## (`build_hydration_sites.nim`, `helpers/built_page_dom.nim` and its MOCK
## POLICY); the build is chosen with `-d:hydrationVariant`.

when not defined(js):
  {.error: "test_docs_client_over_built_site must be compiled with the JS backend".}

import ./helpers/built_page_dom
{.emit: builtPageDomShim.}

import std/[unittest, strutils, os]
import isonim/web/dom_api
import ../../src/core/base_path
import ../../src/components/search_view
from ../../src/docs_client import mountStaticDocsClient
import ./helpers/hydration_site

const
  hydrationVariant {.strdefine.} = "root"
  hydrationSiteDir {.strdefine.} = "build/hydration-sites"

let base = normalizeBasePath(hydrationSiteConfig(hydrationVariant).basePath)
let siteDir = hydrationSiteDir / hydrationVariant

proc loadPage(file: cstring): Element {.importcpp: "__docsLoadPage(#)".}
proc parsePage(file: cstring): Element {.importcpp: "__docsParsePage(#)".}
proc hasAttr(n: Node; name: cstring): bool {.importcpp: "#.hasAttribute(#)".}
proc activeElementId(): cstring {.importcpp:
  "((document.activeElement && document.activeElement.getAttribute('id')) || '')".}
proc dispatchDocSlash() {.importcpp:
  "document.dispatchEvent({type: 'keydown', key: '/', metaKey: false, ctrlKey: false, shiftKey: false, target: null, preventDefault: function(){}})".}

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

proc urlAttrs(root: Node): seq[string] =
  ## Every URL attribute (`base_path.htmlUrlAttrs`) under `root`, in document
  ## order, as `<tag> <attr>=<value>`.
  if root.isNodeNil: return
  if root.nodeType == 1:
    for attr in htmlUrlAttrs:
      if hasAttr(root, cstring(attr)):
        result.add tagOf(root) & " " & attr & "=" & attrOf(root, cstring(attr))
  for c in root.childNodes:
    result.add urlAttrs(c)

let pageFile = siteDir / "guide" / "alpha" / "index.html"
let serverUrls = urlAttrs(Node(parsePage(cstring(pageFile))))
let body = loadPage(cstring(pageFile))

suite "the static client keeps the server's URLs (JS-target, " & hydrationVariant & " build)":
  test "the built page names the content-hashed index":
    var named = ""
    for e in serverUrls:
      if e.contains(searchIndexUrlAttr & "="): named = e.split('=', 1)[1]
    check named.startsWith(base & "/search-index.")
    check named != base & defaultSearchIndexUrl

  test "mounting leaves every URL of the page as the server rendered it":
    mountStaticDocsClient()
    dispatchDocSlash()
    # The mount found the built page's search box: `/` focused it.
    check $activeElementId() == searchInputId
    check urlAttrs(Node(body)) == serverUrls
