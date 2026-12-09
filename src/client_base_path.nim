## isonim-docs -- the base path in the browser clients.
##
## A site built with `DocsConfig.basePath` (e.g. `/docs`) is served below the
## domain root, and the build gives every root-relative URL of its pages the
## base path (`core/base_path.applyBasePathHtml`). The clients render trees
## and navigate on their own, from the same route-space ViewModels the server
## renders, so they apply the same rule to what they produce: the trees they
## render get `applyBasePathToTree`, and the addresses they navigate to are
## `core/base_path.pageUrl`. Both clients use this module: the SPA client
## (`main_web`) knows its base path from its `DocsConfig`; the static client
## (`docs_client`), compiled without one, reads it from the page
## (`pageBasePath`).

when not defined(js):
  {.error: "client_base_path.nim requires the JS backend: nim js".}

import isonim/web/dom_api
import ./core/base_path

proc htmlAttrOrEmpty(name: cstring): cstring {.importcpp: """
(function(n){
  try {
    var d = (typeof document !== 'undefined') ? document.documentElement : null;
    var v = (d && d.getAttribute) ? d.getAttribute(n) : null;
    return (v === null || v === undefined) ? '' : String(v);
  } catch (e) { return ''; }
})(#)""".}
  ## The value of attribute `name` on the page's `<html>` element, or `''`
  ## when it is absent (or there is no document, as in a Node test host).

proc pageBasePath*(): string =
  ## The base path the page the client runs in was built with: the value of
  ## `basePathAttr` on its `<html>` element, normalized; `""` for a
  ## root-hosted page, which carries no such attribute.
  normalizeBasePath($htmlAttrOrEmpty(cstring(basePathAttr)))

proc attrOrNull(e: Element; name: cstring): cstring {.importcpp:
  "(function(el, n){return (el && el.getAttribute) ? el.getAttribute(n) : null;})(#, #)".}
  ## The attribute's value, or JS `null` when it is absent. Each `#` takes
  ## the next parameter, so the body reads them through an IIFE's own names.
proc isNullStr(s: cstring): bool {.importcpp:
  "(function(v){return v === null || v === undefined;})(#)".}
proc nodeIsNull(n: Node): bool {.importcpp: "(# == null)".}

proc applyBasePathToTree*(root: Node; base: string) =
  ## Gives every root-relative URL in the tree under `root` the base path,
  ## exactly as `applyBasePathHtml` does to a page's HTML: the attributes of
  ## `htmlUrlAttrs` (`href`, `src`, `data-search-index-url`) of every element
  ## not marked as a host link (`hostLinkAttr`), through `withBasePath`. An
  ## empty `base` leaves the tree untouched. The tree must have been rendered
  ## from route-space ViewModels, the form every renderer emits, so it runs
  ## once on each tree a client renders, never on a tree twice.
  if base.len == 0 or nodeIsNull(root): return
  if root.nodeType == 1:
    let el = Element(root)
    if isNullStr(attrOrNull(el, cstring(hostLinkAttr))):
      for attr in htmlUrlAttrs:
        let value = attrOrNull(el, cstring(attr))
        if not isNullStr(value):
          let prefixed = withBasePath($value, base)
          if prefixed != $value:
            setAttribute(el, cstring(attr), cstring(prefixed))
  for child in root.childNodes:
    applyBasePathToTree(child, base)
